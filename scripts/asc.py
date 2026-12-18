#!/usr/bin/env python3
"""App Store Connect helper for Virt's TestFlight workflow (copied from time2play-app's). Runs on a GitHub runner,
never prints a key.

  asc.py ready               checks the key works, registers the two App IDs if they're missing (the app and its
                             timer extension), turns on Sign in with Apple for the app's App ID if it's off (#578,
                             Training for friends), Associated Domains (Dec 17, 2026: a friend's link opens Virt) and
                             Push Notifications (Dec 18, 2026: Friends' invites arrive with Virt closed), and checks the
                             App Store Connect app exists
  asc.py signin              only the Sign in with Apple step
  asc.py signing OUTDIR      the App Store signing pieces: the distribution certificate and an App Store profile for
                             each bundle id
  asc.py wait BUILD          waits until build BUILD of version 1.0 is processed, then turns on internal testing
  asc.py status              lists the app's builds (number, state) for the log
  asc.py invite              sends the TestFlight invitation email again to the internal group's testers
  asc.py external            (#581, Tyler's go on 2026-11-22) the friends' external TestFlight: test information,
                             the "Friends" group with a public link, the newest processed build in it, and that build
                             sent to Beta App Review (TestFlight's review, not the App Store's)
  asc.py listing [--apply]   Virt's App Store listing from docs/app-store/listing.json and the screenshots beside it:
                             a dry run that reads App Store Connect and prints what it would change; --apply sets it.
                             Never submits, never touches App Privacy, the EU trader setting, the seller or legal name,
                             or App Review's contact (name, phone, email)

Reads ASC_KEY_PATH (the .p8 file), ASC_KEY_ID and ASC_ISSUER_ID from the environment.

The distribution certificate's private key isn't stored anywhere. It's re-made on each run from the App Store Connect
key (a one-way hash of it seeds the generator), so every run gets the same key, finds the certificate Apple already
issued for it, and Apple's limit on distribution certificates is never reached. A new App Store Connect key makes one
new certificate, once. Virt uses the same App Store Connect key and the same seed as time2play-app, so both apps
share one distribution certificate.

It never submits anything for App Store review. `external` sends a build to Beta App Review only (#581). `listing`
fills in the App Store page and stops there: Add for Review and Submit for Review are Tyler's.
"""
import base64, hashlib, hmac, json, os, re, sys, time, urllib.error, urllib.parse, urllib.request

API = "https://api.appstoreconnect.apple.com"
BUNDLE_ID = "com.tyleralocke.virt"
# every bundle id the build signs, with the name its App ID gets if it has to be registered
BUNDLES = {"com.tyleralocke.virt": "Virt", "com.tyleralocke.virt.timer": "Virt Timer"}
# entitlements a bundle's profile must carry; a profile without them (made before the capability) is replaced.
# Associated Domains (Dec 17, 2026) and push's aps-environment (Dec 18, 2026): the app only, never the timer extension
# (project.yml)
NEEDS = {"com.tyleralocke.virt": [b"com.apple.developer.applesignin", b"com.apple.developer.associated-domains",
                                  b"aps-environment"]}
# the env names the workflow reads each profile's name from
PROFILE_ENV = {"com.tyleralocke.virt": "VIRT_PROFILE_NAME", "com.tyleralocke.virt.timer": "VIRT_TIMER_PROFILE_NAME"}
VERSION = "1.0"


def die(msg):
    print(f"::error::{msg}")
    sys.exit(1)


def key_text():
    with open(os.environ["ASC_KEY_PATH"], "rb") as f:
        return f.read()


def token():
    import jwt  # pyjwt
    now = int(time.time())
    return jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 15 * 60, "aud": "appstoreconnect-v1"},
                      key_text(), algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})


def call(method, path, body=None, ok_missing=False, tries=4):
    url = path if path.startswith("http") else API + path
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method,
                                 headers={"Authorization": f"Bearer {token()}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except (urllib.error.URLError, TimeoutError) as e:
        code = getattr(e, "code", None)
        # Apple's API has passing 5xx errors (a 500 on GET /v1/bundleIds, Nov 17): wait and try again, reads only
        if tries > 1 and method == "GET" and (code is None or code >= 500):
            print(f"App Store Connect: {code or 'no answer'} to {method} {urllib.parse.urlparse(url).path}; trying again")
            time.sleep(10 * (5 - tries))
            return call(method, path, body, ok_missing, tries - 1)
        if not isinstance(e, urllib.error.HTTPError):
            raise
        detail = e.read().decode(errors="replace")
        if ok_missing and e.code == 404:
            return None
        # Apple's errors name the problem (a missing permission says FORBIDDEN_ERROR); they never contain the key
        print(f"App Store Connect said {e.code} to {method} {urllib.parse.urlparse(url).path}:\n{detail}")
        raise SystemExit(2)


def q(params):
    return "?" + urllib.parse.urlencode(params)


def the_app():
    apps = call("GET", "/v1/apps" + q({"filter[bundleId]": BUNDLE_ID}))["data"]
    apps = [a for a in apps if a["attributes"]["bundleId"] == BUNDLE_ID]
    if not apps:
        die(f"No App Store Connect app with bundle id {BUNDLE_ID} (App Store Connect -> Apps -> + -> New App)")
    return apps[0]


# ---------- signing ----------

class Stream:
    """A deterministic byte stream from a secret seed (SHA-512 in counter mode)."""
    def __init__(self, seed):
        self.seed, self.n, self.buf = seed, 0, b""

    def __call__(self, k):
        while len(self.buf) < k:
            self.buf += hashlib.sha512(self.seed + self.n.to_bytes(8, "big")).digest()
            self.n += 1
        out, self.buf = self.buf[:k], self.buf[k:]
        return out


def distribution_key():
    from Crypto.PublicKey import RSA  # pycryptodome, pinned in the workflow so the same seed makes the same key
    seed = hmac.new(key_text(), b"time2play app store distribution key v1", hashlib.sha256).digest()
    return RSA.generate(2048, randfunc=Stream(seed))


def signing(outdir):
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.x509.oid import NameOID

    os.makedirs(outdir, exist_ok=True)
    os.chmod(outdir, 0o700)
    rsa = distribution_key()
    pem = rsa.export_key(pkcs=8)
    key = serialization.load_pem_private_key(pem, password=None)
    n = key.public_key().public_numbers().n

    # the certificate Apple issued for this key, if there is one
    cert_id, cert_der = None, None
    for c in call("GET", "/v1/certificates" + q({"filter[certificateType]": "DISTRIBUTION", "limit": 200}))["data"]:
        der = base64.b64decode(c["attributes"]["certificateContent"])
        if x509.load_der_x509_certificate(der).public_key().public_numbers().n == n:
            cert_id, cert_der = c["id"], der
            break
    if cert_id:
        print(f"Distribution certificate: found ({cert_id})")
    else:
        csr = (x509.CertificateSigningRequestBuilder()
               .subject_name(x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "Time2Play GitHub builds"),
                                        x509.NameAttribute(NameOID.COUNTRY_NAME, "US")]))
               .sign(key, hashes.SHA256()))
        csr_pem = csr.public_bytes(serialization.Encoding.PEM).decode()
        made = call("POST", "/v1/certificates", {"data": {"type": "certificates", "attributes": {
            "certificateType": "DISTRIBUTION", "csrContent": csr_pem}}})["data"]
        cert_id, cert_der = made["id"], base64.b64decode(made["attributes"]["certificateContent"])
        print(f"Distribution certificate: made a new one ({cert_id})")

    # an App Store profile for each bundle id, with this certificate
    profiles = {b: profile_for(b, cert_id) for b in BUNDLES}

    # a .p12 the Mac's keychain accepts (its importer wants the older SHA-1 / 3DES packing), with a throwaway password
    from cryptography.hazmat.primitives.serialization import pkcs12
    import secrets
    password = secrets.token_hex(16).encode()
    enc = (serialization.PrivateFormat.PKCS12.encryption_builder().kdf_rounds(50000)
           .key_cert_algorithm(pkcs12.PBES.PBESv1SHA1And3KeyTripleDESCBC).hmac_hash(hashes.SHA1()).build(password))
    p12 = pkcs12.serialize_key_and_certificates(b"Virt distribution", key, x509.load_der_x509_certificate(cert_der), None, enc)
    with open(os.path.join(outdir, "dist.p12"), "wb") as f:
        f.write(p12)
    with open(os.path.join(outdir, "dist.p12.pass"), "wb") as f:
        f.write(password)
    with open(os.environ.get("GITHUB_ENV", os.devnull), "a") as env:
        for b, profile in profiles.items():
            with open(os.path.join(outdir, f"{b}.mobileprovision"), "wb") as f:
                f.write(base64.b64decode(profile["attributes"]["profileContent"]))
            env.write(f"{PROFILE_ENV[b]}={profile['attributes']['name']}\n")



