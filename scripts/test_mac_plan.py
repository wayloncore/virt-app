"""Offline tests for scripts/mac_plan.py and .github/ui-test-map.json (no git history, no network): the plan job in
mac.yml runs them before a `changed` plan, and listing.yml's test job finds them too (`unittest discover`).

    python3 -I -m unittest discover -s scripts -p 'test_mac_plan.py' -v
"""
import os
import re
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mac_plan as mp  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
def read(path):
    with open(os.path.join(ROOT, path)) as f:
        return f.read()


UI = read(mp.UI_TESTS)
MAP = mp.load_map()
ALL = set(mp.all_tests(UI))


def plan(*paths, status="M", ui_lines=None):
    return mp.plan_for(MAP, [(status, p) for p in paths], UI, ui_lines or set())


def tests_of(group):
    return set(MAP["groups"][group])


class TheMap(unittest.TestCase):
    def test_every_name_in_a_group_is_a_ui_test(self):
        for g, names in MAP["groups"].items():
            for n in names:
                self.assertIn(n, ALL, f"group {g}: {n} isn't a test in {mp.UI_TESTS}")

    def test_every_ui_test_is_in_a_group(self):
        grouped = {n for names in MAP["groups"].values() for n in names}
        missing = sorted(ALL - grouped)
        self.assertEqual(missing, [], "add each new UI test to a group in .github/ui-test-map.json, so a change to "
                                      "the files it covers runs it")

    def test_every_rule_names_known_groups_or_tests(self):
        for r in MAP["rules"]:
            if r["tests"] == "all":
                continue
            for n in r["tests"]:
                self.assertTrue(n in MAP["groups"] or n in ALL, f"{r['paths']}: unknown {n}")

    def test_the_smoke_test_is_a_ui_test(self):
        self.assertIn(MAP["smoke"], ALL)

    def test_every_app_file_has_a_rule(self):
        # an app file with no rule runs every test; the map should name each one that's there today
        for top in ("App", "Shared", "Widget", "Core/Sources/VirtCore"):
            for dirpath, _, names in os.walk(os.path.join(ROOT, top)):
                for name in names:
                    path = os.path.relpath(os.path.join(dirpath, name), ROOT)
                    if path.startswith("App/Bundle/") and name != ".gitkeep":
                        continue  # filled by fetch_bundle.py on the runner, never in git
                    self.assertIsNotNone(mp.rule_for(MAP, path), f"{path} has no rule")


    def test_every_region_starts_where_its_file_says(self):
        for r in MAP["rules"]:
            for reg in r.get("regions", []):
                for path in r["paths"]:
                    text = read(path)
                    self.assertRegex(text, re.compile(reg["from"], re.M),
                                     f"{path}: no line matches {reg['from']!r}; update its region in .github/ui-test-map.json")


class Globs(unittest.TestCase):
    def test_globs(self):
        g = mp.glob_re
        self.assertTrue(g("docs/**").match("docs/brand/virt-v-flat.svg"))
        self.assertTrue(g("**/*.md").match("CLAUDE.md"))
        self.assertTrue(g("**/*.md").match("App/Sounds/LICENSES.md"))
        self.assertFalse(g("App/*.swift").match("App/Sounds/x.swift"))
        self.assertTrue(g("App/Sounds/**").match("App/Sounds/virt-tick.caf"))
        self.assertFalse(g("Core/Tests/**").match("Core/Sources/VirtCore/Door.swift"))


