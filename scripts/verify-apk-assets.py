#!/usr/bin/env python3
# verify-apk-assets.py — in-APK integrity verification for the AltNative build.
#
# BismiLLAH Ar-Rahman Ar-Raheem.
#
# Re-hashes every entry of the APK's own assets/integrity-manifest.json
# against the APK's packaged asset bytes (zipfile, not the source tree — the
# APK that ships is the trust base). Prints ALL-VERIFIED on success, the
# failing entries otherwise, and exits non-zero on any mismatch.
#
# Usage: python3 scripts/verify-apk-assets.py path/to/app-release.apk

import hashlib
import json
import sys
import zipfile


def sha256_hex(data: bytes) -> str:
    digest = hashlib.sha256()
    for offset in range(0, len(data), 65536):
        digest.update(data[offset:offset + 65536])
    return digest.hexdigest()


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: verify-apk-assets.py <apk>", file=sys.stderr)
        return 2
    apk_path = sys.argv[1]

    with zipfile.ZipFile(apk_path) as apk:
        manifest_bytes = apk.read("assets/integrity-manifest.json")
        manifest = json.loads(manifest_bytes.decode("utf-8"))
        if manifest.get("format") != "imuslim-alt-android-assets-integrity":
            print(f"FAIL: manifest format {manifest.get('format')!r} is not recognized")
            return 1

        failures = []
        verified = 0
        for entry in manifest["entries"]:
            path = "assets/" + entry["path"]
            expected_sha = entry["sha256"].lower()
            expected_bytes = entry.get("bytes", -1)
            try:
                actual_bytes = apk.read(path)
            except KeyError:
                failures.append(f"{path}: MISSING from the APK")
                continue
            measured = sha256_hex(actual_bytes)
            if expected_bytes >= 0 and len(actual_bytes) != expected_bytes:
                failures.append(
                    f"{path}: size {len(actual_bytes)} != manifest {expected_bytes}"
                )
            elif measured != expected_sha:
                failures.append(
                    f"{path}: sha256 {measured} != manifest {expected_sha}"
                )
            else:
                verified += 1
                print(f"  ok  {path}  {len(actual_bytes)} bytes  {measured}")

    print(f"entries verified: {verified}, failures: {len(failures)}")
    if failures:
        for failure in failures:
            print(f"FAIL: {failure}")
        print("INTEGRITY-FAILED")
        return 1
    print("ALL-VERIFIED")
    return 0


if __name__ == "__main__":
    sys.exit(main())
