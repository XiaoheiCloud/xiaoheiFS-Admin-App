"""Promote an offline-signed CNB version without exposing the private keys to CI."""
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
import requests


def fetch(path, target, limit):
    with requests.get(path, stream=True, timeout=120) as response:
        response.raise_for_status()
        with target.open("wb") as out:
            for block in response.iter_content(1024 * 1024):
                if out.tell() + len(block) > limit:
                    raise ValueError("Unexpected release asset size")
                out.write(block)


def main():
    cfg = json.loads(Path("release/config.json").read_text())
    repo = cfg["repo"]
    version, code = re.search(r"^version: ([^+\s]+)\+(\d+)$", Path("pubspec.yaml").read_text(), re.M).groups()
    tag = "v" + version
    if os.environ["GITHUB_REPOSITORY"] != repo or os.environ["RELEASE_TAG"] != tag:
        raise ValueError("The selected tag does not match this app")
    base = f"https://cnb.cool/{repo}/-/releases/download/{tag}/"
    out = Path("build/public")
    out.mkdir(parents=True, exist_ok=True)
    for name in ["latest.json", "latest.json.sig"]:
        fetch(base + name, out / name, 131072)
    data = (out / "latest.json").read_bytes()
    key = Ed25519PublicKey.from_public_bytes(base64.b64decode(cfg["publicKey"]))
    key.verify(base64.b64decode((out / "latest.json.sig").read_bytes()), data)
    m = json.loads(data)
    expected = dict(app=cfg["app"], channel="beta" if "-beta." in version else "release",
                    version=version, versionCode=int(code), minVersionCode=cfg["minimum"])
    if any(m[k] != v for k, v in expected.items()) or not 0 < m["size"] <= 536870912:
        raise ValueError("Signed version does not match checked-out tag")
    apk = out / f"{cfg['app']}-{tag}-arm64.apk"
    fetch(base + apk.name, apk, m["size"])
    sha = hashlib.sha256(apk.read_bytes()).hexdigest()
    if apk.stat().st_size != m["size"] or sha != m["sha256"]:
        raise ValueError("Invalid APK digest")
    signer = Path(os.environ["ANDROID_HOME"]) / "build-tools" / "36.0.0" / "apksigner"
    cert = subprocess.check_output([signer, "verify", "--print-certs", apk], text=True)
    if f"certificate SHA-256 digest: {cfg['certificateSha256']}" not in cert:
        raise ValueError("Unknown APK signer")
    (out / "SHA256SUMS.txt").write_text(f"{sha}  {apk.name}\n")
    print("Verified", apk.name, sha)


if __name__ == "__main__":
    main()