# ---------- App IDs ----------

def bundle_id(identifier, register=True):
    """The App ID's App Store Connect id, registering it first if it's missing (its capabilities: sign_in_with_apple)."""
    found = call("GET", "/v1/bundleIds" + q({"filter[identifier]": identifier, "limit": 20}))["data"]
    found = [b for b in found if b["attributes"]["identifier"] == identifier]
    if found:
        print(f"App ID {identifier}: registered")
        return found[0]["id"]
    if not register:
        die(f"The App ID {identifier} isn't registered")
    made = call("POST", "/v1/bundleIds", {"data": {"type": "bundleIds", "attributes": {
        "identifier": identifier, "name": BUNDLES.get(identifier, identifier.replace(".", " ")), "platform": "IOS"}}})["data"]
    print(f"App ID {identifier}: registered it now")
    return made["id"]


def profile_for(identifier, cert_id):
    bundle = bundle_id(identifier)
    caps = call("GET", f"/v1/bundleIds/{bundle}/bundleIdCapabilities")["data"]
    print(f"  capabilities: " + (", ".join(sorted(c["attributes"]["capabilityType"] for c in caps)) or "none"))
    name = f"{BUNDLES[identifier]} App Store {cert_id[:6]}"
    profile = None
    found = call("GET", "/v1/profiles" + q({"filter[name]": name, "filter[profileType]": "IOS_APP_STORE",
                                             "include": "certificates", "limit": 50}))
    for p in found["data"]:
        certs = [c["id"] for c in p["relationships"]["certificates"]["data"] or []]
        if p["attributes"]["profileState"] == "ACTIVE" and cert_id in certs and carries(p, identifier):
            profile = p
    if profile:
        print(f"  App Store profile: found ({name})")
        return profile
    if found["data"]:  # same name but out of date: a fresh one with a dated name
        name = f"{name} {time.strftime('%Y%m%d%H%M')}"
    profile = call("POST", "/v1/profiles", {"data": {"type": "profiles", "attributes": {
        "name": name, "profileType": "IOS_APP_STORE"}, "relationships": {
        "bundleId": {"data": {"type": "bundleIds", "id": bundle}},
        "certificates": {"data": [{"type": "certificates", "id": cert_id}]}}}})["data"]
    print(f"  App Store profile: made ({name})")
    return profile


def carries(profile, identifier):
    """True if the profile has every entitlement the bundle needs (the profile's text names each one)."""
    content = base64.b64decode(profile["attributes"].get("profileContent") or "")
    return all(e in content for e in NEEDS.get(identifier, []))


