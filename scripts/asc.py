#!/usr/bin/env python3
"""App Store Connect API helpers for .github/workflows/testflight.yml.

Read-only against App Store Connect: it never creates a submission, never adds a build to review
and never releases anything. Auth is the team API key from the environment (never arguments):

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


def build_state(get: Getter, app: str, number: int) -> str | None:
    q = urllib.parse.urlencode({"filter[app]": app, "filter[version]": str(number),
                                "fields[builds]": "version,processingState", "limit": 5})
    data = get(f"/v1/builds?{q}").get("data", [])
    return data[0]["attributes"].get("processingState") if data else None


def wait(get: Getter, bundle_id: str, number: int, timeout: int, interval: int = 30,
         sleep: Callable[[float], None] = time.sleep, clock: Callable[[], float] = time.monotonic) -> int:
    app = app_id(get, bundle_id)
    deadline = clock() + timeout
    last = None
    while True:
        state = build_state(get, app, number)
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
    s.add_argument("--timeout", type=int, default=3600)
    a = p.parse_args(argv)
    get = http_getter()
    if a.cmd == "app-id":
        print(app_id(get, a.bundle_id))
    elif a.cmd == "next-build":
        print(next_build(get, a.bundle_id, a.floor))
    else:
        sys.exit(wait(get, a.bundle_id, a.build, a.timeout))


if __name__ == "__main__":
    main()
