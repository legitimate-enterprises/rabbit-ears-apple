#!/usr/bin/env python3
"""Submits one version's TestFlight builds to App Store review on iOS, macOS
and tvOS; App Store Connect puts each platform's version on sale as soon as
App Review approves it.

  app-store-submit.py submit <M.m.N> [--dry-run]
  app-store-submit.py release [--dry-run]
  app-store-submit.py sync-screenshots [--dry-run]

Reads APPLE_API_KEY (the .p8 text), APPLE_API_KEY_ID and APPLE_API_ISSUER_ID.
`submit` reads and checks everything before its first write, so a refusal
changes nothing; a rerun completes what an earlier run left undone. A
platform with another version in review or awaiting release is skipped, and
the rest go on; rerun `submit` once it settles. `release` puts on sale any
approved version left waiting for a manual release.
Run `submit` from the repository: each platform's What's New is the
changelog days newer than the newest day at the tag of the version on sale,
newest first, whole days up to Apple's limit; a version on sale without a
tag is read at the commit its build number counts. --dry-run prints each write
instead.
`submit` first replaces each platform's en-US screenshots with the sets under
screenshots/ (see sync_screenshots), and a failure there stops it before any
submission; `sync-screenshots` does that alone for each platform's editable
version.
"""
import argparse
import base64
import hashlib
import json
import os
import re
import struct
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

BUNDLE_ID = "enterprises.legitimate.rabbit-ears"
PLATFORMS = {"IOS": "ios", "MAC_OS": "macos", "TV_OS": "tvos"}
BASE = os.environ.get("APP_STORE_CONNECT_URL", "https://api.appstoreconnect.apple.com/v1")
POLL_SECONDS = float(os.environ.get("APP_STORE_POLL_SECONDS", "30"))
POLLS = 60  # 30 minutes at the default interval
# A platform has at most one version in these states, and it takes edits.
EDITABLE = {"PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW", "DEVELOPER_REJECTED", "REJECTED",
            "METADATA_REJECTED", "INVALID_BINARY"}
# On sale, or replaced; every other state is in App Review's or the release's hands.
SETTLED = {"READY_FOR_DISTRIBUTION", "REPLACED_WITH_NEW_VERSION"}
WHATS_NEW_LIMIT = 4000
SCREENSHOTS = Path(os.environ.get("APP_STORE_SCREENSHOTS", Path(__file__).resolve().parents[2] / "screenshots"))
# The folders of screenshots/ each platform's version shows.
SCREENSHOT_FOLDERS = {"IOS": ("iphone", "ipad"), "MAC_OS": ("macos",), "TV_OS": ("tv",)}
# The App Store Connect display type that takes a PNG of this size.
DISPLAY_TYPES = {(1206, 2622): "APP_IPHONE_61", (2064, 2752): "APP_IPAD_PRO_3GEN_129",
                 (3840, 2160): "APP_APPLE_TV", (2880, 1800): "APP_DESKTOP"}
LOCALE = "en-US"
SHOT_POLLS = 150

key_file = None
dry_run = False


def fail(message):
    sys.exit(f"error: {message}")


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def raw_signature(der):
    """JWT's r||s from openssl's DER SEQUENCE of two INTEGERs; P-256 keeps every length short-form."""
    if der[:1] != b"\x30":
        fail("openssl produced no ECDSA signature")
    r_end = 4 + der[3]
    r, s = der[4:r_end], der[r_end + 2:r_end + 2 + der[r_end + 1]]
    return b"".join(n.lstrip(b"\0").rjust(32, b"\0") for n in (r, s))


def token():
    now = int(time.time())
    header = {"alg": "ES256", "kid": os.environ["APPLE_API_KEY_ID"], "typ": "JWT"}
    claims = {"iss": os.environ["APPLE_API_ISSUER_ID"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}
    signing_input = f"{b64url(json.dumps(header).encode())}.{b64url(json.dumps(claims).encode())}"
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key_file], input=signing_input.encode(),
                         stdout=subprocess.PIPE, check=True).stdout
    return f"{signing_input}.{b64url(raw_signature(der))}"