def sign_in_with_apple():
    """Training for friends (#578): Sign in with Apple on the app's App ID, as its own primary App ID. Turning it on
    makes the App ID's old profiles invalid; the next signing run makes fresh ones that carry it."""
    bundle = bundle_id(BUNDLE_ID)
    caps = [c["attributes"]["capabilityType"] for c in call("GET", f"/v1/bundleIds/{bundle}/bundleIdCapabilities")["data"]]
    if "APPLE_ID_AUTH" in caps:
        print("Sign in with Apple: already on the App ID")
        return
    call("POST", "/v1/bundleIdCapabilities", {"data": {"type": "bundleIdCapabilities", "attributes": {
        "capabilityType": "APPLE_ID_AUTH",
        "settings": [{"key": "APPLE_ID_AUTH_APP_CONSENT", "options": [{"key": "PRIMARY_APP_CONSENT"}]}]},
        "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundle}}}}})
    print("Sign in with Apple: turned on for the App ID")


def associated_domains():
    """A friend's link opens Virt (Dec 17, 2026): Associated Domains on the app's App ID, for the universal links in
    project.yml (applinks:app.virtstrength.com and applinks:virtstrength.com; the website serves the
    apple-app-site-association). The app's App ID only, never the timer extension's. Like Sign in with Apple, turning
    it on makes the App ID's old profiles invalid; the next signing run makes fresh ones that carry it (NEEDS)."""
    bundle = bundle_id(BUNDLE_ID)
    caps = [c["attributes"]["capabilityType"] for c in call("GET", f"/v1/bundleIds/{bundle}/bundleIdCapabilities")["data"]]
    if "ASSOCIATED_DOMAINS" in caps:
        print("Associated Domains: already on the App ID")
        return
    call("POST", "/v1/bundleIdCapabilities", {"data": {"type": "bundleIdCapabilities", "attributes": {
        "capabilityType": "ASSOCIATED_DOMAINS"},
        "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundle}}}}})
    print("Associated Domains: turned on for the App ID")


def push_notifications():
    """Friends' invites arrive with Virt closed (Dec 18, 2026; docs/push-2026-12.md): Push Notifications on the app's
    App ID, for project.yml's aps-environment (production in the signed Release build). The app's App ID only, never the
    timer extension's. Like the others, turning it on makes the App ID's old profiles invalid; the next signing run makes
    fresh ones that carry it (NEEDS). The APNs key the server sends with is Tyler's to make, and lives only in the
    website's secrets: nothing here makes or reads one."""
    bundle = bundle_id(BUNDLE_ID)
    caps = [c["attributes"]["capabilityType"] for c in call("GET", f"/v1/bundleIds/{bundle}/bundleIdCapabilities")["data"]]
    if "PUSH_NOTIFICATIONS" in caps:
        print("Push Notifications: already on the App ID")
        return
    call("POST", "/v1/bundleIdCapabilities", {"data": {"type": "bundleIdCapabilities", "attributes": {
        "capabilityType": "PUSH_NOTIFICATIONS"},
        "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundle}}}}})
    print("Push Notifications: turned on for the App ID")


def probe():
    """One read from each part of the API, with Apple's answer, so a failing check shows whether it's everything
    (Apple, or the key) or one endpoint."""
    for path in ["/v1/apps?limit=1", "/v1/bundleIds?limit=1", "/v1/bundleIds?filter[identifier]=com.tyleralocke.virt",
                 "/v1/certificates?limit=1", "/v1/profiles?limit=1", "/v1/users?limit=1", "/v1/builds?limit=1"]:
        req = urllib.request.Request(API + path, headers={"Authorization": f"Bearer {token()}"})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                print(f"probe {path}: {r.status}")
        except urllib.error.HTTPError as e:
            body = e.read().decode(errors="replace")
            code = json.loads(body).get("errors", [{}])[0].get("code") if body.startswith("{") else ""
            print(f"probe {path}: {e.code} {code}")
        except Exception as e:  # no answer at all
            print(f"probe {path}: {type(e).__name__}")


def ready():
    for b in BUNDLES:
        bundle_id(b)
    sign_in_with_apple()
    associated_domains()
    push_notifications()
    app = the_app()
    print(f"App Store Connect app: {app['attributes']['name']} ({app['id']}), bundle id {app['attributes']['bundleId']}")
    print("READY")

# ---------- after the upload ----------

def builds(app_id, number=None):
    params = {"filter[app]": app_id, "sort": "-uploadedDate", "limit": 20, "fields[builds]": "version,processingState,uploadedDate,expired,usesNonExemptEncryption"}
    if number:
        params["filter[version]"] = number
    return call("GET", "/v1/builds" + q(params))["data"]


def status():
    app = the_app()
    print(f"App: {app['attributes']['name']} ({app['id']})")
    for b in builds(app["id"]):
        a = b["attributes"]
        print(f"  build {a['version']}: {a['processingState']} (uploaded {a['uploadedDate']})")


def internal_testing(app_id):
    # /v1/apps/{id}/betaGroups stopped listing the internal group on Nov 17 (time2play-app hit it); the filter works
    groups = call("GET", "/v1/betaGroups" + q({"filter[app]": app_id, "limit": 200,
                                                 "fields[betaGroups]": "name,isInternalGroup,hasAccessToAllBuilds"}))["data"]
    for g in groups:
        a = g["attributes"]
        print(f"Group: {a.get('name')} (internal: {a.get('isInternalGroup')}, every build: {a.get('hasAccessToAllBuilds')})")
    internal = [g for g in groups if g["attributes"].get("isInternalGroup")]
    if internal:
        group = internal[0]
        print(f"Internal testing group: {group['attributes']['name']} (already there)")
    else:
        group = call("POST", "/v1/betaGroups", {"data": {"type": "betaGroups", "attributes": {
            "name": "Tyler", "isInternalGroup": True, "hasAccessToAllBuilds": True},
            "relationships": {"app": {"data": {"type": "apps", "id": app_id}}}}})["data"]
        print("Internal testing group: made \"Tyler\" (every new build goes to it)")
    # add the Account Holder; internal testers have to be App Store Connect users
    try:
        users = call("GET", "/v1/users" + q({"filter[roles]": "ACCOUNT_HOLDER", "limit": 5}))["data"]
    except SystemExit:
        print("Couldn't list the team's users with this key; add yourself in TestFlight → Internal Testing")
        return
    have = call("GET", f"/v1/betaGroups/{group['id']}/betaTesters" + q({"limit": 50}))["data"]
    have_emails = {(t["attributes"].get("email") or "").lower() for t in have}
    for u in users:
        email = u["attributes"]["username"]
        print(f"::add-mask::{email}")
        if email.lower() in have_emails:
            print("The Account Holder is already an internal tester")
            continue
        try:
            call("POST", "/v1/betaTesters", {"data": {"type": "betaTesters", "attributes": {
                "email": email, "firstName": u["attributes"].get("firstName") or "Tyler",
                "lastName": u["attributes"].get("lastName") or "Locke"},
                "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": group["id"]}]}}}})
            print("Added the Account Holder as an internal tester")
        except SystemExit:
            print("Couldn't add the Account Holder as a tester with this key; add yourself in TestFlight → Internal Testing")


def invite():
    """Send (or send again) the TestFlight invitation email to everyone in the internal group (Tyler, Nov 17)."""
    app = the_app()
    internal_testing(app["id"])
    groups = call("GET", "/v1/betaGroups" + q({"filter[app]": app["id"], "limit": 200}))["data"]
    sent = 0
    for g in [g for g in groups if g["attributes"].get("isInternalGroup")]:
        for t in call("GET", f"/v1/betaGroups/{g['id']}/betaTesters" + q({"limit": 50}))["data"]:
            email = t["attributes"].get("email") or ""
            if email:
                print(f"::add-mask::{email}")
            try:
                call("POST", "/v1/betaTesterInvitations", {"data": {"type": "betaTesterInvitations", "relationships": {
                    "app": {"data": {"type": "apps", "id": app["id"]}},
                    "betaTester": {"data": {"type": "betaTesters", "id": t["id"]}}}}})
                sent += 1
            except SystemExit:
                print("Apple didn't send this one (the message above says why)")
    print(f"Invitations sent: {sent}")
    if not sent:
        die("No invitation went out; add yourself in App Store Connect -> TestFlight -> Internal Testing")


def wait(number, minutes=40):
    app = the_app()
    end = time.time() + minutes * 60
    state = None
    while time.time() < end:
        found = builds(app["id"], number)
        if found:
            state = found[0]["attributes"]["processingState"]
            print(f"{time.strftime('%H:%M:%S')} build {number}: {state}")
            if state in ("VALID", "FAILED", "INVALID"):
                break
        else:
            print(f"{time.strftime('%H:%M:%S')} build {number}: not listed yet")
        time.sleep(60)
    with open(os.environ.get("GITHUB_STEP_SUMMARY", os.devnull), "a") as f:
        f.write(f"Build {number} on App Store Connect: {state or 'not listed yet'}\n")
    internal_testing(app["id"])
    if state in ("FAILED", "INVALID"):
        die(f"Apple marked build {number} {state}; App Store Connect emails the reason")
    if state != "VALID":
        print(f"Build {number} is still processing after {minutes} minutes; it shows in TestFlight when Apple finishes")


# ---------- the friends' external TestFlight (#581) ----------

FEEDBACK_EMAIL = "hello@tyleralocke.com"
PRIVACY_URL = "https://virtstrength.com/privacy"
BETA_DESCRIPTION = ("Virt is a workout tracker. Pick a starter plan or build your own, log your sets, and rest with a "
                    "timer that keeps going on the lock screen and in the Dynamic Island. Your workouts stay in your own "
                    "account. No AI, no ads, no analytics.")
WHAT_TO_TEST = ("Sign in with Apple, pick a plan, and run a workout: log sets, let a rest timer run with the phone "
                "locked, and try the Log set button on the lock screen. Tell us anything that feels off.")
# the first screen since Nov 23: Sign in with Apple and Try a workout, no Get started or 13+ question; and since Nov 28
# nothing asks for Face ID or the passcode to open Virt, so there's no lock to explain
REVIEW_NOTES = ("Sign in with Apple on the first screen (any Apple ID works; no demo account needed), or tap Try a "
                "workout to look around without an account. After signing in, answer five quick questions for a plan, "
                "then start today's workout.")
GROUP = "Friends"


def one(path):
    r = call("GET", path, ok_missing=True)
    return (r or {}).get("data")


def external():
    app = the_app()
    aid = app["id"]

    # test information: what testers read in TestFlight, and where feedback goes
    locs = call("GET", f"/v1/apps/{aid}/betaAppLocalizations")["data"]
    attrs = {"description": BETA_DESCRIPTION, "feedbackEmail": FEEDBACK_EMAIL, "privacyPolicyUrl": PRIVACY_URL}
    loc = next((l for l in locs if l["attributes"]["locale"] == "en-US"), None)
    if loc:
        call("PATCH", f"/v1/betaAppLocalizations/{loc['id']}", {"data": {"type": "betaAppLocalizations", "id": loc["id"], "attributes": attrs}})
    else:
        call("POST", "/v1/betaAppLocalizations", {"data": {"type": "betaAppLocalizations", "attributes": dict(attrs, locale="en-US"),
            "relationships": {"app": {"data": {"type": "apps", "id": aid}}}}})
    print("Test information (description, feedback email, privacy link): set")

    # Beta App Review's contact and notes. The phone number is Tyler's to add in App Store Connect; never in the repo
    detail = one(f"/v1/apps/{aid}/betaAppReviewDetail")
    rattrs = {"contactFirstName": "Tyler", "contactLastName": "Locke", "contactEmail": FEEDBACK_EMAIL,
              "demoAccountRequired": False, "notes": REVIEW_NOTES}
    # Apple won't take the rest without a phone number; Tyler's own goes in by hand. Read back, never printed
    phone = detail["attributes"].get("contactPhone")
    if phone:
        rattrs["contactPhone"] = phone
        call("PATCH", f"/v1/betaAppReviewDetails/{detail['id']}", {"data": {"type": "betaAppReviewDetails", "id": detail["id"], "attributes": rattrs}})
        print("Review contact and notes: set")
    else:
        print("Review contact and notes: waiting for a phone number (Tyler adds it in TestFlight -> Test Information)")

    # the newest processed build
    valid = [b for b in builds(aid) if b["attributes"]["processingState"] == "VALID" and not b["attributes"].get("expired")]
    if not valid:
        die("No processed build to send")
    build = valid[0]
    num = build["attributes"]["version"]
    blocs = call("GET", f"/v1/builds/{build['id']}/betaBuildLocalizations")["data"]
    bloc = next((l for l in blocs if l["attributes"]["locale"] == "en-US"), None)
    if bloc:
        call("PATCH", f"/v1/betaBuildLocalizations/{bloc['id']}", {"data": {"type": "betaBuildLocalizations", "id": bloc["id"], "attributes": {"whatsNew": WHAT_TO_TEST}}})
    else:
        call("POST", "/v1/betaBuildLocalizations", {"data": {"type": "betaBuildLocalizations", "attributes": {"locale": "en-US", "whatsNew": WHAT_TO_TEST},
            "relationships": {"build": {"data": {"type": "builds", "id": build["id"]}}}}})
    print(f"Build {num}: What to Test set")

    # the external group with a public link
    groups = call("GET", "/v1/betaGroups" + q({"filter[app]": aid, "limit": 200}))["data"]
    group = next((g for g in groups if g["attributes"]["name"] == GROUP and not g["attributes"].get("isInternalGroup")), None)
    gattrs = {"publicLinkEnabled": True, "feedbackEnabled": True}
    if group:
        group = call("PATCH", f"/v1/betaGroups/{group['id']}", {"data": {"type": "betaGroups", "id": group["id"], "attributes": gattrs}})["data"]
    else:
        group = call("POST", "/v1/betaGroups", {"data": {"type": "betaGroups", "attributes": dict(gattrs, name=GROUP),
            "relationships": {"app": {"data": {"type": "apps", "id": aid}}}}})["data"]
    link = group["attributes"].get("publicLink")
    if not phone:
        # Apple won't put a build in an external group until the review information is complete
        die(f"Group {GROUP!r} is ready (public link: {link or 'shows once a build is approved'}). Beta App Review needs a "
            "contact phone number: App Store Connect -> Virt -> TestFlight -> Test Information -> Beta App Review "
            "Information. Then run this again (TestFlight workflow, check_only and external both true)")
    detail_b = one(f"/v1/builds/{build['id']}/buildBetaDetail") or {}
    print(f"Build {num}: external state {detail_b.get('attributes', {}).get('externalBuildState')}, "
          f"encryption answer {build['attributes'].get('usesNonExemptEncryption')}")

    # Beta App Review first (Apple may refuse a build in an external group before it's submitted)
    state = (one(f"/v1/builds/{build['id']}/betaAppReviewSubmission") or {}).get("attributes", {}).get("betaReviewState")
    if state:
        print(f"Build {num} is already with Beta App Review: {state}")
    else:
        call("POST", "/v1/betaAppReviewSubmissions", {"data": {"type": "betaAppReviewSubmissions",
            "relationships": {"build": {"data": {"type": "builds", "id": build["id"]}}}}})
        print(f"Build {num}: sent to Beta App Review")
    try:
        call("POST", f"/v1/betaGroups/{group['id']}/relationships/builds", {"data": [{"type": "builds", "id": build["id"]}]})
        print(f"Group {GROUP!r}: public link on, build {num} in it")
    except SystemExit:
        print(f"Group {GROUP!r}: build {num} not added yet (run this again once Apple approves it)")
    link = call("GET", f"/v1/betaGroups/{group['id']}")["data"]["attributes"].get("publicLink")
    msg = f"Friends' TestFlight link: {link or 'shows once Apple approves the build'}"
    print(msg)
    with open(os.environ.get("GITHUB_STEP_SUMMARY", os.devnull), "a") as f:
        f.write(msg + "\n")


# ---------- the App Store listing ----------
#
# `listing` reads docs/app-store/listing.json (the words from the website's docs/virt/app-store/listing.md) and the
# screenshot folders it names, reads what App Store Connect has now, and works out the writes that would make them
# match. Without --apply it only prints them. Every write goes through `guard`: only the endpoints and attributes in
# WRITES, never an App Review contact field, never a submission, App Privacy, the EU trader setting or the seller.
# The planning is plain functions of (listing, what's there now), so scripts/test_asc_listing.py tests it offline.

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LISTING = os.path.join(ROOT, "docs", "app-store", "listing.json")

# Apple's limits (App information and Platform version information pages, checked Nov 28, 2026)
LIMITS = {"name": (2, 30), "subtitle": (0, 30), "promotionalText": (0, 170), "description": (10, 4000)}
KEYWORDS_BYTES = 100
NOTES_BYTES = 4000
# The screenshot slots (Screenshot specifications, checked Nov 28, 2026). APP_IPHONE_67 is the API's largest iPhone
# slot, "iPhone with Dynamic Island (large display)" (6.9"); APP_IPHONE_61 is "iPhone with Dynamic Island (medium
# display)" (6.3"), the one Apple's page lists as required. Each takes these portrait sizes.
SCREEN_SIZES = {"APP_IPHONE_67": [(1320, 2868), (1290, 2796), (1260, 2736)], "APP_IPHONE_61": [(1206, 2622), (1179, 2556)]}
VERSION_TEXT = ("description", "keywords", "promotionalText", "supportUrl", "marketingUrl")
INFO_TEXT = ("name", "subtitle", "privacyPolicyUrl")
# the age rating questionnaire as the API has it since the 2025 ratings (4+, 9+, 13+, 16+, 18+)
AGE_BOOLS = ("parentalControls", "ageAssurance", "unrestrictedWebAccess", "userGeneratedContent", "messagingAndChat",
             "advertising", "healthOrWellnessTopics", "gambling", "lootBox", "socialMedia")
AGE_LEVEL_KEYS = ("profanityOrCrudeHumor", "horrorOrFearThemes", "alcoholTobaccoOrDrugUseOrReferences",
                  "matureOrSuggestiveThemes", "medicalOrTreatmentInformation", "sexualContentOrNudity",
                  "sexualContentGraphicAndNudity", "violenceCartoonOrFantasy", "violenceRealistic",
                  "violenceRealisticProlongedGraphicOrSadistic", "gunsOrOtherWeapons", "gamblingSimulated", "contests")
AGE_LEVELS = ("NONE", "INFREQUENT_OR_MILD", "FREQUENT_OR_INTENSE", "INFREQUENT", "FREQUENT")
AGE_OVERRIDES = ("NONE", "NINE_PLUS", "THIRTEEN_PLUS", "SIXTEEN_PLUS", "EIGHTEEN_PLUS", "UNRATED")
AGE_KEYS = AGE_BOOLS + AGE_LEVEL_KEYS + ("ageRatingOverrideV2",)
CONTENT_RIGHTS = ("USES_THIRD_PARTY_CONTENT", "DOES_NOT_USE_THIRD_PARTY_CONTENT")
RELEASE_TYPES = ("MANUAL", "AFTER_APPROVAL")
EDITABLE = ("PREPARE_FOR_SUBMISSION",)

# The only writes `listing` makes: method, path, and the attribute names its body may carry
WRITES = [
    ("PATCH", r"/v1/apps/[^/]+", {"contentRightsDeclaration"}),
    ("PATCH", r"/v1/appInfos/[^/]+", set()),  # relationships only: the categories
    ("PATCH", r"/v1/appInfoLocalizations/[^/]+", set(INFO_TEXT)),
    ("PATCH", r"/v1/ageRatingDeclarations/[^/]+", set(AGE_KEYS)),
    ("PATCH", r"/v1/appStoreVersions/[^/]+", {"copyright", "releaseType"}),
    ("PATCH", r"/v1/appStoreVersionLocalizations/[^/]+", set(VERSION_TEXT)),
    ("POST", r"/v1/appStoreVersionLocalizations", set(VERSION_TEXT) | {"locale"}),
    ("PATCH", r"/v1/appStoreReviewDetails/[^/]+", {"notes", "demoAccountRequired"}),
    ("POST", r"/v1/appStoreReviewDetails", {"notes", "demoAccountRequired"}),
    ("POST", r"/v1/appPriceSchedules", set()),
    ("POST", r"/v2/appAvailabilities", {"availableInNewTerritories"}),
    ("PATCH", r"/v1/territoryAvailabilities/[^/]+", {"available"}),
    ("POST", r"/v1/appScreenshotSets", {"screenshotDisplayType"}),
    ("POST", r"/v1/appScreenshots", {"fileName", "fileSize"}),
    ("PATCH", r"/v1/appScreenshots/[^/]+", {"uploaded", "sourceFileChecksum"}),
    ("DELETE", r"/v1/appScreenshots/[^/]+", set()),
    ("PATCH", r"/v1/appScreenshotSets/[^/]+/relationships/appScreenshots", set()),
]
INCLUDED_OK = {"startDate", "endDate", "available", "releaseDate", "preOrderEnabled"}
# never sent, anywhere in a body: App Review's contact and a demo account are Tyler's
NEVER = {"contactFirstName", "contactLastName", "contactPhone", "contactEmail", "demoAccountName", "demoAccountPassword"}


def _keys(x):
    if isinstance(x, dict):
        for k, v in x.items():
            yield k
            yield from _keys(v)
    elif isinstance(x, list):
        for v in x:
            yield from _keys(v)


def guard(method, path, body=None):
    """Refuses any write `listing` isn't meant to make (raises ValueError). Reads are always fine."""
    if method == "GET":
        return
    p = (urllib.parse.urlparse(path).path if path.startswith("http") else path).split("?")[0]
    for m, pattern, allowed in WRITES:
        if m != method or not re.fullmatch(pattern, p):
            continue
        data = (body or {}).get("data")
        attrs = set((data or {}).get("attributes", {})) if isinstance(data, dict) else set()
        if attrs - allowed:
            raise ValueError(f"listing never sends {sorted(attrs - allowed)} to {method} {p}")
        for inc in (body or {}).get("included", []):
            extra = set(inc.get("attributes", {})) - INCLUDED_OK
            if extra:
                raise ValueError(f"listing never sends {sorted(extra)} in what {method} {p} includes")
        bad = NEVER & set(_keys(body or {}))
        if bad:
            raise ValueError(f"listing never sends {sorted(bad)}")
        return
    raise ValueError(f"listing never makes {method} {p}")


def write(method, path, body=None):
    guard(method, path, body)
    return call(method, path, body)


def png_info(path):
    """(width, height, has_alpha) from a PNG's header, without any image library."""
    with open(path, "rb") as f:
        head = f.read(33)
    if head[:8] != b"\x89PNG\r\n\x1a\n" or head[12:16] != b"IHDR":
        return None
    w, h = int.from_bytes(head[16:20], "big"), int.from_bytes(head[20:24], "big")
    return w, h, head[25] not in (0, 2)  # 0 grey and 2 RGB have no alpha; 4 and 6 do, 3 (palette) may


def screenshot_files(listing, root=ROOT):
    """{display type: [{path, name, size, md5}]} in upload order (1.png, 2.png, …)."""
    out = {}
    for dt, folder in (listing.get("screenshots") or {}).items():
        d = os.path.join(root, folder)
        names = sorted((n for n in os.listdir(d) if n.lower().endswith(".png")), key=lambda n: (len(n), n)) if os.path.isdir(d) else []
        files = []
        for n in names:
            p = os.path.join(d, n)
            raw = open(p, "rb").read()
            label = folder.rstrip("/").split("/")[-1]
            files.append({"path": p, "name": f"virt-{label}-{n}", "size": len(raw), "md5": hashlib.md5(raw).hexdigest()})
        out[dt] = files
    return out


def check_listing(listing, files):
    """What's wrong with the listing or the screenshots before anything is sent; [] when it's ready."""
    bad = []
    for k, (lo, hi) in LIMITS.items():
        v = listing.get(k)
        if v is None and k == "name":
            continue
        if not isinstance(v, str) or not lo <= len(v) <= hi:
            bad.append(f"{k}: {len(v) if isinstance(v, str) else v!r} characters, Apple takes {lo} to {hi}")
    kw = listing.get("keywords") or ""
    if len(kw.encode()) > KEYWORDS_BYTES:
        bad.append(f"keywords: {len(kw.encode())} bytes, Apple takes {KEYWORDS_BYTES}")
    if any(len(w.strip()) <= 2 for w in kw.split(",")):
        bad.append("keywords: each one needs more than two characters")
    notes = (listing.get("review") or {}).get("notes") or ""
    if len(notes.encode()) > NOTES_BYTES:
        bad.append(f"review notes: {len(notes.encode())} bytes, Apple takes {NOTES_BYTES}")
    for k in ("supportUrl", "marketingUrl", "privacyPolicyUrl"):
        if not str(listing.get(k) or "").startswith("https://"):
            bad.append(f"{k}: needs an https address")
    if listing.get("contentRightsDeclaration") not in CONTENT_RIGHTS:
        bad.append("contentRightsDeclaration: one of " + ", ".join(CONTENT_RIGHTS))
    if listing.get("releaseType") not in RELEASE_TYPES:
        bad.append("releaseType: one of " + ", ".join(RELEASE_TYPES))
    age = listing.get("ageRating") or {}
    for k in AGE_KEYS:
        v = age.get(k)
        ok = isinstance(v, bool) if k in AGE_BOOLS else v in (AGE_OVERRIDES if k == "ageRatingOverrideV2" else AGE_LEVELS)
        if not ok:
            bad.append(f"ageRating.{k}: {v!r}")
    for k in set(age) - set(AGE_KEYS):
        bad.append(f"ageRating.{k}: not a question the API has")
    if listing.get("price") != "FREE" or listing.get("availability") != "ALL_TERRITORIES":
        bad.append("price and availability: only FREE in ALL_TERRITORIES is supported")
    for dt, fs in files.items():
        if dt not in SCREEN_SIZES:
            bad.append(f"screenshots: {dt} isn't a slot this knows")
            continue
        if not 1 <= len(fs) <= 10:
            bad.append(f"screenshots {dt}: {len(fs)} files, Apple takes 1 to 10")
        for f in fs:
            info = png_info(f["path"])
            if not info or (info[0], info[1]) not in SCREEN_SIZES[dt] or info[2]:
                bad.append(f"screenshots {dt}: {os.path.basename(f['path'])} is {info}, wants one of {SCREEN_SIZES[dt]} with no alpha")
    return bad


def _step(what, method, path, body, fields):
    return {"what": what, "method": method, "path": path, "body": body, "fields": fields}


def _diff(want, have, keys):
    """[(key, now, wanted)] for each key whose wanted value isn't None and differs from what's there."""
    return [(k, have.get(k), want[k]) for k in keys if want.get(k) is not None and want[k] != have.get(k)]


def plan_listing(listing, now, files, free_point=None):
    """The writes that make App Store Connect match the listing: (steps, notes). `now` is what snapshot() read;
    `notes` are what this can't do from here. Plain function: no network."""
    steps, notes = [], []
    app_id = now["app"]["id"]

    d = _diff(listing, now["app"], ["contentRightsDeclaration"])
    if d:
        steps.append(_step("Content rights", "PATCH", f"/v1/apps/{app_id}",
                           {"data": {"type": "apps", "id": app_id, "attributes": {k: w for k, _, w in d}}}, d))

    info = now.get("info")
    if not info:
        notes.append("No app information to edit (App Store Connect -> App Information)")
    else:
        rel, d = {}, []
        for k in ("primaryCategory", "secondaryCategory"):
            if listing.get(k) != info.get(k) and (listing.get(k) or info.get(k)):
                rel[k] = {"data": {"type": "appCategories", "id": listing[k]} if listing.get(k) else None}
                d.append((k, info.get(k), listing.get(k)))
        if rel:
            steps.append(_step("Category", "PATCH", f"/v1/appInfos/{info['id']}",
                               {"data": {"type": "appInfos", "id": info["id"], "relationships": rel}}, d))
        loc = now.get("infoLoc")
        if not loc:
            notes.append(f"No {listing['locale']} app information (name, subtitle, privacy policy) to edit")
        else:
            d = _diff(listing, loc, INFO_TEXT)
            if d:
                steps.append(_step("App information", "PATCH", f"/v1/appInfoLocalizations/{loc['id']}",
                                   {"data": {"type": "appInfoLocalizations", "id": loc["id"], "attributes": {k: w for k, _, w in d}}}, d))
        age = now.get("age")
        if not age:
            notes.append("No age rating declaration to edit (App Store Connect -> App Information -> Age Rating)")
        else:
            d = _diff(listing["ageRating"], age, AGE_KEYS)
            if d:
                steps.append(_step("Age rating", "PATCH", f"/v1/ageRatingDeclarations/{age['id']}",
                                   {"data": {"type": "ageRatingDeclarations", "id": age["id"], "attributes": {k: w for k, _, w in d}}}, d))

    v = now["version"]
    d = _diff(listing, v, ["copyright", "releaseType"])
    if d:
        steps.append(_step(f"Version {listing['version']}", "PATCH", f"/v1/appStoreVersions/{v['id']}",
                           {"data": {"type": "appStoreVersions", "id": v["id"], "attributes": {k: w for k, _, w in d}}}, d))
    vloc = now.get("versionLoc")
    if vloc:
        d = _diff(listing, vloc, VERSION_TEXT)
        if d:
            steps.append(_step(f"Version {listing['version']} text", "PATCH", f"/v1/appStoreVersionLocalizations/{vloc['id']}",
                               {"data": {"type": "appStoreVersionLocalizations", "id": vloc["id"], "attributes": {k: w for k, _, w in d}}}, d))
    else:
        d = _diff(listing, {}, VERSION_TEXT)
        steps.append(_step(f"Version {listing['version']} text ({listing['locale']}, new)", "POST", "/v1/appStoreVersionLocalizations",
                           {"data": {"type": "appStoreVersionLocalizations", "attributes": dict({k: w for k, _, w in d}, locale=listing["locale"]),
                                     "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": v["id"]}}}}}, d))

    review = listing.get("review") or {}
    have = now.get("review") or {}
    d = [(k, have.get(k), review[k]) for k in ("notes", "demoAccountRequired") if k in review and review[k] != have.get(k)]
    if d:
        attrs = {k: w for k, _, w in d}
        if have.get("id"):
            steps.append(_step("App Review notes", "PATCH", f"/v1/appStoreReviewDetails/{have['id']}",
                               {"data": {"type": "appStoreReviewDetails", "id": have["id"], "attributes": attrs}}, d))
        else:
            steps.append(_step("App Review notes (new)", "POST", "/v1/appStoreReviewDetails",
                               {"data": {"type": "appStoreReviewDetails", "attributes": attrs,
                                         "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": v["id"]}}}}}, d))

    price = now.get("price") or {}
    if not price.get("free"):
        if not free_point:
            notes.append("Price: couldn't find the free price point for the United States")
        else:
            steps.append(_step("Price", "POST", "/v1/appPriceSchedules", {
                "data": {"type": "appPriceSchedules", "relationships": {
                    "app": {"data": {"type": "apps", "id": app_id}},
                    "baseTerritory": {"data": {"type": "territories", "id": "USA"}},
                    "manualPrices": {"data": [{"type": "appPrices", "id": "${free}"}]}}},
                "included": [{"type": "appPrices", "id": "${free}", "attributes": {"startDate": None},
                              "relationships": {"appPricePoint": {"data": {"type": "appPricePoints", "id": free_point}}}}]},
                [("price", price.get("words") or "not set", "Free (United States base, every country)")]))

    av = now.get("availability")
    # China mainland is left out (Nov 28): selling there needs a security assessment, an AI-content declaration and an
    # ICP filing, which App Store Connect checks before it lets a version go to review.
    skip = set(listing.get("availabilityExcept") or [])
    every = [t for t in (now.get("territories") or []) if t not in skip]
    if av is None:
        steps.append(_step("Availability", "POST", "/v2/appAvailabilities", {
            "data": {"type": "appAvailabilities", "attributes": {"availableInNewTerritories": True}, "relationships": {
                "app": {"data": {"type": "apps", "id": app_id}},
                "territoryAvailabilities": {"data": [{"type": "territoryAvailabilities", "id": f"${{{t}}}"} for t in every]}}},
            "included": [{"type": "territoryAvailabilities", "id": f"${{{t}}}", "attributes": {"available": True, "releaseDate": None, "preOrderEnabled": False},
                          "relationships": {"territory": {"data": {"type": "territories", "id": t}}}} for t in every]},
            [("countries", "not set", f"all {len(every)}, and new ones as Apple adds them")]))
    else:
        for t in sorted(av["territories"]):
            ta = av["territories"][t]
            want = t not in skip
            if bool(ta.get("available")) != want:
                steps.append(_step(f"Availability: {t}", "PATCH", f"/v1/territoryAvailabilities/{ta['id']}",
                                   {"data": {"type": "territoryAvailabilities", "id": ta["id"], "attributes": {"available": want}}},
                                   [(t, "on" if ta.get("available") else "off", "on" if want else "off")]))
        missing = sorted(set(every) - set(av["territories"]))
        if missing:
            notes.append(f"Availability: {len(missing)} countries aren't on Virt's list ({', '.join(missing[:8])}…); add them in Pricing and Availability")
        if av.get("availableInNewTerritories") is False:
            notes.append("Availability: \"new countries or regions\" is off; the API can't change it on an existing list (Pricing and Availability)")

    shots = now.get("screenshots") or {}
    for dt, fs in files.items():
        cur = shots.get(dt) or {}
        have_sums = [s.get("checksum") for s in cur.get("shots", [])]
        done = all(s.get("state") == "COMPLETE" for s in cur.get("shots", []))
        if have_sums == [f["md5"] for f in fs] and done:
            continue
        steps.append({"what": f"Screenshots {dt}", "kind": "screenshots", "displayType": dt, "setId": cur.get("setId"),
                      "delete": [s["id"] for s in cur.get("shots", [])], "files": fs,
                      "fields": [(dt, f"{len(cur.get('shots', []))} there", f"{len(fs)} new, in order")]})
    return steps, notes


