"""Offline tests for `asc.py listing` (no network, no key): the listing's words within Apple's limits, the screenshots'
sizes, the writes it plans against a made-up App Store Connect record, and the guard that refuses everything else
(App Review's contact, submitting, any endpoint not on its list).

  python3 -m unittest discover -s scripts -p 'test_*.py'
"""
import copy, json, os, sys, unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asc  # noqa: E402

LISTING = json.load(open(asc.LISTING))
FILES = asc.screenshot_files(LISTING)
TERRITORIES = ["USA", "CAN", "GBR", "DEU", "FRA", "JPN", "CHN"]


def empty_record():
    """A new App Store Connect record: the 1.0 version in Prepare for Submission, nothing filled in yet."""
    return {
        "app": {"id": "6835959990", "name": "Virt Training", "contentRightsDeclaration": None},
        "version": {"id": "v1", "state": "PREPARE_FOR_SUBMISSION", "copyright": None, "releaseType": "AFTER_APPROVAL"},
        "build": None,
        "versionLoc": {"id": "vl1", **{k: None for k in asc.VERSION_TEXT}},
        "info": {"id": "i1", "state": "PREPARE_FOR_SUBMISSION", "primaryCategory": None, "secondaryCategory": None},
        "infoLoc": {"id": "il1", "name": "Virt Training", "subtitle": None, "privacyPolicyUrl": None},
        "age": {"id": "a1", **{k: None for k in asc.AGE_KEYS}},
        "review": None,
        "price": {"free": False, "words": "not set"},
        "territories": TERRITORIES,
        "availability": None,
        "screenshots": {},
    }


def matching_record():
    """A record that already says everything listing.json says."""
    r = empty_record()
    r["app"]["contentRightsDeclaration"] = LISTING["contentRightsDeclaration"]
    r["version"].update(copyright=LISTING["copyright"], releaseType=LISTING["releaseType"])
    r["versionLoc"].update({k: LISTING[k] for k in asc.VERSION_TEXT})
    r["info"].update(primaryCategory=LISTING["primaryCategory"], secondaryCategory=LISTING["secondaryCategory"])
    r["infoLoc"].update(name=LISTING["name"] or r["infoLoc"]["name"], subtitle=LISTING["subtitle"], privacyPolicyUrl=LISTING["privacyPolicyUrl"])
    r["age"].update(LISTING["ageRating"])
    r["review"] = {"id": "r1", "notes": LISTING["review"]["notes"], "demoAccountRequired": False, "contact": {}}
    r["price"] = {"free": True, "words": "Free"}
    r["availability"] = {"id": "av1", "availableInNewTerritories": True,
                         "territories": {t: {"id": f"ta-{t}", "available": t != "CHN"} for t in TERRITORIES}}
    r["screenshots"] = {dt: {"setId": f"set-{dt}", "shots": [{"id": f"s{i}", "checksum": f["md5"], "state": "COMPLETE"} for i, f in enumerate(fs)]}
                        for dt, fs in FILES.items()}
    return r


def by_what(steps):
    return {s["what"]: s for s in steps}


