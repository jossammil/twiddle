#!/usr/bin/env python3
"""Writes an AltStore / SideStore source (apps.json) for a Twiddle release."""
import argparse
import datetime
import json
import os

parser = argparse.ArgumentParser()
parser.add_argument("--repo", required=True, help="owner/name on GitHub")
parser.add_argument("--version", required=True)
parser.add_argument("--ipa", required=True)
parser.add_argument("--out", required=True)
args = parser.parse_args()

owner = args.repo.split("/")[0]
base = f"https://github.com/{args.repo}"
raw = f"https://raw.githubusercontent.com/{args.repo}/main"
now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

source = {
    "name": "Twiddle",
    "identifier": f"io.github.{owner.lower()}.twiddle.source",
    "subtitle": "Your iPhone as a trackpad, keyboard and macropad.",
    "website": base,
    "iconURL": f"{raw}/Twiddle/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png",
    "apps": [
        {
            "name": "Twiddle",
            "bundleIdentifier": f"io.github.{owner.lower()}.twiddle",
            "developerName": owner,
            "subtitle": "Bluetooth trackpad, keyboard and macropad.",
            "localizedDescription": (
                "Twiddle turns your iPhone into a Bluetooth keyboard, trackpad, media remote and "
                "macropad for Mac, Windows, Linux, iPad and Android. It pairs like any Bluetooth "
                "keyboard: nothing to install on the computer."
            ),
            "iconURL": f"{raw}/Twiddle/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png",
            "tintColor": "45D9A8",
            "category": "utilities",
            "appPermissions": {
                "entitlements": [],
                "privacy": {
                    "NSBluetoothAlwaysUsageDescription": "Act as a keyboard and mouse for your computer.",
                    "NSMotionUsageDescription": "Air mouse.",
                },
            },
            "versions": [
                {
                    "version": args.version,
                    "date": now,
                    "downloadURL": f"{base}/releases/download/v{args.version}/Twiddle.ipa",
                    "size": os.path.getsize(args.ipa),
                    "minOSVersion": "17.0",
                }
            ],
        }
    ],
    "news": [],
}

with open(args.out, "w") as f:
    json.dump(source, f, indent=2)
print(f"wrote {args.out}")
