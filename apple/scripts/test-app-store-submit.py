"""Exercise app-store-submit.py, run as CI runs it, against a fake App Store
Connect and a throwaway git repository holding the changelogs and tags."""
import base64
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import unittest
from urllib.parse import parse_qs, urlsplit

SCRIPT = Path(__file__).resolve().parent / "app-store-submit.py"
APP = "app-1"
VERSION = "1.0.20"
PLATFORMS = ["IOS", "MAC_OS", "TV_OS"]
LOCALES = ["en-US", "fr-FR"]

FIRST = {"date": "2026-01-01", "changes": ["First"]}
SECOND = {"date": "2026-02-01", "changes": ["Second"]}
THIRD = {"date": "2026-03-01", "changes": ["Third a", "Third b"]}
MAC_ONLY = {"date": "2026-03-02", "changes": ["Mac only"]}


class Fake:
    """App Store Connect as the script sees it: lists honor their filters,
    the versions list comes two to a page, and every write is recorded."""

    def __init__(self):
        self.apps = [
            {"type": "apps", "id": APP, "attributes": {"bundleId": "enterprises.legitimate.rabbit-ears"}},
            {"type": "apps", "id": "app-kit", "attributes": {"bundleId": "enterprises.legitimate.rabbit-ears.kit"}},
        ]
        self.versions = []
        self.builds = []
        self.submissions = []
        self.failure = None
        self.writes = []
        self.reads = []
        self.tokens = []

    def version(self, id, platform, string, state, created="2026-01-01T00:00:00Z"):
        self.versions.append({"type": "appStoreVersions", "id": id, "attributes": {
            "platform": platform, "versionString": string, "appVersionState": state, "createdDate": created}})

    def build(self, platform, version, number, *states):
        self.builds.append({"id": f"b-{platform}-{number}", "platform": platform, "version": version,
                            "number": number, "states": list(states)})


def handler(fake, base):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def reply(self, status, body):
            data = json.dumps(body).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            fake.tokens.append(self.headers["Authorization"])
            url = urlsplit(self.path)
            path = url.path.removeprefix("/v1")
            query = {k: v[0] for k, v in parse_qs(url.query).items()}
            fake.reads.append((path, query))
            parts = path.strip("/").split("/")
            if path == "/apps":
                data = [a for a in fake.apps if a["attributes"]["bundleId"] == query.get("filter[bundleId]")]
                return self.reply(200, {"data": data})
            if parts[0] == "apps" and parts[2:] == ["appStoreVersions"] and parts[1] == APP:
                start = int(query.get("cursor", 0))
                page = {"data": fake.versions[start:start + 2], "links": {"self": base + path}}
                if start + 2 < len(fake.versions):
                    page["links"]["next"] = f"{base}{path}?cursor={start + 2}"
                return self.reply(200, page)
            if path == "/builds":
                data = []
                for b in fake.builds:
                    if (query.get("filter[app]"), query.get("filter[preReleaseVersion.platform]"),
                            query.get("filter[preReleaseVersion.version]"), query.get("filter[version]")) == (
                            APP, b["platform"], b["version"], b["number"]):
                        state = b["states"].pop(0) if len(b["states"]) > 1 else b["states"][0]
                        data.append({"type": "builds", "id": b["id"],
                                     "attributes": {"version": b["number"], "processingState": state}})
                return self.reply(200, {"data": data})
            if path == "/reviewSubmissions":
                states = query.get("filter[state]", "").split(",")
                data = [{"type": "reviewSubmissions", "id": s["id"], "attributes": {"platform": s["platform"], "state": s["state"]}}
                        for s in fake.submissions
                        if query.get("filter[app]") == APP and s["platform"] == query.get("filter[platform]") and s["state"] in states]
                return self.reply(200, {"data": data})
            if parts[0] == "reviewSubmissions" and parts[2:] == ["items"]:
                submission = next(s for s in fake.submissions if s["id"] == parts[1])
                data = [{"type": "reviewSubmissionItems", "id": f"i-{v}", "relationships": {
                    "appStoreVersion": {"data": {"type": "appStoreVersions", "id": v}}}} for v in submission["items"]]
                return self.reply(200, {"data": data})
            if parts[0] == "appStoreVersions" and parts[2:] == ["appStoreVersionLocalizations"]:
                data = [{"type": "appStoreVersionLocalizations", "id": f"{parts[1]}-{l}", "attributes": {"locale": l}} for l in LOCALES]
                return self.reply(200, {"data": data})
            self.reply(404, {"errors": [{"status": "404", "code": "NOT_FOUND", "title": "Not found", "detail": path}]})

        def write(self):
            fake.tokens.append(self.headers["Authorization"])
            path = urlsplit(self.path).path.removeprefix("/v1")
            body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            fake.writes.append((self.command, path, body))
            if fake.failure and fake.failure[:2] == (self.command, path):
                status, detail, *meta = fake.failure[2:]
                return self.reply(status, {"errors": [{"status": str(status), "code": "STATE_ERROR",
                                                       "title": "The request cannot be fulfilled.", "detail": detail,
                                                       **({"meta": meta[0]} if meta else {})}]})
            data = body["data"]
            kind = data["type"]
            id = data.get("id") or {
                "appStoreVersions": lambda: "v-" + data["attributes"]["platform"],
                "reviewSubmissions": lambda: "s-" + data["attributes"]["platform"],
            }.get(kind, lambda: f"w-{len(fake.writes)}")()
            self.reply(201 if self.command == "POST" else 200, {"data": {"type": kind, "id": id}})

        do_POST = write
        do_PATCH = write

    return Handler


