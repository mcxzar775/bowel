#!/usr/bin/env python3
"""Rewrite the iOS bundle identifier and App Group before a device build.

Usage: python3 scripts/ios-set-ids.py <bundle-id>

The tunnel's identifier becomes <bundle-id>.tunnel and the App Group
becomes group.<bundle-id>. Those three strings must stay in lockstep:
the entitlements, mygo.json, and the two Swift groupID constants.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

OLD = "com.willingforce.bowel"
ROOT = Path(__file__).resolve().parents[1]
FILES = [
    ROOT / "mobile/ios/Bowel.entitlements",
    ROOT / "mobile/ios/PacketTunnel/PacketTunnel.entitlements",
    ROOT / "mobile/ios/PacketTunnel/PacketTunnelProvider.swift",
    ROOT / "internal/iosvpn/swift/Sources/Iosvpn/Iosvpn.swift",
    ROOT / "mobile/ios/sideload/entitlements.plist",
]


def main() -> int:
    if len(sys.argv) != 2 or not sys.argv[1].strip():
        print("usage: ios-set-ids.py <bundle-id>", file=sys.stderr)
        return 2
    new = sys.argv[1].strip()
    if new == OLD:
        print(f"bundle id already {new}")
        return 0
    if "." not in new or new.endswith(".tunnel"):
        print(f"refusing bundle id {new!r}: use the app id, not the tunnel id", file=sys.stderr)
        return 2

    mygo_path = ROOT / "mygo.json"
    conf = json.loads(mygo_path.read_text(encoding="utf-8"))
    ios = conf.setdefault("ios", {})
    ios["identifier"] = new
    mygo_path.write_text(json.dumps(conf, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    n = 0
    for path in FILES:
        text = path.read_text(encoding="utf-8")
        if OLD not in text:
            print(f"{path.relative_to(ROOT)}: no {OLD}", file=sys.stderr)
            return 1
        path.write_text(text.replace(OLD, new), encoding="utf-8")
        n += 1
    print(f"bundle id {OLD} -> {new} ({n} files + mygo.json)")
    print(f"tunnel id {new}.tunnel")
    print(f"app group group.{new}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