class ListingWords(unittest.TestCase):
    def test_within_apples_limits(self):
        self.assertEqual(asc.check_listing(LISTING, FILES), [])

    def test_the_numbers(self):
        self.assertLessEqual(len(LISTING["subtitle"]), 30)
        self.assertLessEqual(len(LISTING["promotionalText"]), 170)
        self.assertLessEqual(len(LISTING["description"]), 4000)
        self.assertLessEqual(len(LISTING["keywords"].encode()), 100)
        self.assertLessEqual(len(LISTING["review"]["notes"].encode()), 4000)

    def test_the_addresses(self):
        self.assertEqual(LISTING["supportUrl"], "https://virtstrength.com/support")
        self.assertEqual(LISTING["marketingUrl"], "https://virtstrength.com")
        self.assertEqual(LISTING["privacyPolicyUrl"], "https://virtstrength.com/privacy")

    def test_thirteen_plus_and_health_topics(self):
        self.assertEqual(LISTING["ageRating"]["ageRatingOverrideV2"], "THIRTEEN_PLUS")
        self.assertIs(LISTING["ageRating"]["healthOrWellnessTopics"], True)

    def test_the_name_is_virt_strength(self):
        # Tyler, Nov 30: "Virt Strength", to match virtstrength.com ("Virt" alone is taken, Nov 28)
        self.assertEqual(LISTING["name"], "Virt Strength")

    def test_social_media_is_answered(self):
        # App Store Connect refuses an age rating without it (409, Nov 28)
        self.assertIn("socialMedia", asc.AGE_KEYS)
        self.assertIs(LISTING["ageRating"]["socialMedia"], False)

    def test_no_contact_details_in_the_listing(self):
        self.assertFalse(asc.NEVER & set(asc._keys(LISTING)))
        text = json.dumps(LISTING)
        # a phone number in any usual shape (the description's "+15" is the timer button, not a number)
        self.assertNotRegex(text, r"\+\d{1,3}[\s(.-]*\d{3}[\s).-]*\d{3}[\s.-]*\d{4}|\(\d{3}\)\s*\d{3}|\b\d{3}[-. ]\d{3}[-. ]\d{4}\b")

    def test_a_long_subtitle_is_caught(self):
        bad = dict(LISTING, subtitle="x" * 31)
        self.assertTrue(any(p.startswith("subtitle") for p in asc.check_listing(bad, FILES)))

    def test_a_short_keyword_is_caught(self):
        bad = dict(LISTING, keywords=LISTING["keywords"] + ",ab")
        self.assertTrue(any("two characters" in p for p in asc.check_listing(bad, FILES)))


class Screenshots(unittest.TestCase):
    def test_both_sizes_six_each_in_order(self):
        self.assertEqual(set(FILES), {"APP_IPHONE_67", "APP_IPHONE_61"})
        for dt, fs in FILES.items():
            self.assertEqual([os.path.basename(f["path"]) for f in fs], [f"{i}.png" for i in range(1, 7)], dt)

    def test_sizes_and_no_alpha(self):
        for f in FILES["APP_IPHONE_67"]:
            self.assertEqual(asc.png_info(f["path"]), (1320, 2868, False))
        for f in FILES["APP_IPHONE_61"]:
            self.assertEqual(asc.png_info(f["path"]), (1206, 2622, False))