class Plans(unittest.TestCase):
    def test_docs_scripts_and_core_only_need_no_mac(self):
        for paths in (["docs/walk-bridge.md"], ["CLAUDE.md", "README.md"], ["scripts/asc.py", "scripts/mac_plan.py"],
                      ["Core/Tests/VirtCoreTests/WalkTests.swift"], ["Core/Sources/VirtCore/WalkBoard.swift"],
                      ["Core/Sources/VirtCore/Navigation.swift", "Core/Package.swift"], [".github/ui-test-map.json"],
                      [".github/workflows/testflight.yml", ".github/workflows/core.yml"]):
            self.assertFalse(plan(*paths)["mac"], paths)

    def test_an_app_file_runs_its_tests_and_the_smoke_test(self):
        p = plan("App/Walks.swift")
        self.assertTrue(p["mac"])
        self.assertEqual(p["tests"], tests_of("walks") | tests_of("walkMap") | {MAP["smoke"]})

    def test_core_joins_a_run_something_else_started(self):
        p = plan("App/Prefs.swift", "Core/Sources/VirtCore/WalkBoard.swift")
        self.assertTrue(p["mac"])
        self.assertTrue(tests_of("walks") <= p["tests"])
        self.assertTrue(tests_of("settings") <= p["tests"])

    def test_a_core_file_with_no_rule_of_its_own_runs_everything_when_the_mac_runs(self):
        self.assertEqual(plan("App/Push.swift", "Core/Sources/VirtCore/BridgeMessage.swift")["tests"], "all")
        self.assertFalse(plan("Core/Sources/VirtCore/BridgeMessage.swift")["mac"])

    def test_the_hubs_run_everything(self):
        for f in ("App/ShellController.swift", "App/Engine.swift", "App/AppMain.swift", "project.yml", "Shared/Shared.swift"):
            self.assertEqual(plan(f)["tests"], "all", f)

    def test_an_unmapped_file_runs_everything(self):
        for f in ("App/NewThing.swift", "Widget/NewWidget.swift", "Shared/More.swift", "Gemfile", "UITests/Other.swift"):
            p = plan(f)
            self.assertTrue(p["mac"], f)
            self.assertEqual(p["tests"], "all", f)
            self.assertEqual(p["unmapped"], [f])

    def test_the_workflow_itself_is_a_build_and_the_smoke_test(self):
        p = plan(".github/workflows/mac.yml")
        self.assertTrue(p["mac"])
        self.assertEqual(p["tests"], {MAP["smoke"]})

    def test_privacy_manifests_are_a_build(self):
        self.assertEqual(plan("Privacy/App/PrivacyInfo.xcprivacy")["tests"], {MAP["smoke"]})

    def test_a_new_or_deleted_ui_test_file_runs_everything(self):
        self.assertEqual(plan(mp.UI_TESTS, status="A")["tests"], "all")


def line_of(pattern):
    for i, line in enumerate(UI.split("\n"), 1):
        if re.search(pattern, line):
            return i
    raise AssertionError(pattern)


class Regions(unittest.TestCase):
    def rule(self, path):
        return mp.rule_for(MAP, path)

    def engine(self, pattern, offset=1):
        text = read("App/Engine.swift")
        n = next(i for i, l in enumerate(text.split("\n"), 1) if re.search(pattern, l))
        return mp.plan_for(MAP, [("M", "App/Engine.swift")], UI, set(), {"App/Engine.swift": (text, {n + offset})})

    def test_engines_walk_extension_runs_the_walk_tests(self):
        p = self.engine(r"^extension Engine \{")
        self.assertEqual(p["tests"], tests_of("walks") | tests_of("walkMap") | {MAP["smoke"]})

    def test_the_bridges_way_in_and_the_status_line_run_everything(self):
        self.assertEqual(self.engine(r"func receive\(_ message: BridgeMessage\)")["tests"], "all")
        self.assertEqual(self.engine(r"var status: String \{")["tests"], "all")
        self.assertEqual(self.engine(r"^import ", 0)["tests"], "all")

    def test_engines_sections(self):
        p = self.engine(r"func keepAwake\(now: Date\) -> Bool")
        self.assertEqual(p["tests"], tests_of("timer") | {MAP["smoke"]})
        p = self.engine(r"func startFresh\(\)")
        self.assertTrue(tests_of("accounts") <= p["tests"])
        self.assertNotIn("testWalkOrRunOnTheNativeMap", p["tests"])

    def test_the_notification_delegate_runs_push_fasting_and_today(self):
        p = self.engine(r"^final class AlertPresenter")
        self.assertEqual(p["tests"], tests_of("push") | tests_of("fasting") | tests_of("today") | {MAP["smoke"]})

    def test_a_section_of_the_web_view(self):
        path = "App/ShellController.swift"
        text = read(path)
        n = next(i for i, l in enumerate(text.split("\n"), 1) if "// MARK: - Walk or run's maps" in l)
        p = mp.plan_for(MAP, [("M", path)], UI, set(), {path: (text, {n + 3})})
        self.assertEqual(p["tests"], tests_of("walkMap") | {MAP["smoke"]})
        p = mp.plan_for(MAP, [("M", path)], UI, set(), {path: (text, {n + 3, 20})})
        self.assertEqual(p["tests"], "all", "the class's start reaches every test")

    def test_a_region_whose_line_is_gone_gives_the_whole_file_its_rules_tests(self):
        r = {"tests": "all", "regions": [{"from": "^extension Nothing", "tests": ["walks"]}]}
        self.assertEqual(mp.region_tests(r, "a\nb\n", {2}), "all")

    def test_without_its_text_a_region_file_takes_its_rules_tests(self):
        self.assertEqual(plan("App/Engine.swift")["tests"], "all")