def call(method, url, body=None):
    request = urllib.request.Request(url, method=method, data=json.dumps(body).encode() if body else None, headers={
        "Authorization": f"Bearer {token()}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            return json.loads(response.read() or b"{}")
    except urllib.error.HTTPError as error:
        detail = error.read().decode(errors="replace")
        try:
            detail = "; ".join(f"{e['title']} {e['detail']}" + "".join(
                # Apple's reason a version cannot be reviewed is here, by the resource it is about.
                f"; {resource}: {a.get('detail', a.get('code'))}"
                for resource, errors in e.get("meta", {}).get("associatedErrors", {}).items() for a in errors)
                for e in json.loads(detail)["errors"])
        except (ValueError, KeyError, TypeError):
            pass
        fail(f"{method} {url} returned {error.code}: {detail}")


def get(path, params):
    """Every page of a list."""
    url = f"{BASE}{path}?{urllib.parse.urlencode(params)}"
    data = []
    while url:
        page = call("GET", url)
        data += page["data"]
        url = page.get("links", {}).get("next")
    return data


def write(method, path, data):
    if dry_run:
        print(f"would {method} {path} {json.dumps({'data': data}, ensure_ascii=False)}")
        return f"<new {data['type']}>"
    return call(method, BASE + path, {"data": data})["data"]["id"]


def ref(kind, id):
    return {"data": {"type": kind, "id": id}}


def find_app():
    apps = [a["id"] for a in get("/apps", {"filter[bundleId]": BUNDLE_ID}) if a["attributes"]["bundleId"] == BUNDLE_ID]
    if len(apps) != 1:
        fail(f"{len(apps)} apps have bundle id {BUNDLE_ID}; want 1")
    return apps[0]


def versions_of(app):
    found = {p: [] for p in PLATFORMS}
    for v in get(f"/apps/{app}/appStoreVersions", {"limit": 200}):
        if v["attributes"]["platform"] in found:
            found[v["attributes"]["platform"]].append(dict(v["attributes"], id=v["id"]))
    return found


def png_size(path):
    header = path.read_bytes()[:24]
    if header[:8] != b"\x89PNG\r\n\x1a\n":
        fail(f"{path} is not a PNG")
    return struct.unpack(">II", header[16:24])


def local_screenshots(platform):
    """{display type: [(path, md5)]} for the platform's folders, each in file order."""
    found = {}
    for folder in SCREENSHOT_FOLDERS[platform]:
        files = sorted((SCREENSHOTS / folder).glob("*.png"))
        if not files:
            fail(f"{platform}: {SCREENSHOTS / folder} holds no PNG")
        types = set()
        for path in files:
            size = png_size(path)
            if size not in DISPLAY_TYPES:
                fail(f"{platform}: {path} is {size[0]}x{size[1]}, which no display type in DISPLAY_TYPES takes")
            types.add(DISPLAY_TYPES[size])
        if len(types) != 1:
            fail(f"{platform}: {SCREENSHOTS / folder} mixes display types {sorted(types)}")
        display = types.pop()
        if display in found:
            fail(f"{platform}: two folders hold {display}")
        found[display] = [(p, hashlib.md5(p.read_bytes()).hexdigest()) for p in files]
    return found


def plan_screenshots(existing, ours):
    """[(action, display type)]: delete a set of a type not supplied, skip one
    whose checksums are already ours in order, replace every other."""
    return ([("delete", t) for t in existing if t not in ours]
            + [("skip" if existing.get(t) == [m for _, m in files] else "replace", t) for t, files in ours.items()])


def remove(path):
    if dry_run:
        print(f"would DELETE {path}")
    else:
        call("DELETE", BASE + path)


def upload_screenshot(platform, set_id, path, checksum):
    data = path.read_bytes()
    shot = write_full("POST", "/appStoreScreenshots", {
        "type": "appStoreScreenshots", "attributes": {"fileName": path.name, "fileSize": len(data)},
        "relationships": {"appStoreScreenshotSet": ref("appStoreScreenshotSets", set_id)}})
    if shot is None:
        return
    for op in shot["attributes"]["uploadOperations"]:
        request = urllib.request.Request(op["url"], method=op["method"], data=data[op["offset"]:op["offset"] + op["length"]],
                                         headers={h["name"]: h["value"] for h in op["requestHeaders"]})
        try:
            urllib.request.urlopen(request, timeout=120).read()
        except urllib.error.HTTPError as error:
            fail(f"{platform}: uploading {path.name} returned {error.code}")
    write_full("PATCH", f"/appStoreScreenshots/{shot['id']}", {"type": "appStoreScreenshots", "id": shot["id"],
               "attributes": {"uploaded": True, "sourceFileChecksum": checksum}})
    for poll in range(SHOT_POLLS):
        if poll:
            time.sleep(min(POLL_SECONDS, 2))
        state = call("GET", f"{BASE}/appStoreScreenshots/{shot['id']}")["data"]["attributes"]["assetDeliveryState"] or {}
        if state.get("state") == "COMPLETE":
            return
        if state.get("state") == "FAILED":
            reasons = "; ".join(f"{e.get('code')} {e.get('description')}" for e in state.get("errors") or [])
            fail(f"{platform}: {path.name} failed processing: {reasons}")
    fail(f"{platform}: {path.name} is still {state.get('state')} after {SHOT_POLLS} checks")


def write_full(method, path, data):
    """write(), returning the created resource whole; None on a dry run."""
    if dry_run:
        write(method, path, data)
        return None
    return call(method, BASE + path, {"data": data})["data"]


def sync_screenshots(platform, version, ours):
    """Makes en-US's screenshot sets of the platform's version `ours`, from
    local_screenshots. A set is replaced whole; an unchanged one is left alone."""
    existing, sets, localization = {}, {}, None
    if not version.startswith("<"):
        found = get(f"/appStoreVersions/{version}/appStoreVersionLocalizations", {"filter[locale]": LOCALE, "limit": 200})
        if not found:
            fail(f"{platform}: version {version} has no {LOCALE} localization")
        localization = found[0]["id"]
        for s in get(f"/appStoreVersionLocalizations/{localization}/appStoreScreenshotSets", {"limit": 200}):
            shots = get(f"/appStoreScreenshotSets/{s['id']}/appStoreScreenshots", {"limit": 200})
            sets[s["attributes"]["screenshotDisplayType"]] = (s["id"], [x["id"] for x in shots])
            # A screenshot Apple has not finished with matches nothing of ours.
            existing[s["attributes"]["screenshotDisplayType"]] = [
                x["attributes"]["sourceFileChecksum"] if (x["attributes"].get("assetDeliveryState") or {}).get("state") == "COMPLETE"
                else None for x in shots]
    prefix = "would " if dry_run else ""
    for action, display in plan_screenshots(existing, ours):
        if action == "skip":
            print(f"{platform}: {display}: {prefix}skip {len(ours[display])} unchanged screenshots")
            continue
        if action == "delete":
            remove(f"/appStoreScreenshotSets/{sets[display][0]}")
            print(f"{platform}: {display}: {prefix}delete the set, which is not supplied")
            continue
        set_id, old = sets.get(display, (None, []))
        for shot in old:
            remove(f"/appStoreScreenshots/{shot}")
        if set_id is None:
            created = write_full("POST", "/appStoreScreenshotSets", {
                "type": "appStoreScreenshotSets", "attributes": {"screenshotDisplayType": display},
                "relationships": {"appStoreVersionLocalization": ref("appStoreVersionLocalizations", localization or "<new>")}})
            set_id = created["id"] if created else "<new>"
        for path, checksum in ours[display]:
            upload_screenshot(platform, set_id, path, checksum)
        print(f"{platform}: {display}: {prefix}replace with {len(ours[display])} screenshots (had {len(old)})")


def sync_all():
    ours = {p: local_screenshots(p) for p in SCREENSHOT_FOLDERS}
    for platform, versions in versions_of(find_app()).items():
        editable = next((v["id"] for v in versions if v["appVersionState"] in EDITABLE), None)
        if editable:
            sync_screenshots(platform, editable, ours[platform])
        else:
            print(f"{platform}: no editable version; screenshots left alone")


def git(*args):
    return subprocess.run(["git", *args], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, timeout=60)


def commit_of(platform, version, head):
    """The tag v<version>, or, for a version released without one, the commit
    of head's history that its build number N counts, as `git rev-list --count`."""
    tag = f"v{version}"
    if git("rev-parse", "--quiet", "--verify", f"refs/tags/{tag}").returncode == 0:
        return tag
    number = int(version.rsplit(".", 1)[1])
    commits = git("rev-list", "--reverse", head).stdout.split()
    commit = commits[number - 1] if number <= len(commits) else None
    if not commit or git("rev-list", "--count", commit).stdout.strip() != str(number):
        fail(f"{platform}: {version} is on sale, and neither a tag {tag} nor commit {number} of {head} names it")
    return commit


def changelog(platform, commit):
    shown = git("show", f"{commit}:changelog-{PLATFORMS[platform]}.json")
    # A commit from before the file existed has no entries.
    return json.loads(shown.stdout) if shown.returncode == 0 else []


def whats_new(platform, version, live):
    path = f"changelog-{PLATFORMS[platform]}.json"
    head = commit_of(platform, version, "HEAD")
    cutoff = max((e["date"] for e in changelog(platform, commit_of(platform, live, head))), default=None) if live else None
    newer = [e for e in changelog(platform, head) if cutoff is None or e["date"] > cutoff]
    if not newer:
        since = f"newer than {cutoff}, the newest at v{live}, the version on sale" if cutoff else "at all"
        fail(f"{platform}: {path} has no entry {since}; add an entry to {path}")
    text = None
    for entry in newer:
        day = "\n".join(f"· {change}" for change in entry["changes"])
        grown = day if text is None else f"{text}\n{day}"
        # A day is whole or absent: an overflowing day ends the text, even if an older day would fit.
        if len(grown) > WHATS_NEW_LIMIT:
            break
        text = grown
    if text is None:
        fail(f"{platform}: the newest day in {path}, {newer[0]['date']}, is {len(grown)} characters; Apple allows {WHATS_NEW_LIMIT}")
    return text


def wait_for_builds(app, version, number, platforms):
    builds, waiting = {}, {}
    for poll in range(POLLS):
        if poll:
            time.sleep(POLL_SECONDS)
        waiting = {}
        for platform in platforms:
            if platform in builds:
                continue
            found = get("/builds", {"filter[app]": app, "filter[preReleaseVersion.platform]": platform,
                                    "filter[preReleaseVersion.version]": version, "filter[version]": number})
            state = found[0]["attributes"]["processingState"] if found else "missing"
            if state in ("FAILED", "INVALID"):
                fail(f"{platform}: build {number} of {version} is {state}")
            if state == "VALID":
                builds[platform] = found[0]["id"]
            else:
                waiting[platform] = state
        if not waiting:
            return builds
    fail("; ".join(f"{p}: build {number} of {version} is still {s} after {POLLS} checks" for p, s in waiting.items()))


def submit(version):
    number = version.rsplit(".", 1)[1]
    shots = {p: local_screenshots(p) for p in SCREENSHOT_FOLDERS}
    app = find_app()
    found = versions_of(app)
    plans, report = {}, {}
    for platform, versions in found.items():
        this = next((v for v in versions if v["versionString"] == version), None)
        if this and this["appVersionState"] not in EDITABLE:
            report[platform] = f"{platform}: {version} is already {this['appVersionState']}; nothing to do"
            continue
        busy = next((v for v in versions if v["appVersionState"] not in EDITABLE | SETTLED), None)
        if busy:
            report[platform] = f"{platform}: skipped; {busy['versionString']} is {busy['appVersionState']}"
            continue
        editable = next((v["id"] for v in versions if v["appVersionState"] in EDITABLE), None)
        live = next((v["versionString"] for v in versions if v["appVersionState"] == "READY_FOR_DISTRIBUTION"), None)
        # One a failed run created, or one App Review sent back, takes the version again.
        open_submissions = get("/reviewSubmissions", {"filter[app]": app, "filter[platform]": platform,
                                                      "filter[state]": "READY_FOR_REVIEW,UNRESOLVED_ISSUES"})
        submission = open_submissions[0]["id"] if open_submissions else None
        items = get(f"/reviewSubmissions/{submission}/items", {"include": "appStoreVersion"}) if submission and editable else []
        plans[platform] = {
            "version": editable,
            # Apple takes no What's New for a platform's first version.
            "notes": whats_new(platform, version, live) if live else None,
            "submission": submission,
            "has_version": any((i["relationships"].get("appStoreVersion", {}).get("data") or {}).get("id") == editable for i in items),
        }
    builds = wait_for_builds(app, version, number, list(plans))

    # Every platform's version and notes, then every submission, so a refusal
    # from Apple stops before any platform reaches App Review.
    for platform, plan in plans.items():
        attributes = {"versionString": version, "releaseType": "AFTER_APPROVAL"}
        build = ref("builds", builds[platform])
        if plan["version"]:
            write("PATCH", f"/appStoreVersions/{plan['version']}", {"type": "appStoreVersions", "id": plan["version"],
                  "attributes": attributes, "relationships": {"build": build}})
        else:
            plan["version"] = write("POST", "/appStoreVersions", {"type": "appStoreVersions",
                                    "attributes": dict(attributes, platform=platform),
                                    "relationships": {"app": ref("apps", app), "build": build}})
        if plan["notes"] is None:
            continue
        if dry_run and plan["version"].startswith("<"):
            print(f"would set whatsNew on every localization of the new {platform} version: "
                  f"{json.dumps(plan['notes'], ensure_ascii=False)}")
            continue
        for localization in get(f"/appStoreVersions/{plan['version']}/appStoreVersionLocalizations", {"limit": 200}):
            write("PATCH", f"/appStoreVersionLocalizations/{localization['id']}", {"type": "appStoreVersionLocalizations",
                  "id": localization["id"], "attributes": {"whatsNew": plan["notes"]}})
    for platform, plan in plans.items():
        sync_screenshots(platform, plan["version"], shots[platform])
    for platform, plan in plans.items():
        if not plan["submission"]:
            plan["submission"] = write("POST", "/reviewSubmissions", {"type": "reviewSubmissions",
                                       "attributes": {"platform": platform}, "relationships": {"app": ref("apps", app)}})
        if not plan["has_version"]:
            write("POST", "/reviewSubmissionItems", {"type": "reviewSubmissionItems", "relationships": {
                "reviewSubmission": ref("reviewSubmissions", plan["submission"]),
                "appStoreVersion": ref("appStoreVersions", plan["version"])}})
    for platform, plan in plans.items():
        write("PATCH", f"/reviewSubmissions/{plan['submission']}", {"type": "reviewSubmissions",
              "id": plan["submission"], "attributes": {"submitted": True}})
        report[platform] = f"{platform}: {'would submit' if dry_run else 'submitted'} {version} (build {number}) for review"
    for platform in PLATFORMS:
        print(report[platform])


def release():
    found = versions_of(find_app())
    for platform, versions in found.items():
        pending = next((v for v in versions if v["appVersionState"] == "PENDING_DEVELOPER_RELEASE"), None)
        if pending:
            write("POST", "/appStoreVersionReleaseRequests", {"type": "appStoreVersionReleaseRequests",
                  "relationships": {"appStoreVersion": ref("appStoreVersions", pending["id"])}})
            print(f"{platform}: {'would release' if dry_run else 'released'} {pending['versionString']}")
            continue
        newest = max(versions, key=lambda v: v["createdDate"], default=None)
        print(f"{platform}: {newest['versionString']} {newest['appVersionState']}" if newest else f"{platform}: no version")


def main():
    global key_file, dry_run
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    submit_parser = commands.add_parser("submit")
    submit_parser.add_argument("version")
    submit_parser.add_argument("--dry-run", action="store_true")
    commands.add_parser("release").add_argument("--dry-run", action="store_true")
    commands.add_parser("sync-screenshots").add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    dry_run = args.dry_run
    if args.command == "submit" and not re.fullmatch(r"\d+\.\d+\.\d+", args.version):
        fail(f"{args.version} is not M.m.N")
    with tempfile.TemporaryDirectory() as folder:
        key_file = os.path.join(folder, "key.p8")
        with open(key_file, "w") as f:
            f.write(os.environ["APPLE_API_KEY"])
        if args.command == "submit":
            submit(args.version)
        elif args.command == "sync-screenshots":
            sync_all()
        else:
            release()


if __name__ == "__main__":
    main()
