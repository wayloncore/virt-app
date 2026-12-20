#!/usr/bin/env python3
"""What a Mac run (.github/workflows/mac.yml) should do, worked out on Linux before any Mac minute is spent.

Scopes:
  changed  (the default, and the mac tag in a pushed commit's message): the UI tests mapped to the files that changed
           since the newest of (the last green Mac run on an ancestor of HEAD that ran every UI test: a full run, or
           a changed run that planned them all; the branch point from origin/post-119), by .github/ui-test-map.json,
           plus the smoke test. VirtCore's tests run on Linux, and only
           when no core.yml run has tested this exact Core/ tree. A change only to docs, scripts or Core/ needs no Mac.
  full     (the mac full tag): everything, as the Mac run always did (VirtCore's tests on the Mac too). Once before a
           TestFlight build.
  only     (the dispatch's `only` input): exactly those xcodebuild -only-testing values.

Usage:
  python3 scripts/mac_plan.py --scope changed [--only "..."] [--head HEAD] [--base SHA] [--no-api] [--github-output FILE]
  python3 scripts/mac_plan.py --explain --base A --head B      # print the plan for a diff, no API, no outputs

Prints the plan (and appends it to $GITHUB_STEP_SUMMARY when set). With --github-output (or $GITHUB_OUTPUT) it writes:
  mac=true|false  only=<space-separated -only-testing values, empty for all>  core=true|false  scope=  base=  count=
Nothing here reads a secret; GH_TOKEN (the workflow's own, actions: read) is used only through `gh api`.
"""
import argparse
import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAP_PATH = os.path.join(ROOT, ".github", "ui-test-map.json")
UI_TESTS = "UITests/VirtUITests.swift"
TARGET = "VirtUITests/VirtUITests"   # -only-testing:<target>/<class>/<method>
RELEASE_LINE = "origin/post-119"


# ---------- git ----------

def git(*args, check=True):
    r = subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=True)
    if check and r.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)}: {r.stderr.strip()}")
    return r.stdout.strip() if r.returncode == 0 else None


def rev(ref):
    return git("rev-parse", "--verify", "--quiet", ref + "^{commit}", check=False)


def is_ancestor(a, b):
    return subprocess.run(["git", "merge-base", "--is-ancestor", a, b], cwd=ROOT).returncode == 0


def distance(a, b):
    """Commits in b that aren't in a."""
    return int(git("rev-list", "--count", f"{a}..{b}"))


def changed_files(base, head):
    """[(status, path)], both sides of a rename."""
    out = git("diff", "--name-status", "-M", base, head) or ""
    files = []
    for line in out.splitlines():
        parts = line.split("\t")
        if not parts or not parts[0]:
            continue
        st = parts[0][0]
        for p in parts[1:]:
            files.append((st, p))
    return files


# ---------- the map ----------

def glob_re(pattern):
    """`**` any depth (also none), `*` within one folder, `?` one character."""
    out, i = "", 0
    while i < len(pattern):
        if pattern.startswith("**/", i):
            out += "(?:.*/)?"
            i += 3
        elif pattern.startswith("**", i):
            out += ".*"
            i += 2
        elif pattern[i] == "*":
            out += "[^/]*"
            i += 1
        elif pattern[i] == "?":
            out += "[^/]"
            i += 1
        else:
            out += re.escape(pattern[i])
            i += 1
    return re.compile("^" + out + "$")


def load_map(path=MAP_PATH):
    with open(path) as f:
        m = json.load(f)
    for r in m["rules"]:
        r["_res"] = [glob_re(p) for p in r["paths"]]
        r.setdefault("mac", True)
    return m


def rule_for(m, path):
    for r in m["rules"]:
        if any(x.match(path) for x in r["_res"]):
            return r
    return None


def expand(m, names):
    """Group names and test names to a set of tests; "all" stays "all"."""
    if names == "all":
        return "all"
    tests = set()
    for n in names:
        if n == "all":
            return "all"
        if n in m["groups"]:
            tests.update(m["groups"][n])
        else:
            tests.add(n)
    return tests


