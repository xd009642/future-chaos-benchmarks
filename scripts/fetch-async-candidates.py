#!/usr/bin/env python3
"""Query crates.io for popular asynchronous crates and print a candidate list.

Usage:
    python3 scripts/fetch-async-candidates.py > /tmp/async-candidates.json
"""
import json
import urllib.request
import urllib.error
import sys

USER_AGENT = "future-chaos-benchmark/0.1 (contact@example.com)"

def fetch(url):
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.loads(resp.read().decode("utf-8"))

def crates_in_category(category, per_page=100):
    data = fetch(
        f"https://crates.io/api/v1/crates?category={category}"
        f"&per_page={per_page}&sort=downloads"
    )
    return data.get("crates", [])

def crates_with_keyword(keyword, per_page=100):
    data = fetch(
        f"https://crates.io/api/v1/crates?q=keyword:{keyword}"
        f"&per_page={per_page}&sort=downloads"
    )
    return data.get("crates", [])

def main():
    crates = []
    seen = set()
    for category in ["asynchronous", "network-programming", "concurrency"]:
        try:
            for c in crates_in_category(category, per_page=100):
                if c["name"] not in seen:
                    seen.add(c["name"])
                    crates.append(c)
        except urllib.error.HTTPError as e:
            print(f"warn: category {category}: {e}", file=sys.stderr)

    # Fallback keyword searches for narrower primitives.
    for keyword in ["async", "channel", "pool", "runtime"]:
        try:
            for c in crates_with_keyword(keyword, per_page=50):
                if c["name"] not in seen:
                    seen.add(c["name"])
                    crates.append(c)
        except urllib.error.HTTPError as e:
            print(f"warn: keyword {keyword}: {e}", file=sys.stderr)

    crates.sort(key=lambda c: c["recent_downloads"], reverse=True)

    results = [
        {
            "name": c["name"],
            "description": (c.get("description") or "").strip().replace("\n", " "),
            "repository": c.get("repository") or "",
            "downloads": c["downloads"],
            "recent_downloads": c["recent_downloads"],
            "default_version": c["default_version"],
        }
        for c in crates[:150]
    ]
    print(json.dumps(results, indent=2))


if __name__ == "__main__":
    main()
