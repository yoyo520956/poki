#!/usr/bin/env python3
"""Pick the newest Xcode installed on this runner and print its metadata in the same
`key=value` form `release-toolchain.py select-xcode --format github-output` prints.

Only for a trial build on a runner that cannot host the pinned stable Xcode (27.2): the fork
cannot get the `xcode-27` larger runner, and every standard macOS image stops at an older
Xcode. The pinned stable release path is untouched; this script is called only after that
selection has already failed.
"""
import glob
import os
import plistlib
import re
import subprocess
import sys


def version_of(app: str) -> str:
    try:
        with open(os.path.join(app, "Contents", "version.plist"), "rb") as f:
            return str(plistlib.load(f).get("CFBundleShortVersionString", "0"))
    except Exception:
        return "0"


def sort_key(v: str):
    return tuple(int(p) if p.isdigit() else 0 for p in re.split(r"[.]", v))


def run(*args, developer_dir: str) -> str:
    return subprocess.run(
        args,
        env={**os.environ, "DEVELOPER_DIR": developer_dir},
        capture_output=True,
        text=True,
        check=False,
    ).stdout.strip()


def main() -> int:
    apps = sorted(glob.glob("/Applications/Xcode*.app"), key=lambda p: sort_key(version_of(p)))
    if not apps:
        print("no Xcode found in /Applications", file=sys.stderr)
        return 1
    app = apps[-1]
    dev = os.path.join(app, "Contents", "Developer")

    with open(os.path.join(app, "Contents", "version.plist"), "rb") as f:
        vp = plistlib.load(f)
    with open(os.path.join(app, "Contents", "Info.plist"), "rb") as f:
        ip = plistlib.load(f)

    sdk_path = run("xcrun", "--sdk", "iphoneos", "--show-sdk-path", developer_dir=dev)
    if not sdk_path:
        print("no iPhoneOS SDK", file=sys.stderr)
        return 1
    with open(os.path.join(sdk_path, "SDKSettings.plist"), "rb") as f:
        sd = plistlib.load(f)
    with open(os.path.join(sdk_path, "System", "Library", "CoreServices", "SystemVersion.plist"), "rb") as f:
        sv = plistlib.load(f)

    platform = os.path.join(sdk_path.split("/Platforms/")[0], "Platforms", "iPhoneOS.platform")
    with open(os.path.join(platform, "version.plist"), "rb") as f:
        pv = plistlib.load(f)

    pairs = (
        ("developer-dir", dev),
        ("xcode-app", app),
        ("xcode-version", str(vp.get("CFBundleShortVersionString", ""))),
        ("xcode-build", str(vp.get("ProductBuildVersion", ""))),
        ("dt-xcode", str(ip.get("DTXcode", ""))),
        ("sdk-name", str(sd.get("CanonicalName", ""))),
        ("sdk-version", str(sd.get("Version", ""))),
        ("sdk-build", str(sv.get("ProductBuildVersion", ""))),
        ("platform-build", str(pv.get("ProductBuildVersion", ""))),
    )
    print("\n".join(f"{k}={v}" for k, v in pairs))
    return 0


if __name__ == "__main__":
    sys.exit(main())