class Plan(unittest.TestCase):
    def setUp(self):
        self.steps, self.notes = asc.plan_listing(LISTING, empty_record(), FILES, free_point="free-usa")
        self.by = by_what(self.steps)

    def test_every_write_passes_the_guard(self):
        for s in self.steps:
            if not s.get("kind"):
                asc.guard(s["method"], s["path"], s["body"])

    def test_no_contact_field_anywhere(self):
        for s in self.steps:
            self.assertFalse(asc.NEVER & set(asc._keys(s.get("body") or {})), s["what"])

    def test_nothing_submits(self):
        for s in self.steps:
            self.assertNotRegex(s.get("path") or "", r"(?i)submission")

    def test_the_version_text(self):
        attrs = self.by["Version 1.0 text"]["body"]["data"]["attributes"]
        self.assertEqual(set(attrs), set(asc.VERSION_TEXT))
        self.assertEqual(attrs["supportUrl"], "https://virtstrength.com/support")

    def test_name_subtitle_and_privacy(self):
        attrs = self.by["App information"]["body"]["data"]["attributes"]
        self.assertEqual(attrs, {"name": "Virt Strength", "subtitle": LISTING["subtitle"], "privacyPolicyUrl": LISTING["privacyPolicyUrl"]})

    def test_no_name_leaves_the_records_name(self):
        steps, _ = asc.plan_listing(dict(LISTING, name=None), empty_record(), FILES, "free-usa")
        self.assertNotIn("name", by_what(steps)["App information"]["body"]["data"]["attributes"])

    def test_a_chosen_name_is_set(self):
        steps, _ = asc.plan_listing(dict(LISTING, name="Virt: Strength Training"), empty_record(), FILES, "free-usa")
        self.assertEqual(by_what(steps)["App information"]["body"]["data"]["attributes"]["name"], "Virt: Strength Training")

    def test_category(self):
        rel = self.by["Category"]["body"]["data"]["relationships"]
        self.assertEqual(rel, {"primaryCategory": {"data": {"type": "appCategories", "id": "HEALTH_AND_FITNESS"}}})

    def test_age_rating(self):
        attrs = self.by["Age rating"]["body"]["data"]["attributes"]
        self.assertEqual(attrs["ageRatingOverrideV2"], "THIRTEEN_PLUS")
        self.assertEqual(set(attrs), set(asc.AGE_KEYS))

    def test_content_rights_and_release(self):
        self.assertEqual(self.by["Content rights"]["body"]["data"]["attributes"], {"contentRightsDeclaration": "USES_THIRD_PARTY_CONTENT"})
        self.assertEqual(self.by["Version 1.0"]["body"]["data"]["attributes"], {"copyright": LISTING["copyright"], "releaseType": "MANUAL"})

    def test_review_notes_only(self):
        s = self.by["App Review notes (new)"]
        self.assertEqual(s["method"], "POST")
        self.assertEqual(set(s["body"]["data"]["attributes"]), {"notes", "demoAccountRequired"})
        self.assertIs(s["body"]["data"]["attributes"]["demoAccountRequired"], False)

    def test_review_notes_keep_the_contact_tyler_typed(self):
        r = empty_record()
        r["review"] = {"id": "r1", "notes": "old", "demoAccountRequired": True, "contact": {"contactPhone": True}}
        s = by_what(asc.plan_listing(LISTING, r, FILES, "free-usa")[0])["App Review notes"]
        self.assertEqual(s["method"], "PATCH")
        self.assertEqual(set(s["body"]["data"]["attributes"]), {"notes", "demoAccountRequired"})

    def test_free(self):
        body = self.by["Price"]["body"]
        self.assertEqual(body["data"]["relationships"]["baseTerritory"]["data"]["id"], "USA")
        self.assertEqual(body["included"][0]["relationships"]["appPricePoint"]["data"]["id"], "free-usa")

    def test_no_free_price_point_is_said(self):
        steps, notes = asc.plan_listing(LISTING, empty_record(), FILES, free_point=None)
        self.assertNotIn("Price", by_what(steps))
        self.assertTrue(any("free price point" in n for n in notes))

    def test_every_country(self):
        body = self.by["Availability"]["body"]
        self.assertIs(body["data"]["attributes"]["availableInNewTerritories"], True)
        self.assertEqual(sorted(i["relationships"]["territory"]["data"]["id"] for i in body["included"]), sorted(t for t in TERRITORIES if t != "CHN"))
        self.assertTrue(all(i["attributes"]["available"] for i in body["included"]))

    def test_existing_availability_turns_on_only_whats_off(self):
        r = matching_record()
        r["availability"]["territories"]["DEU"]["available"] = False
        steps, _ = asc.plan_listing(LISTING, r, FILES, "free-usa")
        self.assertEqual([s["what"] for s in steps], ["Availability: DEU"])
        self.assertEqual(steps[0]["path"], "/v1/territoryAvailabilities/ta-DEU")

    def test_china_mainland_is_turned_off_and_never_on(self):
        self.assertEqual(LISTING["availabilityExcept"], ["CHN"])
        r = matching_record()
        r["availability"]["territories"]["CHN"]["available"] = True
        steps, _ = asc.plan_listing(LISTING, r, FILES, "free-usa")
        self.assertEqual([s["what"] for s in steps], ["Availability: CHN"])
        self.assertIs(steps[0]["body"]["data"]["attributes"]["available"], False)
        asc.guard(steps[0]["method"], steps[0]["path"], steps[0]["body"])

    def test_a_new_list_leaves_china_out(self):
        s = by_what(asc.plan_listing(LISTING, empty_record(), FILES, "free-usa")[0])["Availability"]
        ids = [x["relationships"]["territory"]["data"]["id"] for x in s["body"]["included"]]
        self.assertNotIn("CHN", ids)
        self.assertIn("USA", ids)

    def test_screenshots_replace_whats_there(self):
        r = empty_record()
        r["screenshots"] = {"APP_IPHONE_67": {"setId": "set67", "shots": [{"id": "old1", "checksum": "x", "state": "COMPLETE"}]}}
        s = by_what(asc.plan_listing(LISTING, r, FILES, "free-usa")[0])
        self.assertEqual(s["Screenshots APP_IPHONE_67"]["delete"], ["old1"])
        self.assertEqual(s["Screenshots APP_IPHONE_67"]["setId"], "set67")
        self.assertIsNone(s["Screenshots APP_IPHONE_61"]["setId"])
        self.assertEqual(len(s["Screenshots APP_IPHONE_61"]["files"]), 6)

    def test_nothing_to_do_when_it_matches(self):
        steps, notes = asc.plan_listing(LISTING, matching_record(), FILES, "free-usa")
        self.assertEqual(steps, [])
        self.assertEqual(notes, [])

    def test_a_missing_localization_is_made(self):
        r = empty_record()
        r["versionLoc"] = None
        s = by_what(asc.plan_listing(LISTING, r, FILES, "free-usa")[0])["Version 1.0 text (en-US, new)"]
        asc.guard(s["method"], s["path"], s["body"])
        self.assertEqual(s["body"]["data"]["attributes"]["locale"], "en-US")