# ---------- UITests/VirtUITests.swift: which tests a diff touches ----------

MEMBER = re.compile(r"^    (?:(?:override|private|fileprivate|final|lazy|@MainActor)\s+)*"
                    r"(func|static\s+let|static\s+var|static\s+func|let|var|struct|enum|class)\s+(\w+)")
COMMENT = re.compile(r"^    //")


def members(source):
    """[(name, kind, first, last)] with 1-based line numbers; a member's span starts at the comment lines just above
    it and ends where the next member's span starts (or at the class's closing brace)."""
    lines = source.split("\n")
    starts = []
    in_text = False  # inside a multi-line string (the stand-in pages' HTML and scripts): never a member
    for i, line in enumerate(lines, 1):
        mm = None if in_text else MEMBER.match(line)
        if line.count('"""') % 2:
            in_text = not in_text
        if mm:
            word = mm.group(1).split()
            kind = "func" if word[-1] == "func" and word[0] != "static" else ("static" if word[0] == "static" else "other")
            first = i
            while first > 1 and COMMENT.match(lines[first - 2]) and not lines[first - 2].strip().startswith("// MARK"):
                first -= 1
            starts.append([mm.group(2), kind, first, i])
    close = max((i for i, l in enumerate(lines, 1) if l.startswith("}")), default=len(lines))
    out = []
    for k, (name, kind, first, _) in enumerate(starts):
        last = (starts[k + 1][2] - 1) if k + 1 < len(starts) else close - 1
        out.append((name, kind, first, last))
    return out, lines


def code_only(lines):
    """The lines as code: a multi-line string's text (a stand-in page's HTML) and whole-line comments left out, so a
    word in a page's text or a doc comment is never taken for a use of a helper of the same name."""
    out, in_text = [], False
    for line in lines:
        n = line.count('"""')
        if not in_text and not line.lstrip().startswith("//"):  # whole-line comments say "page" too
            out.append(line.split('"""')[0] if n else line)
        if n % 2:
            in_text = not in_text
    return "\n".join(out)


def ui_tests_touched(source, changed_lines):
    """The tests to run for changed lines of the UI test file: tests whose own lines changed, and the tests that use
    (directly or through other helpers) a helper or a stand-in page whose lines changed. "all" for setUp and for
    lines outside every member (the imports, the class's own line)."""
    mems, lines = members(source)
    tests = {name for name, kind, _, _ in mems if kind == "func" and name.startswith("test")}
    body = {name: code_only(lines[a - 1:b]) for name, _, a, b in mems}
    kinds = {name: kind for name, kind, _, _ in mems}
    helpers = [n for n in body if n not in tests]

    def refs(name):
        text = body[name]
        found = set()
        for h in helpers:
            if h == name:
                continue
            if kinds[h] == "static":
                # a test says Self.page; one stand-in page says another's name bare (friendsQuietPage = friendsPage...)
                pat = rf"\b(?:Self|VirtUITests)\.{h}\b" if kinds[name] != "static" else rf"\b{h}\b"
            elif kinds[h] == "func":
                pat = rf"\b{h}\s*[({{]"
            else:  # an instance property or a nested type: any mention
                pat = rf"\b{h}\b"
            if re.search(pat, text):
                found.add(h)
        return found

    uses = {n: refs(n) for n in body}
    closure = {}
    for t in tests:
        seen, todo = set(), list(uses[t])
        while todo:
            h = todo.pop()
            if h in seen:
                continue
            seen.add(h)
            todo.extend(uses.get(h, ()))
        closure[t] = seen

    hit = set()
    for ln in changed_lines:
        if ln < 1:
            return "all"
        text = lines[ln - 1].strip() if ln <= len(lines) else ""
        if text == "" or text.startswith("// MARK"):
            continue  # a blank line or a section title changes nothing
        owner = next((m for m in mems if m[2] <= ln <= m[3]), None)
        if owner is None:
            return "all"  # imports, the class line, its closing brace
        name = owner[0]
        if name in ("setUp", "tearDown", "setUpWithError", "tearDownWithError"):
            return "all"
        if name in tests:
            hit.add(name)
        else:
            hit.update(t for t in tests if name in closure[t])
    return hit