class Bases(unittest.TestCase):
    """The base a changed run compares with, from made-up runs (no git history or network needed)."""
    # commits on one line, oldest first: b0 (the branch point) .. b4 (HEAD)
    LINE = ["b0", "b1", "b2", "b3", "b4"]

    def setUp(self):
        self.saved = {n: getattr(mp, n) for n in ("gh_json", "rev", "is_ancestor", "distance", "git")}
        idx = self.LINE.index
        mp.rev = lambda r: {"HEAD": "b4", mp.RELEASE_LINE: "p9"}.get(r, r if r in self.LINE else None)
        mp.is_ancestor = lambda a, b: idx(a) <= idx(b)
        mp.distance = lambda a, b: idx(b) - idx(a)
        mp.git = lambda *a, **k: "b0" if a[0] == "merge-base" else None
        self.runs, self.jobs = [], {}
        mp.gh_json = lambda path: ({"jobs": self.jobs.get(int(path.split("/runs/")[1].split("/")[0]), [])}
                                   if "/jobs" in path else {"workflow_runs": self.runs})

    def tearDown(self):
        for n, f in self.saved.items():
            setattr(mp, n, f)

    def run_(self, rid, sha, title, job=None):
        self.runs.append({"id": rid, "head_sha": sha, "display_title": f"Mac build: {title} · x"})
        if job:
            self.jobs[rid] = [{"name": f"{mp.MAC_JOB} ({title}, {job})", "conclusion": "success"}]

    def base(self, mode="full-or-branch-point"):
        return mp.choose_base("HEAD", "o/r", True, [], mode)[0]

    def test_the_branch_point_with_no_green_run(self):
        self.assertEqual(self.base(), "b0")

    def test_a_green_full_run_is_a_checkpoint(self):
        self.run_(1, "b2", "full", "every UI test")
        self.assertEqual(self.base(), "b2")

    def test_a_changed_run_counts_only_if_it_ran_every_ui_test(self):
        self.run_(1, "b3", "changed", "6 UI tests")
        self.run_(2, "b1", "changed", mp.EVERY)
        self.assertEqual(self.base(), "b1")
        self.assertEqual(self.base("last-green-run"), "b3")

    def test_a_run_that_needed_no_mac_never_counts(self):
        self.run_(1, "b3", "changed")  # no Mac job
        self.assertEqual(self.base("last-green-run"), "b0")

    def test_only_runs_never_count(self):
        self.run_(1, "b3", "only", "2 UI tests")
        self.assertEqual(self.base("last-green-run"), "b0")