def all_pages(path):
    out, url = [], path
    while url:
        r = call("GET", url)
        out += r.get("data") or []
        url = (r.get("links") or {}).get("next")
    return out


def rel_id(path):
    r = call("GET", path, ok_missing=True)
    return ((r or {}).get("data") or {}).get("id")


def snapshot(listing):
    """What App Store Connect has now, read only. Never reads (or prints) App Review's contact details: only whether
    they're filled in."""
    app = the_app()
    aid = app["id"]
    a = app["attributes"]
    now = {"app": {"id": aid, "name": a.get("name"), "contentRightsDeclaration": a.get("contentRightsDeclaration")}}
    versions = all_pages(f"/v1/apps/{aid}/appStoreVersions" + q({"filter[platform]": "IOS", "limit": 50}))
    v = next((x for x in versions if x["attributes"].get("versionString") == listing["version"]), None)
    if not v:
        die(f"No version {listing['version']} for iOS in App Store Connect")
    va = v["attributes"]
    now["version"] = {"id": v["id"], "state": va.get("appVersionState") or va.get("appStoreState"),
                      "copyright": va.get("copyright"), "releaseType": va.get("releaseType")}
    build = call("GET", f"/v1/appStoreVersions/{v['id']}/build", ok_missing=True)
    now["build"] = (((build or {}).get("data") or {}).get("attributes") or {}).get("version")
    loc = next((l for l in all_pages(f"/v1/appStoreVersions/{v['id']}/appStoreVersionLocalizations")
                if l["attributes"].get("locale") == listing["locale"]), None)
    now["versionLoc"] = dict({"id": loc["id"]}, **{k: loc["attributes"].get(k) for k in VERSION_TEXT}) if loc else None

    infos = call("GET", f"/v1/apps/{aid}/appInfos")["data"]
    live = ("READY_FOR_SALE", "READY_FOR_DISTRIBUTION")
    info = next((i for i in infos if (i["attributes"].get("state") or i["attributes"].get("appStoreState")) not in live), None)
    if info:
        ia = info["attributes"]
        now["info"] = {"id": info["id"], "state": ia.get("state") or ia.get("appStoreState"), "rating": ia.get("appStoreAgeRating"),
                       "primaryCategory": rel_id(f"/v1/appInfos/{info['id']}/relationships/primaryCategory"),
                       "secondaryCategory": rel_id(f"/v1/appInfos/{info['id']}/relationships/secondaryCategory")}
        il = next((l for l in all_pages(f"/v1/appInfos/{info['id']}/appInfoLocalizations")
                   if l["attributes"].get("locale") == listing["locale"]), None)
        now["infoLoc"] = dict({"id": il["id"]}, **{k: il["attributes"].get(k) for k in INFO_TEXT}) if il else None
        age = one(f"/v1/appInfos/{info['id']}/ageRatingDeclaration")
        now["age"] = dict({"id": age["id"]}, **{k: age["attributes"].get(k) for k in AGE_KEYS}) if age else None

    r = one(f"/v1/appStoreVersions/{v['id']}/appStoreReviewDetail")
    if r:
        ra = r["attributes"]
        now["review"] = {"id": r["id"], "notes": ra.get("notes"), "demoAccountRequired": ra.get("demoAccountRequired"),
                         "contact": {k: bool(ra.get(k)) for k in ("contactFirstName", "contactLastName", "contactPhone", "contactEmail")}}
    else:
        now["review"] = None

    sched = one(f"/v1/apps/{aid}/appPriceSchedule")
    now["price"] = {"free": False, "words": "not set"}
    if sched:
        r = call("GET", f"/v1/appPriceSchedules/{sched['id']}/manualPrices" + q({"include": "appPricePoint", "limit": 50}), ok_missing=True) or {}
        points = {p["id"]: p["attributes"].get("customerPrice") for p in r.get("included") or [] if p.get("type") == "appPricePoints"}
        prices = [points.get(((p.get("relationships") or {}).get("appPricePoint") or {}).get("data", {}).get("id")) for p in r.get("data") or []]
        free = bool(prices) and all(p is not None and float(p) == 0 for p in prices)
        now["price"] = {"free": free, "words": "Free" if free else (", ".join(str(p) for p in prices) or "a schedule with no price")}

    now["territories"] = [t["id"] for t in all_pages("/v1/territories" + q({"limit": 200}))]
    av = one(f"/v1/apps/{aid}/appAvailabilityV2")
    if av:
        tas = all_pages(f"/v2/appAvailabilities/{av['id']}/territoryAvailabilities" + q({"include": "territory", "limit": 200}))
        now["availability"] = {"id": av["id"], "availableInNewTerritories": av["attributes"].get("availableInNewTerritories"),
                               "territories": {t["relationships"]["territory"]["data"]["id"]: {"id": t["id"], "available": t["attributes"].get("available")} for t in tas}}
    else:
        now["availability"] = None

    now["screenshots"] = {}
    if loc:
        for st in all_pages(f"/v1/appStoreVersionLocalizations/{loc['id']}/appScreenshotSets"):
            shots = all_pages(f"/v1/appScreenshotSets/{st['id']}/appScreenshots")
            now["screenshots"][st["attributes"]["screenshotDisplayType"]] = {"setId": st["id"], "shots": [
                {"id": s["id"], "fileName": s["attributes"].get("fileName"), "checksum": s["attributes"].get("sourceFileChecksum"),
                 "state": (s["attributes"].get("assetDeliveryState") or {}).get("state")} for s in shots]}
    return now


