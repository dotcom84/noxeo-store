#!/usr/bin/env python3
"""Checks repos.json; with --online every listed repo is fetched and its key compared."""
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "repo"))
import macrepo  # noqa: E402

FIELDS = {"name", "description", "url", "key", "maintainer"}


def main():
    directory = json.loads(Path(__file__).with_name("repos.json").read_text(encoding="utf-8"))
    problems, keys = [], set()
    if directory.get("format") != 1:
        problems.append("format muss 1 sein")
    for entry in directory["repos"]:
        name = entry.get("name", "?")
        if set(entry) != FIELDS or not all(isinstance(value, str) and value for value in entry.values()):
            problems.append(f"{name}: genau diese Felder ausfuellen: {', '.join(sorted(FIELDS))}")
            continue
        if entry["key"] in keys:
            problems.append(f"{name}: Schluessel ist doppelt")
        keys.add(entry["key"])
        if not entry["url"].startswith("https://") or not entry["url"].endswith(".json"):
            problems.append(f"{name}: url muss mit https:// beginnen und auf .json enden")
        elif "--online" in sys.argv:
            try:
                _, index = macrepo.check(entry["url"], entry["key"])
                if not index["apps"]:
                    problems.append(f"{name}: enthaelt noch keine App")
            except macrepo.Rejected as error:
                problems.append(f"{name}: {error}")
    if problems:
        sys.exit("\n".join(problems))
    print(f"{len(directory['repos'])} Eintraege in Ordnung")


if __name__ == "__main__":
    main()