def changed_lines(base, head, path):
    """New-file line numbers the diff touches; a pure deletion counts the lines on both sides of it."""
    out = git("diff", "-U0", base, head, "--", path) or ""
    nums = set()
    for mm in re.finditer(r"^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@", out, re.M):
        start, count = int(mm.group(1)), int(mm.group(2) if mm.group(2) is not None else 1)
        if count == 0:
            nums.update({start, start + 1})
        else:
            nums.update(range(start, start + count))
    return nums


# ---------- the plan ----------

def region_tests(rule, source, lines_changed):
    """A rule with `regions`: the file split where each region's `from` pattern first matches (at HEAD); changed lines
    before the first region take the rule's own tests. A pattern that's gone (the code moved) gives the whole file
    the rule's own tests."""
    lines = source.split("\n")
    starts = []
    for reg in rule["regions"]:
        rx = re.compile(reg["from"])
        at = next((i for i, l in enumerate(lines, 1) if rx.search(l)), None)
        if at is None:
            return rule["tests"]
        starts.append((at, reg["tests"]))
    starts.sort(key=lambda x: x[0])
    names = []
    for ln in sorted(lines_changed):
        text = lines[ln - 1].strip() if 0 < ln <= len(lines) else "?"
        if text == "" or text.startswith("// MARK"):
            continue  # a blank line or a section title changes nothing
        part = rule["tests"]
        for at, tests in starts:
            if ln >= at:
                part = tests
        if part == "all":
            return "all"
        names.extend(part)
    return names


def plan_for(m, files, ui_source=None, ui_changed=None, sources=None):
    """files: [(status, path)]. Returns dict(mac, tests ("all" or set), reasons [(path, what)], unmapped [paths]).
    sources: {path: (text at HEAD, changed new-file line numbers)} for rules with `regions`."""
    mac = False
    tests = set()
    reasons, unmapped = [], []
    for st, path in files:
        if path == UI_TESTS:
            if st in ("A", "D") or ui_source is None:
                got = "all"
            else:
                got = ui_tests_touched(ui_source, ui_changed or set())
            mac = True
            reasons.append((path, "all" if got == "all" else sorted(got)))
        else:
            r = rule_for(m, path)
            if r is None:
                got = "all"
                mac = True
                unmapped.append(path)
                reasons.append((path, "all (no rule)"))
            else:
                names = r["tests"]
                if r.get("regions") and st not in ("A", "D") and sources and path in sources:
                    names = region_tests(r, *sources[path])
                got = expand(m, names)
                mac = mac or r["mac"]
                reasons.append((path, ("all" if got == "all" else sorted(got)) if (got or r["mac"]) else "none (no Mac needed)"))
        if got == "all" or tests == "all":
            tests = "all"
        else:
            tests |= got
    if mac and tests != "all":
        tests = tests | {m["smoke"]}
    return {"mac": mac, "tests": tests, "reasons": reasons, "unmapped": unmapped}


def all_tests(source):
    mems, _ = members(source)
    return [n for n, k, _, _ in mems if k == "func" and n.startswith("test")]


# ---------- GitHub (through gh, with the workflow's own token) ----------