def free_point_for(app_id, territory="USA"):
    url = f"/v1/apps/{app_id}/appPricePoints" + q({"filter[territory]": territory, "limit": 200})
    for _ in range(5):
        r = call("GET", url)
        for p in r.get("data") or []:
            price = p["attributes"].get("customerPrice")
            if price is not None and float(price) == 0:
                return p["id"]
        url = (r.get("links") or {}).get("next")
        if not url:
            break
    return None


def upload_part(op, data):
    host = urllib.parse.urlparse(op["url"]).hostname or ""
    if not host.endswith(".apple.com"):
        raise ValueError(f"an upload address that isn't Apple's: {host}")
    part = data[op["offset"]: op["offset"] + op["length"]]
    headers = {h["name"]: h["value"] for h in op.get("requestHeaders") or []}
    req = urllib.request.Request(op["url"], data=part, method=op.get("method") or "PUT", headers=headers)
    with urllib.request.urlopen(req, timeout=120) as r:
        r.read()


def put_screenshots(step, now):
    """Replaces one slot's screenshots: the old ones out, the new ones up in order, each checked by Apple."""
    set_id = step["setId"]
    if not set_id:
        set_id = write("POST", "/v1/appScreenshotSets", {"data": {"type": "appScreenshotSets",
            "attributes": {"screenshotDisplayType": step["displayType"]},
            "relationships": {"appStoreVersionLocalization": {"data": {"type": "appStoreVersionLocalizations", "id": now["versionLoc"]["id"]}}}}})["data"]["id"]
    for old in step["delete"]:
        write("DELETE", f"/v1/appScreenshots/{old}")
    ids = []
    for f in step["files"]:
        made = write("POST", "/v1/appScreenshots", {"data": {"type": "appScreenshots",
            "attributes": {"fileName": f["name"], "fileSize": f["size"]},
            "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": set_id}}}}})["data"]
        raw = open(f["path"], "rb").read()
        for op in made["attributes"].get("uploadOperations") or []:
            upload_part(op, raw)
        write("PATCH", f"/v1/appScreenshots/{made['id']}", {"data": {"type": "appScreenshots", "id": made["id"],
            "attributes": {"uploaded": True, "sourceFileChecksum": f["md5"]}}})
        ids.append((made["id"], f["name"]))
    failed = []
    end = time.time() + 300
    for sid, name in ids:
        while True:
            st = call("GET", f"/v1/appScreenshots/{sid}")["data"]["attributes"].get("assetDeliveryState") or {}
            if st.get("state") in ("COMPLETE", "FAILED") or time.time() > end:
                break
            time.sleep(5)
        if st.get("state") != "COMPLETE":
            why = "; ".join(f"{e.get('code')}: {e.get('description')}" for e in st.get("errors") or []) or st.get("state") or "no answer"
            failed.append(f"{name}: {why}")
    # Order the set by what it holds now: a screenshot Apple turned down is gone from it, and asking for one that isn't
    # there is refused ("Can't Add/Remove Relationship when reorder Set", Nov 28).
    there = [x["id"] for x in call("GET", f"/v1/appScreenshotSets/{set_id}/relationships/appScreenshots").get("data") or []]
    order = [sid for sid, _ in ids if sid in there] + [sid for sid in there if sid not in {i for i, _ in ids}]
    if order != there:
        write("PATCH", f"/v1/appScreenshotSets/{set_id}/relationships/appScreenshots",
              {"data": [{"type": "appScreenshots", "id": sid} for sid in order]})
    gone = [name for sid, name in ids if sid not in there]
    if gone:
        failed.append("not in the set after uploading: " + ", ".join(gone))
    if failed:
        raise ValueError("Apple didn't take " + " | ".join(failed))