def ref(kind, id):
    return {"data": {"type": kind, "id": id}}


def create_version(platform, build):
    return ("POST", "/appStoreVersions", {"data": {
        "type": "appStoreVersions",
        "attributes": {"platform": platform, "versionString": VERSION, "releaseType": "AFTER_APPROVAL"},
        "relationships": {"app": ref("apps", APP), "build": ref("builds", build)}}})


def update_version(id, build):
    return ("PATCH", f"/appStoreVersions/{id}", {"data": {
        "type": "appStoreVersions", "id": id,
        "attributes": {"versionString": VERSION, "releaseType": "AFTER_APPROVAL"},
        "relationships": {"build": ref("builds", build)}}})


def whats_new(version, text):
    return [("PATCH", f"/appStoreVersionLocalizations/{version}-{l}", {"data": {
        "type": "appStoreVersionLocalizations", "id": f"{version}-{l}", "attributes": {"whatsNew": text}}})
        for l in LOCALES]


def create_submission(platform):
    return ("POST", "/reviewSubmissions", {"data": {
        "type": "reviewSubmissions", "attributes": {"platform": platform}, "relationships": {"app": ref("apps", APP)}}})


def add_item(submission, version):
    return ("POST", "/reviewSubmissionItems", {"data": {
        "type": "reviewSubmissionItems",
        "relationships": {"reviewSubmission": ref("reviewSubmissions", submission),
                          "appStoreVersion": ref("appStoreVersions", version)}}})


def submit(submission):
    return ("PATCH", f"/reviewSubmissions/{submission}", {"data": {
        "type": "reviewSubmissions", "id": submission, "attributes": {"submitted": True}}})


def release(version):
    return ("POST", "/appStoreVersionReleaseRequests", {"data": {
        "type": "appStoreVersionReleaseRequests", "relationships": {"appStoreVersion": ref("appStoreVersions", version)}}})


NOTES = {
    "IOS": "· Third a\n· Third b",
    "MAC_OS": "· Mac only\n· Third a\n· Third b",
    "TV_OS": "· Third a\n· Third b\n· Second",
}


class AppStoreSubmitTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        key = self.folder / "key.p8"
        subprocess.run(["openssl", "genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256",
                        "-out", str(key)], check=True, capture_output=True, timeout=30)
        subprocess.run(["openssl", "pkey", "-in", str(key), "-pubout", "-out", str(self.folder / "public.pem")],
                       check=True, capture_output=True, timeout=30)
        self.key = key.read_text()

        self.fake = Fake()
        server = ThreadingHTTPServer(("127.0.0.1", 0), None)
        self.base = f"http://127.0.0.1:{server.server_address[1]}/v1"
        server.RequestHandlerClass = handler(self.fake, self.base)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)

        # Live: iOS and macOS 1.0.10, tvOS 1.0.5; each has an older one it replaced.
        for p in PLATFORMS:
            self.fake.version(f"old-{p}", p, "1.0.1", "REPLACED_WITH_NEW_VERSION", "2025-12-01T00:00:00Z")
            self.fake.version(f"live-{p}", p, "1.0.5" if p == "TV_OS" else "1.0.10", "READY_FOR_DISTRIBUTION", "2026-02-01T00:00:00Z")
            self.fake.build(p, "1.0.19", "19", "VALID")
            self.fake.build(p, VERSION, "20", "VALID")
        self.fake.version("vision", "VISION_OS", "1.0.15", "WAITING_FOR_REVIEW")
        self.repo = self.folder / "repo"
        self.history([
            ("v1.0.5", {"ios": [FIRST], "macos": [FIRST], "tvos": [FIRST]}),
            ("v1.0.10", {"ios": [SECOND, FIRST], "macos": [SECOND, FIRST], "tvos": [SECOND, FIRST]}),
            ("v1.0.20", {"ios": [THIRD, SECOND, FIRST], "macos": [MAC_ONLY, THIRD, SECOND, FIRST], "tvos": [THIRD, SECOND, FIRST]}),
        ])

    def history(self, commits):
        """One commit and tag per (tag, {platform: changelog}), oldest first."""
        git = ["git", "-C", str(self.repo), "-c", "user.name=test", "-c", "user.email=test@example.invalid"]
        subprocess.run(["git", "init", "--quiet", str(self.repo)], check=True, timeout=30)
        for tag, changelogs in commits:
            for name, entries in changelogs.items():
                (self.repo / f"changelog-{name}.json").write_text(json.dumps(entries))
            subprocess.run(git + ["add", "."], check=True, timeout=30)
            subprocess.run(git + ["commit", "--quiet", "--allow-empty", "-m", tag], check=True, timeout=30)
            subprocess.run(git + ["tag", tag], check=True, timeout=30)

    def run_script(self, *args):
        env = dict(os.environ, APPLE_API_KEY=self.key, APPLE_API_KEY_ID="KEY123", APPLE_API_ISSUER_ID="issuer-1",
                   APP_STORE_CONNECT_URL=self.base, APP_STORE_POLL_SECONDS="0")
        result = subprocess.run([sys.executable, str(SCRIPT), *args], cwd=self.repo, env=env,
                                capture_output=True, text=True, timeout=60)
        self.output = result.stdout + result.stderr
        return result

    def assertFails(self, *texts):
        result = self.run_script("submit", VERSION)
        self.assertNotEqual(result.returncode, 0, self.output)
        for text in texts:
            self.assertIn(text, result.stderr)
        self.assertEqual(self.fake.writes, [])

    def test_submit_creates_three_versions_and_submits_each(self):
        self.fake.builds[3]["states"] = ["PROCESSING", "PROCESSING", "VALID"]  # macOS 1.0.20
        result = self.run_script("submit", VERSION)
        self.assertEqual(result.returncode, 0, self.output)
        expected = []
        for p in PLATFORMS:
            expected += [create_version(p, f"b-{p}-20")] + whats_new(f"v-{p}", NOTES[p])
        expected += [w for p in PLATFORMS for w in (create_submission(p), add_item(f"s-{p}", f"v-{p}"))]
        expected += [submit(f"s-{p}") for p in PLATFORMS]
        self.assertEqual(self.fake.writes, expected)
        mac_polls = [q for path, q in self.fake.reads if path == "/builds" and q["filter[preReleaseVersion.platform]"] == "MAC_OS"]
        self.assertEqual(len(mac_polls), 3)
        for p in PLATFORMS:
            self.assertIn(f"{p}: submitted {VERSION}", result.stdout)

    def test_missing_build_fails_before_any_write(self):
        self.fake.builds = [b for b in self.fake.builds if b["id"] != "b-TV_OS-20"]
        self.assertFails("TV_OS", "missing")

    def test_failed_build_fails_before_any_write(self):
        self.fake.builds[1]["states"] = ["PROCESSING", "INVALID"]  # iOS 1.0.20
        self.assertFails("IOS", "INVALID")

    def test_platform_with_another_version_in_flight_is_skipped_and_the_others_submitted(self):
        self.fake.version("busy", "MAC_OS", "1.0.15", "WAITING_FOR_REVIEW")
        result = self.run_script("submit", VERSION)
        self.assertEqual(result.returncode, 0, self.output)
        expected = []
        for p in ("IOS", "TV_OS"):
            expected += [create_version(p, f"b-{p}-20")] + whats_new(f"v-{p}", NOTES[p])
        expected += [w for p in ("IOS", "TV_OS") for w in (create_submission(p), add_item(f"s-{p}", f"v-{p}"))]
        expected += [submit("s-IOS"), submit("s-TV_OS")]
        self.assertEqual(self.fake.writes, expected)
        self.assertFalse([q for path, q in self.fake.reads if path == "/builds" and q["filter[preReleaseVersion.platform]"] == "MAC_OS"])
        self.assertIn(f"MAC_OS: skipped; 1.0.15 is WAITING_FOR_REVIEW", result.stdout)

    def test_rerun_writes_only_what_is_left(self):
        self.fake.version("done-ios", "IOS", VERSION, "WAITING_FOR_REVIEW")
        self.fake.version("prep-mac", "MAC_OS", VERSION, "PREPARE_FOR_SUBMISSION")
        self.fake.submissions.append({"id": "open-mac", "platform": "MAC_OS", "state": "READY_FOR_REVIEW", "items": ["prep-mac"]})
        result = self.run_script("submit", VERSION)
        self.assertEqual(result.returncode, 0, self.output)
        self.assertEqual(self.fake.writes, [
            update_version("prep-mac", "b-MAC_OS-20"), *whats_new("prep-mac", NOTES["MAC_OS"]),
            create_version("TV_OS", "b-TV_OS-20"), *whats_new("v-TV_OS", NOTES["TV_OS"]),
            create_submission("TV_OS"), add_item("s-TV_OS", "v-TV_OS"),
            submit("open-mac"), submit("s-TV_OS"),
        ])
        self.assertIn(f"IOS: {VERSION} is already WAITING_FOR_REVIEW", result.stdout)

    def test_rejected_version_is_reused_and_its_open_submission_resubmitted(self):
        self.fake.version("rejected-ios", "IOS", "1.0.19", "REJECTED")
        self.fake.submissions.append({"id": "issues-ios", "platform": "IOS", "state": "UNRESOLVED_ISSUES", "items": ["rejected-ios"]})
        result = self.run_script("submit", VERSION)
        self.assertEqual(result.returncode, 0, self.output)
        self.assertEqual(self.fake.writes[0], update_version("rejected-ios", "b-IOS-20"))
        self.assertIn(submit("issues-ios"), self.fake.writes)
        self.assertNotIn(create_submission("IOS"), self.fake.writes)
        self.assertNotIn(add_item("issues-ios", "rejected-ios"), self.fake.writes)

    def test_first_release_of_a_platform_sends_no_whats_new(self):
        self.fake.versions = [v for v in self.fake.versions if v["attributes"]["platform"] != "TV_OS"]
        self.fake.version("first-tv", "TV_OS", "1.0", "PREPARE_FOR_SUBMISSION")
        result = self.run_script("submit", VERSION)
        self.assertEqual(result.returncode, 0, self.output)
        self.assertIn(update_version("first-tv", "b-TV_OS-20"), self.fake.writes)
        self.assertFalse([w for w in self.fake.writes if "whatsNew" in json.dumps(w) and "first-tv" in w[1]])
        self.assertEqual(len([w for w in self.fake.writes if w[1].startswith("/appStoreVersionLocalizations/")]), 4)

    def test_live_version_without_a_tag_is_read_at_the_commit_its_build_number_counts(self):
        self.fake.versions[3]["attributes"]["versionString"] = "1.0.1"  # macOS live: commit 1, tagged v1.0.5
        result = self.run_script("submit", VERSION)
        self.assertEqual(result.returncode, 0, self.output)
        self.assertEqual(whats_new("v-MAC_OS", NOTES["MAC_OS"] + "\n· Second"),
                         [w for w in self.fake.writes if w[1].startswith("/appStoreVersionLocalizations/v-MAC_OS-")])
        self.assertIn(f"MAC_OS: submitted {VERSION}", result.stdout)

    def test_live_version_without_a_tag_or_a_commit_its_build_number_counts_fails_before_any_write(self):
        self.fake.versions[3]["attributes"]["versionString"] = "1.0.7"  # macOS live; v1.0.20 has 3 commits
        self.assertFails("MAC_OS", "1.0.7", "v1.0.20")

    def test_no_new_changelog_entry_fails_before_any_write(self):
        subprocess.run(["rm", "-rf", str(self.repo)], check=True, timeout=30)
        self.history([
            ("v1.0.5", {"ios": [FIRST], "macos": [FIRST], "tvos": [FIRST]}),
            ("v1.0.10", {"ios": [SECOND, FIRST], "macos": [SECOND, FIRST], "tvos": [SECOND, FIRST]}),
            ("v1.0.20", {"ios": [THIRD, SECOND, FIRST], "tvos": [THIRD, SECOND, FIRST]}),
        ])
        self.assertFails("MAC_OS", "add an entry to changelog-macos.json")

    def rehistory(self, ios_tags):
        """Replaces the repo with one whose iOS changelog is ios_tags, {tag: entries}; macOS and tvOS keep the defaults."""
        subprocess.run(["rm", "-rf", str(self.repo)], check=True, timeout=30)
        default = {"v1.0.5": [FIRST], "v1.0.10": [SECOND, FIRST], "v1.0.20": [THIRD, SECOND, FIRST]}
        self.history([(tag, {"ios": ios_tags.get(tag, []), "macos": default[tag], "tvos": default[tag]}) for tag in default])

    def ios_notes(self):
        result = self.run_script("submit", VERSION)
        self.assertEqual(result.returncode, 0, self.output)
        return next(w[2]["data"]["attributes"]["whatsNew"] for w in self.fake.writes if w[1] == "/appStoreVersionLocalizations/v-IOS-en-US")

    def test_whats_new_without_a_cutoff_takes_every_day(self):
        self.rehistory({"v1.0.20": [THIRD, SECOND, FIRST]})
        self.assertEqual(self.ios_notes(), "· Third a\n· Third b\n· Second\n· First")

    def test_whats_new_excludes_the_cutoff_day_even_when_its_changes_differ(self):
        self.rehistory({"v1.0.10": [SECOND, FIRST],
                        "v1.0.20": [THIRD, {"date": SECOND["date"], "changes": ["Second, reworded"]}, FIRST]})
        self.assertEqual(self.ios_notes(), "· Third a\n· Third b")

    def test_whats_new_stops_at_the_limit_without_pulling_in_older_days(self):
        big = lambda date: {"date": date, "changes": [date[-2:] * 750]}
        small = {"date": "2026-02-27", "changes": ["small"]}
        self.rehistory({"v1.0.20": [big("2026-03-30"), big("2026-03-29"), big("2026-03-28"), small]})
        self.assertEqual(self.ios_notes(), "· " + "30" * 750 + "\n· " + "29" * 750)

    def test_whats_new_fails_when_the_newest_day_alone_exceeds_the_limit(self):
        self.rehistory({"v1.0.20": [{"date": "2026-03-30", "changes": ["x" * 3999]}, SECOND]})
        self.assertFails("IOS", "newest day in changelog-ios.json, 2026-03-30", "4001 characters", "4000")

    def test_whats_new_fails_when_nothing_is_newer_than_the_cutoff(self):
        self.rehistory({"v1.0.10": [SECOND, FIRST], "v1.0.20": [SECOND, FIRST]})
        self.assertFails("IOS", "no entry newer than 2026-02-01", "add an entry to changelog-ios.json")

    def test_dry_run_reads_everything_and_writes_nothing(self):
        result = self.run_script("submit", VERSION, "--dry-run")
        self.assertEqual(result.returncode, 0, self.output)
        self.assertEqual(self.fake.writes, [])
        self.assertEqual(result.stdout.count("would POST /appStoreVersions "), 3)
        self.assertEqual(result.stdout.count("would PATCH /reviewSubmissions/"), 3)
        self.assertIn("Mac only", result.stdout)

    def test_http_error_names_status_endpoint_and_apple_detail(self):
        self.fake.failure = ("POST", "/reviewSubmissionItems", 409, "Screenshots are required for TV_OS.")
        result = self.run_script("submit", VERSION)
        self.assertNotEqual(result.returncode, 0, self.output)
        for text in ("409", "POST", "/reviewSubmissionItems", "Screenshots are required for TV_OS."):
            self.assertIn(text, result.stderr)
        self.assertFalse([w for w in self.fake.writes if w[0] == "PATCH" and w[1].startswith("/reviewSubmissions/")])

    def test_http_error_names_the_associated_errors_apple_gives_as_its_reason(self):
        self.fake.failure = ("POST", "/reviewSubmissionItems", 409, "This resource cannot be reviewed.", {
            "associatedErrors": {"/v1/appStoreVersions/v-TV_OS": [
                {"code": "ENTITY_ERROR.ATTRIBUTE.REQUIRED", "detail": "You must provide a value for whatsNew."},
                {"code": "ENTITY_ERROR.RELATIONSHIP.REQUIRED", "detail": "Screenshots are required."}]}})
        result = self.run_script("submit", VERSION)
        self.assertNotEqual(result.returncode, 0, self.output)
        for text in ("This resource cannot be reviewed.", "/v1/appStoreVersions/v-TV_OS",
                     "You must provide a value for whatsNew.", "Screenshots are required."):
            self.assertIn(text, result.stderr)

    def pending(self, strings):
        for p, string in zip(PLATFORMS, strings):
            self.fake.version(f"p-{p}", p, string, "PENDING_DEVELOPER_RELEASE", "2026-03-01T00:00:00Z")

    def test_release_releases_every_pending_platform(self):
        self.pending([VERSION] * 3)
        result = self.run_script("release")
        self.assertEqual(result.returncode, 0, self.output)
        self.assertEqual(self.fake.writes, [release(f"p-{p}") for p in PLATFORMS])

    def test_release_releases_pending_platforms_while_another_is_in_review(self):
        self.pending([VERSION] * 2)
        self.fake.version("tv", "TV_OS", VERSION, "IN_REVIEW", "2026-03-01T00:00:00Z")
        result = self.run_script("release")
        self.assertEqual(result.returncode, 0, self.output)
        self.assertEqual(self.fake.writes, [release("p-IOS"), release("p-MAC_OS")])
        self.assertIn(f"IOS: released {VERSION}", result.stdout)
        self.assertIn(f"TV_OS: {VERSION} IN_REVIEW", result.stdout)

    def test_release_releases_pending_platforms_at_different_versions(self):
        self.pending([VERSION, VERSION, "1.0.19"])
        result = self.run_script("release")
        self.assertEqual(result.returncode, 0, self.output)
        self.assertEqual(self.fake.writes, [release(f"p-{p}") for p in PLATFORMS])
        self.assertIn("TV_OS: released 1.0.19", result.stdout)

    def test_release_with_nothing_pending_writes_nothing(self):
        result = self.run_script("release")
        self.assertEqual(result.returncode, 0, self.output)
        self.assertEqual(self.fake.writes, [])
        self.assertIn("IOS: 1.0.10 READY_FOR_DISTRIBUTION", result.stdout)

    def test_token_is_es256_signed_by_the_key(self):
        self.run_script("release")
        token = self.fake.tokens[0].removeprefix("Bearer ")
        header, claims, signature = token.split(".")
        decode = lambda part: base64.urlsafe_b64decode(part + "=" * (-len(part) % 4))
        self.assertEqual(json.loads(decode(header)), {"alg": "ES256", "kid": "KEY123", "typ": "JWT"})
        claims_json = json.loads(decode(claims))
        self.assertEqual((claims_json["iss"], claims_json["aud"]), ("issuer-1", "appstoreconnect-v1"))
        self.assertTrue(0 < claims_json["exp"] - claims_json["iat"] <= 1200)
        raw = decode(signature)
        self.assertEqual(len(raw), 64)

        def integer(value):
            value = value.lstrip(b"\0")
            value = b"\0" + value if value[0] & 0x80 else value
            return b"\x02" + bytes([len(value)]) + value
        body = integer(raw[:32]) + integer(raw[32:])
        (self.folder / "signature.der").write_bytes(b"\x30" + bytes([len(body)]) + body)
        (self.folder / "signed").write_text(f"{header}.{claims}")
        verified = subprocess.run(["openssl", "dgst", "-sha256", "-verify", str(self.folder / "public.pem"),
                                   "-signature", str(self.folder / "signature.der"), str(self.folder / "signed")],
                                  capture_output=True, text=True, timeout=30)
        self.assertEqual(verified.returncode, 0, verified.stdout + verified.stderr)


if __name__ == "__main__":
    unittest.main()