class UITestDiffs(unittest.TestCase):
    def touched(self, *lines):
        return mp.ui_tests_touched(UI, set(lines))

    def test_a_line_in_a_test_runs_that_test(self):
        ln = line_of(r"func testOfflineScreenAndRetry\(")
        self.assertEqual(self.touched(ln + 2), {"testOfflineScreenAndRetry"})

    def test_a_tests_doc_comment_belongs_to_it(self):
        ln = line_of(r"func testOfflineScreenAndRetry\(")
        self.assertEqual(self.touched(ln - 1), {"testOfflineScreenAndRetry"})

    def test_a_helper_runs_the_tests_that_use_it_even_through_another_helper(self):
        got = self.touched(line_of(r"func tapTaking\(") + 2)  # finishOnTheMap and sheetStates call it
        self.assertIn("testWalkOrRunOnTheNativeMap", got)
        self.assertIn("testAWalkComesBackAfterVirtIsKilled", got)
        self.assertNotIn("testOfflineScreenAndRetry", got)

    def test_a_stand_in_page_runs_the_tests_that_load_it(self):
        got = self.touched(line_of(r"static let friendsPage = ") + 3)
        self.assertIn("testScanningAFriendsCodeInsideVirt", got)
        self.assertIn("testSigningOutForgetsAHeldFriendsLink", got, "friendsQuietPage is made from friendsPage")
        self.assertNotIn("testFriendDoorOpensTraining", got, "that one loads friendPage")

    def test_a_word_in_a_page_or_a_comment_is_not_a_use(self):
        got = self.touched(line_of(r"static let page = ") + 3)
        self.assertNotIn("testFastingAlertsFollowThePagesList", got, "fastingPage's comment says 'the page'")
        self.assertIn("testBridgeTimerLiveActivityAndButtons", got)

    def test_set_up_the_class_and_the_imports_run_everything(self):
        self.assertEqual(self.touched(line_of(r"override func setUp\(")), "all")
        self.assertEqual(self.touched(1), "all")
        self.assertEqual(self.touched(line_of(r"^final class VirtUITests")), "all")

    def test_blank_lines_and_section_titles_change_nothing(self):
        self.assertEqual(self.touched(line_of(r"// MARK: - Fasting")), set())

    def test_launch_reaches_every_test(self):
        # testIntroFrames calls XCUIApplication's own launch(): uses are found by name, so it counts too (more tests,
        # never fewer, is the safe side)
        self.assertEqual(self.touched(line_of(r"func launch\(") + 2), ALL)

    def test_the_plan_adds_the_smoke_test(self):
        ln = line_of(r"func testOfflineScreenAndRetry\(")
        p = plan(mp.UI_TESTS, ui_lines={ln + 2})
        self.assertEqual(p["tests"], {"testOfflineScreenAndRetry", MAP["smoke"]})


class Members(unittest.TestCase):
    def test_a_made_up_file(self):
        src = "\n".join([
            "import XCTest",
            "final class VirtUITests: XCTestCase {",
            "    override func setUp() { }",
            "    func go() -> Int { 1 }",
            "",
            "    /// uses go",
            "    func testA() { _ = go(); _ = Self.p }",
            "    func testB() { let page = 1; _ = page }",
            "    let shared = 3",
            "    func testC() { _ = shared }",
            '    static let p = """',
            "    func notAMember() {}",
            "    let alsoText = 1",
            '    """',
            "    static let q = p.uppercased()",
            "    func testD() { _ = Self.q }",
            "}",
        ])
        names = [m[0] for m in mp.members(src)[0]]
        self.assertEqual(names, ["setUp", "go", "testA", "testB", "shared", "testC", "p", "q", "testD"])
        self.assertEqual(mp.ui_tests_touched(src, {4}), {"testA"})
        self.assertEqual(mp.ui_tests_touched(src, {6}), {"testA"})
        self.assertEqual(mp.ui_tests_touched(src, {9}), {"testC"})
        self.assertEqual(mp.ui_tests_touched(src, {12}), {"testA", "testD"}, "q is made from p")
        self.assertEqual(mp.ui_tests_touched(src, {17}), "all")


if __name__ == "__main__":
    unittest.main()