def gh_json(path):
    r = subprocess.run(["gh", "api", path], capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError(r.stderr.strip()[:200])
    return json.loads(r.stdout)


MAC_JOB = "Mac: build and UI tests"


EVERY = "every UI test"  # in the Mac job's name when the plan ran them all (mac.yml)


def mac_job_passed(repo, run_id, every):
    """A changed run counts only if its Mac job ran and passed (not one whose plan needed no Mac), and, unless the
    map's base is "last-green-run", only if it ran every UI test (then it's as good as a full run for the UI tests)."""
    jobs = gh_json(f"repos/{repo}/actions/runs/{run_id}/jobs?per_page=20").get("jobs", [])
    return any(j.get("name", "").startswith(MAC_JOB) and j.get("conclusion") == "success"
               and (not every or EVERY in j.get("name", "")) for j in jobs)


def last_green(repo, head, any_changed=False):
    """The newest commit, an ancestor of head (or head itself), where every UI test passed: a green full Mac run, or a
    green changed run whose plan ran every UI test. With any_changed (the map's "base": "last-green-run"), any green
    changed run whose Mac job ran counts. Returns (sha, what)."""
    data = gh_json(f"repos/{repo}/actions/workflows/mac.yml/runs?status=success&per_page=60")
    found = []
    for run in data.get("workflow_runs", []):
        mm = re.match(r"^Mac build: (full|changed)\b", run.get("display_title", ""))
        if not mm:
            continue
        sha = run["head_sha"]
        if not rev(sha) or not is_ancestor(sha, head):
            continue
        found.append((distance(sha, head), sha, mm.group(1), run["id"]))
    for _, sha, scope, run_id in sorted(found):
        if scope == "full":
            return sha, "full"
        if mac_job_passed(repo, run_id, every=not any_changed):
            return sha, "changed"
    return None, None


def core_covered(repo, head):
    """True when a core.yml run passed (or is running now on this very commit) on a commit whose Core/ is this one's."""
    tree = git("rev-parse", f"{head}:Core", check=False)
    if not tree:
        return True
    data = gh_json(f"repos/{repo}/actions/workflows/core.yml/runs?per_page=60")
    head_sha = rev(head)
    for run in data.get("workflow_runs", []):
        sha = run["head_sha"]
        ok = run.get("conclusion") == "success" or (sha == head_sha and run.get("status") in ("queued", "in_progress", "waiting", "pending"))
        if ok and rev(sha) and git("rev-parse", f"{sha}:Core", check=False) == tree:
            return True
    return False


def choose_base(head, repo, use_api, notes, mode="full-or-branch-point"):
    """The newest of: the branch point from post-119, and the last green Mac run on an ancestor that ran every UI test
    (full, or changed with every test planned; with the map's "base": "last-green-run", any green changed run)."""
    head_sha = rev(head)
    mb = git("merge-base", head, RELEASE_LINE, check=False) if rev(RELEASE_LINE) else None
    if mb == head_sha:
        mb = None  # on post-119 itself, or a branch with nothing of its own yet: only a green run can be the base
    green, green_scope = None, None
    if use_api:
        try:
            green, green_scope = last_green(repo, head_sha, any_changed=(mode == "last-green-run"))
        except Exception as e:  # no answer: the branch point alone
            notes.append(f"couldn't read the last green Mac run ({e}); using the branch point")
    cands = [c for c in (mb, green) if c]
    if not cands:
        return None, "no base (this is the branch point, or there's no origin/post-119, and no green Mac run tested an ancestor)"
    base = min(cands, key=lambda c: distance(c, head_sha))
    what = f"the last green {green_scope} Mac run" if base == green else "the branch point from post-119"
    return base, f"{what} ({base[:8]})"


def summary_lines(plan, scope, base_note, total, core, notes):
    out = [f"## Mac plan: {scope}", ""]
    if scope == "changed":
        out.append(f"Compared with {base_note}.")
    for n in notes:
        out.append(f"- note: {n}")
    if scope == "changed":
        if not plan["mac"]:
            out.append("**No Mac run needed**: only docs, scripts or Core changed (Linux covers Core). The app build "
                       "with them waits for the next Mac run, and the full run before a TestFlight build.")
        else:
            t = plan["tests"]
            out.append(f"UI tests: {'all ' + str(total) if t == 'all' else str(len(t)) + ' of ' + str(total)}")
        if plan["reasons"]:
            out += ["", "| file | tests |", "| --- | --- |"]
        for path, what in plan["reasons"]:
            w = what if isinstance(what, str) else (", ".join(x.removeprefix("test") for x in what) or "the smoke test")
            out.append(f"| `{path}` | {w} |")
        if plan["unmapped"]:
            out.append("")
            out.append("Files with no rule in .github/ui-test-map.json run every test; give them a rule: "
                       + ", ".join(f"`{p}`" for p in plan["unmapped"]))
    out.append("")
    out.append(f"VirtCore's tests: {'on the Mac (full)' if scope == 'full' else ('on Linux in this run' if core else 'already passed in core.yml on this Core/ tree')}")
    return out


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--scope", default="changed", choices=["changed", "full"])
    ap.add_argument("--only", default="")
    ap.add_argument("--head", default="HEAD")
    ap.add_argument("--base")
    ap.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY", "wayloncore/virt-app"))
    ap.add_argument("--no-api", action="store_true")
    ap.add_argument("--explain", action="store_true", help="print the plan for --base..--head and stop")
    ap.add_argument("--github-output", default=os.environ.get("GITHUB_OUTPUT"))
    a = ap.parse_args(argv)

    m = load_map()
    head = rev(a.head) or sys.exit(f"no such commit: {a.head}")
    ui_source = git("show", f"{head}:{UI_TESTS}", check=False) or ""
    total = len(all_tests(ui_source))
    notes = []
    only = " ".join(a.only.split())
    scope = "only" if only else a.scope
    use_api = not (a.no_api or a.explain)

    plan = {"mac": True, "tests": "all", "reasons": [], "unmapped": []}
    base_note = ""
    base = None
    if scope == "changed":
        if a.base:
            base, base_note = rev(a.base), f"{a.base} (given)"
        else:
            base, base_note = choose_base(head, a.repo, use_api, notes, m.get("base", "full-or-branch-point"))
        if base is None:
            notes.append(f"{base_note}: every test runs")
            base_note = "nothing"
        else:
            files = changed_files(base, head)
            ui_changed = changed_lines(base, head, UI_TESTS) if any(p == UI_TESTS for _, p in files) else set()
            sources = {}
            for st, p in files:
                r = rule_for(m, p)
                if r and r.get("regions") and st not in ("A", "D"):
                    sources[p] = (git("show", f"{head}:{p}", check=False) or "", changed_lines(base, head, p))
            plan = plan_for(m, files, ui_source, ui_changed, sources)
            if not files:
                plan = {"mac": False, "tests": set(), "reasons": [], "unmapped": []}
                notes.append("nothing changed since then")

    core = False
    if scope != "full":
        try:
            core = (not core_covered(a.repo, head)) if use_api else True
        except Exception as e:
            notes.append(f"couldn't read core.yml's runs ({e}); VirtCore's tests run on Linux")
            core = True

    if scope == "only":
        only_values = only
    elif plan["tests"] == "all" or scope == "full":
        only_values = ""
    else:
        only_values = " ".join(f"{TARGET}/{t}" for t in sorted(plan["tests"]))
    if scope == "only":
        count = len(only.split())
    elif scope == "full" or plan["tests"] == "all":
        count = total
    else:
        count = len(plan["tests"])
    mac = plan["mac"] if scope == "changed" else True

    lines = summary_lines(plan, scope, base_note, total, core, notes)
    print("\n".join(lines))
    if a.explain:
        return 0
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as f:
            f.write("\n".join(lines) + "\n")
    if a.github_output:
        with open(a.github_output, "a") as f:
            f.write(f"mac={'true' if mac else 'false'}\n")
            f.write(f"scope={scope}\n")
            f.write(f"only={only_values}\n")
            f.write(f"core={'true' if core else 'false'}\n")
            f.write(f"base={base or ''}\n")
            f.write(f"count={count if mac else 0}\n")
            every = mac and (scope == "full" or (scope == "changed" and plan["tests"] == "all"))
            n = count if mac else 0
            f.write(f"label={EVERY if every else (str(n) + (' UI test' if n == 1 else ' UI tests'))}\n")
    print(f"PLAN mac={mac} scope={scope} count={count if mac else 0} core={core} base={(base or '')[:8]}")
    if mac:
        print(f"PLAN only={only_values or '(every UI test)'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