class ScreenshotUpload(unittest.TestCase):
    """put_screenshots with App Store Connect faked: every call through the guard, the old ones out first, the new
    ones up in order to Apple's own upload address, then the set put in that order."""

    def test_replace_in_order(self):
        calls, parts = [], []

        def fake_call(method, path, body=None, ok_missing=False, tries=4):
            calls.append((method, path, body))
            if method == "POST" and path == "/v1/appScreenshots":
                n = sum(1 for c in calls if c[1] == "/v1/appScreenshots")
                return {"data": {"id": f"new{n}", "attributes": {"uploadOperations": [
                    {"method": "PUT", "url": "https://store-001.blobstore.apple.com/upload", "offset": 0,
                     "length": body["data"]["attributes"]["fileSize"], "requestHeaders": [{"name": "Content-Type", "value": "image/png"}]}]}}}
            if method == "GET" and path.endswith("/relationships/appScreenshots"):
                return {"data": [{"type": "appScreenshots", "id": f"new{i}"} for i in members]}
            if method == "GET":
                return {"data": {"attributes": {"assetDeliveryState": {"state": "COMPLETE"}}}}
            return {}

        members = [6, 5, 4, 3, 2, 1]
        r = empty_record()
        r["screenshots"] = {"APP_IPHONE_67": {"setId": "set67", "shots": [{"id": "old1", "checksum": "x", "state": "COMPLETE"}]}}
        step = by_what(asc.plan_listing(LISTING, r, FILES, "free-usa")[0])["Screenshots APP_IPHONE_67"]
        was = asc.call, asc.upload_part
        asc.call, asc.upload_part = fake_call, lambda op, data: parts.append((op["url"], op["length"], len(data)))
        try:
            asc.put_screenshots(step, r)
        finally:
            asc.call, asc.upload_part = was
        writes = [(m, p) for m, p, _ in calls if m != "GET"]
        self.assertEqual(writes[0], ("DELETE", "/v1/appScreenshots/old1"))
        posts = [b["data"]["attributes"]["fileName"] for m, p, b in calls if m == "POST"]
        self.assertEqual(posts, [f"virt-6.9-{i}.png" for i in range(1, 7)])
        self.assertEqual(writes[-1], ("PATCH", "/v1/appScreenshotSets/set67/relationships/appScreenshots"))
        self.assertEqual([d["id"] for d in calls[-1][2]["data"]], [f"new{i}" for i in range(1, 7)])
        self.assertEqual(len(parts), 6)
        self.assertTrue(all(u.startswith("https://store-001.blobstore.apple.com/") and n == size for u, n, size in parts))
        for m, p, b in calls:
            asc.guard(m, p, b)

    def run_upload(self, members_after):
        calls = []

        def fake_call(method, path, body=None, ok_missing=False, tries=4):
            calls.append((method, path, body))
            if method == "POST" and path == "/v1/appScreenshots":
                n = sum(1 for c in calls if c[1] == "/v1/appScreenshots")
                return {"data": {"id": f"new{n}", "attributes": {"uploadOperations": []}}}
            if method == "GET" and path.endswith("/relationships/appScreenshots"):
                return {"data": [{"type": "appScreenshots", "id": f"new{i}"} for i in members_after]}
            if method == "GET":
                return {"data": {"attributes": {"assetDeliveryState": {"state": "COMPLETE"}}}}
            return {}

        r = empty_record()
        r["screenshots"] = {"APP_IPHONE_61": {"setId": "set61", "shots": []}}
        step = by_what(asc.plan_listing(LISTING, r, FILES, "free-usa")[0])["Screenshots APP_IPHONE_61"]
        was = asc.call
        asc.call = fake_call
        try:
            asc.put_screenshots(step, r)
            return calls, None
        except ValueError as e:
            return calls, e
        finally:
            asc.call = was

    def test_already_in_order_sends_no_reorder(self):
        calls, err = self.run_upload([1, 2, 3, 4, 5, 6])
        self.assertIsNone(err)
        self.assertFalse([c for c in calls if c[0] == "PATCH" and c[1].endswith("/relationships/appScreenshots")])

    def test_a_dropped_screenshot_is_left_out_of_the_order_and_said(self):
        calls, err = self.run_upload([2, 1, 4, 5, 6])
        reorder = [c for c in calls if c[0] == "PATCH" and c[1].endswith("/relationships/appScreenshots")]
        self.assertEqual([d["id"] for d in reorder[0][2]["data"]], ["new1", "new2", "new4", "new5", "new6"])
        self.assertIn("virt-6.3-3", str(err))

    def test_only_apples_upload_address(self):
        with self.assertRaises(ValueError):
            asc.upload_part({"url": "https://example.com/x", "offset": 0, "length": 1}, b"x")


