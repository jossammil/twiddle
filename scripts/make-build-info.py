#!/usr/bin/env python3
"""Writes build.json: what the app's update checker reads to learn about the newest build.

Lists recent commits so the app can show what changed since the build it's running.
"""
import argparse
import datetime
import json
import subprocess

parser = argparse.ArgumentParser()
parser.add_argument("--repo", required=True, help="owner/name on GitHub")
parser.add_argument("--channel", required=True, choices=["nightly", "stable"])
parser.add_argument("--version", required=True)
parser.add_argument("--build", required=True, type=int)
parser.add_argument("--commit", required=True)
parser.add_argument("--ipa-url", required=True)
parser.add_argument("--out", required=True)
args = parser.parse_args()

log = subprocess.run(
    ["git", "log", "-n", "30", "--format=%H%x1f%cI%x1f%s"],
    check=True, capture_output=True, text=True,
).stdout
changes = []
for line in log.splitlines():
    sha, date, subject = line.split("\x1f", 2)
    changes.append({"commit": sha, "date": date, "summary": subject})

info = {
    "channel": args.channel,
    "version": args.version,
    "build": args.build,
    "commit": args.commit,
    "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "ipaURL": args.ipa_url,
    "changes": changes,
}
with open(args.out, "w") as f:
    json.dump(info, f, indent=2)
