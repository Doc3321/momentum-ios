#!/usr/bin/env python3
"""App Store Connect API helpers for .github/workflows/testflight.yml.

Everything but `beta-review` only reads. `beta-review` puts one build in one external TestFlight group and submits it
for Apple's beta review; nothing here releases anything on the App Store. The log of a public repo is public: no command
prints a tester, an address or a contact. Auth is the team API key from the environment (never arguments):

  ASC_KEY_ID, ASC_ISSUER_ID, and ASC_KEY_P8 (the .p8 text) or ASC_KEY_PATH (a file).

Commands:
  app-id --bundle-id ID              The App Store Connect app id for a bundle id.
  next-build --bundle-id ID --floor N
                                     max(highest uploaded CFBundleVersion + 1, N). Builds of every
                                     version and processing state count, so a retry or a re-run
                                     never reuses a number App Store Connect already has.
  wait --bundle-id ID --build N [--timeout S]
                                     Polls until build N is processed: exit 0 when VALID,
                                     1 when FAILED/INVALID, 2 on timeout.
  beta-status --bundle-id ID         Builds, their beta review state and the groups they are in.
  beta-internal --bundle-id ID       The account holder gets every build of this app.
  beta-review --bundle-id ID --build N --platform P --group NAME --notes TEXT [--replaces N]
                                     Gives build N to the external group and submits it for beta review. The build it
                                     replaces is taken out of the group first, so nobody is invited to that one.

JWT signing needs PyJWT + cryptography (`pip install "pyjwt[crypto]"`).
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from typing import Callable

API = "https://api.appstoreconnect.apple.com"
Getter = Callable[[str], dict]


def token() -> str:
    import jwt  # PyJWT

    key_id = os.environ["ASC_KEY_ID"]
    issuer = os.environ["ASC_ISSUER_ID"]
    p8 = os.environ.get("ASC_KEY_P8") or open(os.environ["ASC_KEY_PATH"], encoding="utf-8").read()
    now = int(time.time())
    return jwt.encode(
        {"iss": issuer, "iat": now, "exp": now + 15 * 60, "aud": "appstoreconnect-v1"},
        p8,
        algorithm="ES256",
        headers={"kid": key_id, "typ": "JWT"},
    )


def http_getter() -> Getter:
    bearer = token()

    def get(path: str) -> dict:
        url = path if path.startswith("http") else API + path
        req = urllib.request.Request(url, headers={"Authorization": f"Bearer {bearer}"})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:  # noqa: S310 (fixed https host)
                return json.load(r)
        except urllib.error.HTTPError as e:  # never print the token; the body is Apple's error
            raise SystemExit(f"App Store Connect {e.code} for {urllib.parse.urlsplit(url).path}: {e.read()[:500]!r}") from None

    return get


def http_sender() -> Callable[[str, str, dict | None], tuple[int, dict]]:
    bearer = token()

    def send(method: str, path: str, body: dict | None = None) -> tuple[int, dict]:
        req = urllib.request.Request(API + path, method=method, data=None if body is None else json.dumps(body).encode(),
                                     headers={"Authorization": f"Bearer {bearer}", "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:  # noqa: S310 (fixed https host)
                raw = r.read()
                return r.status, json.loads(raw) if raw else {}
        except urllib.error.HTTPError as e:
            return e.code, json.loads(e.read() or b"{}")

    return send


def errors(body: dict) -> str:
    return "; ".join(f"{e.get('code')}: {e.get('detail')}" for e in body.get("errors", []))[:600]


def beta_builds(get: Getter, app: str) -> list[dict]:
    """The newest builds with what beta review says about each."""
    q = urllib.parse.urlencode({"filter[app]": app, "sort": "-uploadedDate", "limit": 12,
                                "include": "buildBetaDetail,betaAppReviewSubmission,preReleaseVersion",
                                "fields[builds]": "version,processingState,expired,buildBetaDetail,betaAppReviewSubmission,preReleaseVersion"})
    page = get(f"/v1/builds?{q}")
    more = {(i["type"], i["id"]): i["attributes"] for i in page.get("included", [])}

    def of(b: dict, name: str) -> dict:
        d = b.get("relationships", {}).get(name, {}).get("data")
        return more.get((d["type"], d["id"]), {}) if d else {}

    return [{"id": b["id"], "number": b["attributes"]["version"], "state": b["attributes"]["processingState"],
             "expired": b["attributes"].get("expired"), "platform": of(b, "preReleaseVersion").get("platform"),
             "version": of(b, "preReleaseVersion").get("version"), "external": of(b, "buildBetaDetail").get("externalBuildState"),
             "review": of(b, "betaAppReviewSubmission").get("betaReviewState")} for b in page["data"]]


def group_ids(get: Getter, app: str) -> dict[str, dict]:
    q = urllib.parse.urlencode({"filter[app]": app, "fields[betaGroups]": "name,isInternalGroup", "limit": 50})
    return {g["attributes"]["name"]: {"id": g["id"], "internal": g["attributes"].get("isInternalGroup")} for g in get(f"/v1/betaGroups?{q}")["data"]}


def group_builds(get: Getter, group: str) -> list[str]:
    return [b["id"] for b in get(f"/v1/betaGroups/{group}/builds?limit=50&fields[builds]=version")["data"]]


def beta_status(get: Getter, bundle_id: str) -> None:
    app = app_id(get, bundle_id)
    every = group_ids(get, app)
    for name, g in every.items():
        if g["internal"]:
            print(f"internal group {name}: {len(testers(get, g['id']))} testers")
    outside = {name: g["id"] for name, g in every.items() if not g["internal"]}
    groups = {name: group_builds(get, g) for name, g in outside.items()}
    for name, g in outside.items():  # how many, never who: the log is public
        people = get(f"/v1/betaGroups/{g}/betaTesters?fields[betaTesters]=state&limit=50")["data"]
        print(f"group {name}: {len(people)} testers {sorted(str(t['attributes'].get('state')) for t in people)}")
    for b in beta_builds(get, app):
        held = [name for name, ids in groups.items() if b["id"] in ids]
        print(f"{b['platform']} {b['version']} ({b['number']}): {b['state']}, external {b['external']}, review {b['review']}, groups {held}")


def testers(get: Getter, group: str) -> list[str]:
    return [t["id"] for t in get(f"/v1/betaGroups/{group}/betaTesters?fields[betaTesters]=state&limit=50")["data"]]


def beta_internal(get: Getter, send, bundle_id: str) -> int:
    """The account holder, and nobody else, gets every build of this app. No review."""
    owner = get("/v1/users?filter[roles]=ACCOUNT_HOLDER&fields[users]=username,firstName,lastName&limit=1")["data"][0]["attributes"]
    app = app_id(get, bundle_id)
    inside = next((g["id"] for g in group_ids(get, app).values() if g["internal"]), None)
    if not inside:
        code, body = send("POST", "/v1/betaGroups", {"data": {"type": "betaGroups", "attributes": {"name": "Team", "isInternalGroup": True, "hasAccessToAllBuilds": True},
                          "relationships": {"app": {"data": {"type": "apps", "id": app}}}}})
        if code >= 300:
            raise SystemExit(f"could not make the group: {errors(body)}")
        inside = body["data"]["id"]
    if not testers(get, inside):
        code, body = send("POST", "/v1/betaTesters", {"data": {"type": "betaTesters",
                          "attributes": {"email": owner["username"], "firstName": owner["firstName"], "lastName": owner["lastName"]},
                          "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": inside}]}}}})
        if code >= 300:  # Apple's message can repeat the address, and this log is public
            raise SystemExit("could not add the account holder: " + errors(body).replace(owner["username"], "(address)"))
    beta_status(get, bundle_id)
    return 0


def beta_review(get: Getter, send, bundle_id: str, number: int, platform: str, group: str, notes: str, replaces: int | None) -> int:
    app = app_id(get, bundle_id)
    builds = [b for b in beta_builds(get, app) if b["platform"] == platform]
    one = next((b for b in builds if b["number"] == str(number)), None)
    if not one or one["state"] != "VALID" or one["expired"]:
        raise SystemExit(f"build {number} for {platform} is not ready")
    g = group_ids(get, app).get(group)
    if not g or g["internal"]:
        raise SystemExit(f"no external group named {group}")
    # The review needs a contact and a way in; both are filled in once, by hand, in App Store Connect.
    review = get(f"/v1/apps/{app}/betaAppReviewDetail")["data"]["attributes"]
    if not (review.get("contactEmail") and review.get("contactPhone")) or review.get("demoAccountRequired"):
        raise SystemExit("Test Information is incomplete, or asks for a sign-in")

    old = next((b for b in builds if replaces and b["number"] == str(replaces)), None)
    link = f"/v1/betaGroups/{g['id']}/relationships/builds"
    if old and old["id"] in group_builds(get, g["id"]):
        code, body = send("DELETE", link, {"data": [{"type": "builds", "id": old["id"]}]})
        if code >= 300:
            raise SystemExit(f"could not take build {replaces} out of {group}: {errors(body)}")
        print(f"build {replaces} is out of {group}")

    texts = get(f"/v1/builds/{one['id']}/betaBuildLocalizations")["data"]
    for t in texts:
        code, body = send("PATCH", f"/v1/betaBuildLocalizations/{t['id']}", {"data": {"type": "betaBuildLocalizations", "id": t["id"], "attributes": {"whatsNew": notes}}})
        if code >= 300:
            raise SystemExit(f"What to Test: {errors(body)}")
    if not texts:
        code, body = send("POST", "/v1/betaBuildLocalizations", {"data": {"type": "betaBuildLocalizations", "attributes": {"locale": "en-US", "whatsNew": notes},
                          "relationships": {"build": {"data": {"type": "builds", "id": one["id"]}}}}})
        if code >= 300:
            raise SystemExit(f"What to Test: {errors(body)}")

    if one["id"] not in group_builds(get, g["id"]):
        code, body = send("POST", link, {"data": [{"type": "builds", "id": one["id"]}]})
        if code >= 300:
            raise SystemExit(f"could not add build {number} to {group}: {errors(body)}")
    if not one["review"]:
        code, body = send("POST", "/v1/betaAppReviewSubmissions", {"data": {"type": "betaAppReviewSubmissions",
                          "relationships": {"build": {"data": {"type": "builds", "id": one["id"]}}}}})
        if code >= 300:
            print(f"not submitted: {errors(body)}")
            beta_status(get, bundle_id)
            return 1
    beta_status(get, bundle_id)
    return 0


def app_id(get: Getter, bundle_id: str) -> str:
    q = urllib.parse.urlencode({"filter[bundleId]": bundle_id, "fields[apps]": "bundleId", "limit": 2})
    data = get(f"/v1/apps?{q}")["data"]
    exact = [a for a in data if a.get("attributes", {}).get("bundleId") == bundle_id]
    if not exact:
        raise SystemExit(
            f"No App Store Connect app with bundle id {bundle_id}. Create it first: App Store Connect → "
            "Apps → + → New App."
        )
    return exact[0]["id"]


def build_numbers(get: Getter, app: str) -> list[int]:
    q = urllib.parse.urlencode({"filter[app]": app, "fields[builds]": "version,processingState",
                                "sort": "-uploadedDate", "limit": 200})
    url = f"/v1/builds?{q}"
    out: list[int] = []
    while url:
        page = get(url)
        for b in page.get("data", []):
            v = str(b.get("attributes", {}).get("version", ""))
            if v.isdigit():
                out.append(int(v))
            elif v.split(".")[0].isdigit():  # "12.1" style: the leading integer orders it
                out.append(int(v.split(".")[0]))
        url = page.get("links", {}).get("next")
    return out


def next_build(get: Getter, bundle_id: str, floor: int) -> int:
    nums = build_numbers(get, app_id(get, bundle_id))
    return max([floor] + [n + 1 for n in nums])


def build_state(get: Getter, app: str, number: int, platform: str = "IOS") -> str | None:
    # The iPhone and Mac builds of one app may share a number.
    q = urllib.parse.urlencode({"filter[app]": app, "filter[version]": str(number),
                                "filter[preReleaseVersion.platform]": platform,
                                "fields[builds]": "version,processingState", "limit": 5})
    data = get(f"/v1/builds?{q}").get("data", [])
    return data[0]["attributes"].get("processingState") if data else None


def wait(get: Getter, bundle_id: str, number: int, timeout: int, interval: int = 30,
         platform: str = "IOS",
         sleep: Callable[[float], None] = time.sleep, clock: Callable[[], float] = time.monotonic) -> int:
    app = app_id(get, bundle_id)
    deadline = clock() + timeout
    last = None
    while True:
        state = build_state(get, app, number, platform)
        if state != last:
            print(f"build {number}: {state or 'not visible yet'}", flush=True)
            last = state
        if state == "VALID":
            return 0
        if state in ("FAILED", "INVALID"):
            return 1
        if clock() >= deadline:
            return 2
        sleep(interval)


def main(argv: list[str] | None = None) -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("app-id")
    s.add_argument("--bundle-id", required=True)
    s = sub.add_parser("next-build")
    s.add_argument("--bundle-id", required=True)
    s.add_argument("--floor", type=int, default=1)
    s = sub.add_parser("wait")
    s.add_argument("--bundle-id", required=True)
    s.add_argument("--build", type=int, required=True)
    s.add_argument("--platform", choices=["IOS", "MAC_OS"], default="IOS")
    s.add_argument("--timeout", type=int, default=3600)
    s = sub.add_parser("beta-status")
    s.add_argument("--bundle-id", required=True)
    s = sub.add_parser("beta-internal")
    s.add_argument("--bundle-id", required=True)
    s = sub.add_parser("beta-review")
    s.add_argument("--bundle-id", required=True)
    s.add_argument("--build", type=int, required=True)
    s.add_argument("--platform", choices=["IOS", "MAC_OS"], required=True)
    s.add_argument("--group", required=True)
    s.add_argument("--notes", required=True)
    s.add_argument("--replaces", type=int)
    a = p.parse_args(argv)
    get = http_getter()
    if a.cmd == "app-id":
        print(app_id(get, a.bundle_id))
    elif a.cmd == "next-build":
        print(next_build(get, a.bundle_id, a.floor))
    elif a.cmd == "beta-status":
        beta_status(get, a.bundle_id)
    elif a.cmd == "beta-internal":
        sys.exit(beta_internal(get, http_sender(), a.bundle_id))
    elif a.cmd == "beta-review":
        sys.exit(beta_review(get, http_sender(), a.bundle_id, a.build, a.platform, a.group, a.notes, a.replaces))
    else:
        sys.exit(wait(get, a.bundle_id, a.build, a.timeout, platform=a.platform))


if __name__ == "__main__":
    main()