class Guard(unittest.TestCase):
    def refuses(self, method, path, body=None):
        with self.assertRaises(ValueError):
            asc.guard(method, path, body)

    def test_reads_are_fine(self):
        asc.guard("GET", "/v1/apps/1/appStoreVersions")

    def test_never_the_review_contact(self):
        for k in ("contactPhone", "contactFirstName", "contactLastName", "contactEmail", "demoAccountName", "demoAccountPassword"):
            self.refuses("PATCH", "/v1/appStoreReviewDetails/r1", {"data": {"type": "appStoreReviewDetails", "id": "r1", "attributes": {k: "x"}}})

    def test_never_submits(self):
        self.refuses("POST", "/v1/reviewSubmissions", {"data": {"type": "reviewSubmissions"}})
        self.refuses("POST", "/v1/reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems"}})
        self.refuses("PATCH", "/v1/reviewSubmissions/x", {"data": {"attributes": {"submitted": True}}})
        self.refuses("POST", "/v1/appStoreVersionSubmissions", {"data": {"type": "appStoreVersionSubmissions"}})

    def test_never_privacy_trader_or_seller(self):
        self.refuses("PATCH", "/v1/apps/1", {"data": {"type": "apps", "id": "1", "attributes": {"primaryLocale": "en-GB"}}})
        self.refuses("PATCH", "/v1/apps/1", {"data": {"type": "apps", "id": "1", "attributes": {"name": "x"}}})
        self.refuses("POST", "/v1/appDataUsages", {})
        self.refuses("PATCH", "/v1/appStoreVersions/v1", {"data": {"attributes": {"versionString": "2.0"}}})
        self.refuses("DELETE", "/v1/appStoreVersions/v1")

    def test_only_its_own_attributes(self):
        self.refuses("PATCH", "/v1/appStoreVersionLocalizations/x", {"data": {"attributes": {"whatsNew": "x"}}})
        self.refuses("PATCH", "/v1/ageRatingDeclarations/a", {"data": {"attributes": {"kidsAgeBand": "FIVE_AND_UNDER"}}})


if __name__ == "__main__":
    unittest.main()