def show(v):
    if v is None or v == "":
        return "(empty)"
    if isinstance(v, str) and (len(v) > 70 or "\n" in v):
        first = v.split("\n")[0][:60]
        return f'{len(v)} characters, "{first}…"'
    return json.dumps(v, ensure_ascii=False)


def url_status(url):
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "virt-listing-check"}), timeout=20) as r:
            return r.status
    except urllib.error.HTTPError as e:
        return e.code
    except Exception as e:  # no answer at all
        return type(e).__name__


def listing_cmd(apply=False):
    listing = json.load(open(LISTING))
    files = screenshot_files(listing)
    out = []

    def say(line=""):
        print(line)
        out.append(line)
    problems = check_listing(listing, files)
    for p in problems:
        say(f"::error::Listing: {p}")
    if problems and apply:
        die("The listing has problems (above); nothing was sent")

    now = snapshot(listing)
    v = now["version"]
    say(f"{now['app']['name']} ({now['app']['id']}), version {listing['version']}: {v['state']}")
    say(f"Build attached to {listing['version']}: {now.get('build') or 'none yet'}")
    if v["state"] not in EDITABLE:
        say(f"::warning::Version {listing['version']} is {v['state']}: listing only changes a version in Prepare for Submission")
        if apply:
            die("Nothing was sent")
    free_point = None if (now.get("price") or {}).get("free") else free_point_for(now["app"]["id"])
    steps, notes = plan_listing(listing, now, files, free_point)
    for s in steps:
        if not s.get("kind"):
            guard(s["method"], s["path"], s["body"])  # a step that isn't allowed stops the run, dry or not

    say("")
    say("What it would change:" if not apply else "Changing:")
    if not steps:
        say("  nothing: App Store Connect already matches docs/app-store/listing.json")
    failed = []
    for s in steps:
        say(f"- {s['what']}")
        for k, before, after in s["fields"]:
            say(f"    {k}: {show(before)} -> {show(after)}")
        if apply:
            try:
                if s.get("kind") == "screenshots":
                    put_screenshots(s, now)
                else:
                    r = write(s["method"], s["path"], s["body"])
                    if s["path"] == "/v1/appStoreVersionLocalizations":
                        now["versionLoc"] = {"id": r["data"]["id"]}
                say("    done")
            except (SystemExit, ValueError, urllib.error.URLError) as e:
                failed.append(f"{s['what']}: {e}")
                say(f"    ::error::not done: {e}")
    for n in notes:
        say(f"- Can't do from here: {n}")

    say("")
    say("The listing's web addresses:")
    for k in ("supportUrl", "marketingUrl", "privacyPolicyUrl"):
        say(f"  {k}: {listing[k]} -> {url_status(listing[k])}")
    say("")
    say("Still Tyler's (this never does them):")
    contact = (now.get("review") or {}).get("contact") or {}
    say(f"  - App Review contact (name, phone, email): {'filled in' if contact and all(contact.values()) else 'not all filled in'}")
    say("  - App Privacy answers, the EU trader setting, the seller name")
    say(f"  - The build for {listing['version']}: {now.get('build') or 'none attached yet'}")
    for t in listing.get("todo") or []:
        say(f"  - {t}")
    say("  - Add for Review, then Submit for Review")
    if not apply and steps:
        say("")
        say(f"{len(steps)} change(s). Nothing was sent: this was a dry run. Run with --apply to set them.")
    with open(os.environ.get("GITHUB_STEP_SUMMARY", os.devnull), "a") as f:
        f.write("```\n" + "\n".join(out) + "\n```\n")
    if failed:
        die(f"{len(failed)} change(s) not done: " + " | ".join(failed))


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "ready":
        ready()
    elif cmd == "probe":
        probe()
    elif cmd == "signin":
        sign_in_with_apple()
    elif cmd == "signing":
        signing(sys.argv[2])
    elif cmd == "wait":
        wait(sys.argv[2])
    elif cmd == "status":
        status()
    elif cmd == "invite":
        invite()
    elif cmd == "external":
        external()
    elif cmd == "listing":
        listing_cmd(apply="--apply" in sys.argv[2:])
    else:
        die(__doc__)
