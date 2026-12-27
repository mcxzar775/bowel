#!/usr/bin/env python3
"""Codesign an unsigned Bowel IPA with a .p12 and two provisioning profiles.

Intended for GitHub Actions on macOS. The profiles must match the IPA's
bundle IDs (app and app.tunnel). 全能签 users do not need this: leave the
IOS_P12_* secrets unset and sign the unsigned IPA yourself.
"""
from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def run(cmd: list[str], **kw) -> subprocess.CompletedProcess:
    print("+", " ".join(cmd), flush=True)
    return subprocess.run(cmd, check=True, **kw)


def decode(b64: str, dest: Path) -> None:
    import base64

    dest.write_bytes(base64.b64decode(b64))


def identity_from_keychain() -> str:
    out = subprocess.check_output(
        ["security", "find-identity", "-v", "-p", "codesigning"],
        text=True,
    )
    for line in out.splitlines():
        if 'Apple Distribution:' in line or 'iPhone Distribution:' in line or 'iPhone Developer:' in line or 'Apple Development:' in line:
            start = line.find('"')
            end = line.rfind('"')
            if start >= 0 and end > start:
                return line[start + 1 : end]
    raise SystemExit("no Apple signing identity in the keychain:\n" + out)


def sign_bundle(path: Path, identity: str, entitlements: Path, profile: Path) -> None:
    embedded = path / "embedded.mobileprovision"
    shutil.copy2(profile, embedded)
    run(
        [
            "codesign",
            "--force",
            "--sign",
            identity,
            "--entitlements",
            str(entitlements),
            "--generate-entitlement-der",
            "--timestamp=none",
            str(path),
        ]
    )


def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument("--ipa", required=True)
    p.add_argument("--out", required=True)
    args = p.parse_args()

    p12 = os.environ.get("IOS_P12_BASE64", "").strip()
    password = os.environ.get("IOS_P12_PASSWORD", "")
    app_profile = os.environ.get("IOS_PROFILE_APP", "").strip()
    tunnel_profile = os.environ.get("IOS_PROFILE_TUNNEL", "").strip()
    if not p12 or not app_profile or not tunnel_profile:
        print("IOS_P12_BASE64 / IOS_PROFILE_APP / IOS_PROFILE_TUNNEL missing; skip signing", flush=True)
        return 0

    ipa = Path(args.ipa)
    out = Path(args.out)
    work = Path(tempfile.mkdtemp(prefix="ios-resign-"))
    try:
        cert = work / "cert.p12"
        app_prov = work / "app.mobileprovision"
        tun_prov = work / "tunnel.mobileprovision"
        decode(p12, cert)
        decode(app_profile, app_prov)
        decode(tunnel_profile, tun_prov)

        keychain = work / "signing.keychain-db"
        kc_pass = "bowel-ios-ci"
        run(["security", "create-keychain", "-p", kc_pass, str(keychain)])
        run(["security", "set-keychain-settings", "-lut", "21600", str(keychain)])
        run(["security", "unlock-keychain", "-p", kc_pass, str(keychain)])
        run(
            [
                "security",
                "import",
                str(cert),
                "-k",
                str(keychain),
                "-P",
                password,
                "-T",
                "/usr/bin/codesign",
                "-A",
            ]
        )
        run(
            [
                "security",
                "set-key-partition-list",
                "-S",
                "apple-tool:,apple:",
                "-s",
                "-k",
                kc_pass,
                str(keychain),
            ],
            stdout=subprocess.DEVNULL,
        )
        run(["security", "list-keychains", "-d", "user", "-s", str(keychain)])
        identity = identity_from_keychain()
        print("signing as", identity, flush=True)

        payload = work / "Payload"
        run(["unzip", "-q", str(ipa), "-d", str(work)])
        apps = list(payload.glob("*.app"))
        if len(apps) != 1:
            raise SystemExit(f"expected one Payload/*.app, got {apps}")
        app = apps[0]
        tunnel = app / "PlugIns" / "PacketTunnel.appex"
        if not tunnel.is_dir():
            raise SystemExit(f"missing {tunnel}")

        sign_bundle(tunnel, identity, Path("mobile/ios/PacketTunnel/PacketTunnel.entitlements"), tun_prov)
        sign_bundle(app, identity, Path("mobile/ios/Bowel.entitlements"), app_prov)
        run(["codesign", "--verify", "--deep", "--strict", str(app)])

        out.parent.mkdir(parents=True, exist_ok=True)
        if out.exists():
            out.unlink()
        run(["zip", "-qry", str(out.resolve()), "Payload"], cwd=work)
        print("signed", out, flush=True)
        return 0
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    raise SystemExit(main())
