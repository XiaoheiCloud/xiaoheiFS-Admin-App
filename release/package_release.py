"""Sign an Android APK and produce a detached signature over the exact update manifest."""
import base64
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey


def run(*cmd):
    return subprocess.check_output(cmd, text=True)


def main():
    cfg = json.loads(Path("release/config.json").read_text())
    repo = cfg["repo"]
    if os.environ.get("GITHUB_REPOSITORY", repo) != repo:
        raise ValueError("Configure repository and rotate keys before releasing a fork")
    version, code = re.search(r"^version: ([^+\s]+)\+(\d+)$", Path("pubspec.yaml").read_text(), re.M).groups()
    tag = os.environ["RELEASE_TAG"]
    channel = "beta" if "-" in version else "release"
    if tag != "v" + version or not re.fullmatch(r"v\d+\.\d+\.\d+(-beta\.\d+)?", tag):
        raise ValueError("Expected v<pubspec version> or v<pubspec version>-beta.N")
    if not 0 <= cfg["minimum"] <= int(code):
        raise ValueError("Invalid minimum supported build number")
    key = Ed25519PrivateKey.from_private_bytes(base64.b64decode(os.environ["APP_SIGNING_KEY"], validate=True))
    if base64.b64encode(key.public_key().public_bytes_raw()).decode() != cfg["publicKey"]:
        raise ValueError("Manifest key does not match the pinned public key")
    source = Path("lib/main.dart").read_text()
    if not all(value in source for value in (cfg["publicKey"], cfg["app"], repo)):
        raise ValueError("App feed configuration differs from release configuration")
    notes = Path("release/notes.md").read_text().strip()
    if len(notes.encode()) > 65536:
        raise ValueError("Release notes are too long")
    tools = Path(os.environ["ANDROID_HOME"]) / "build-tools" / "36.0.0"
    apk = Path("build/app/outputs/flutter-apk/app-release.apk")
    meta = run(tools / "aapt", "dump", "badging", apk).splitlines()[0]
    for attr, expected in (("name", cfg["package"]), ("versionCode", code), ("versionName", version)):
        if f"{attr}='{expected}'" not in meta:
            raise ValueError("Unexpected APK " + attr)
    out = Path("build/public")
    out.mkdir(parents=True, exist_ok=True)
    target = out / f"{cfg['app']}-{tag}-arm64.apk"
    signer = tools / "apksigner"
    with tempfile.TemporaryDirectory() as tmp:
        ks = Path(tmp) / "app.p12"
        ks.write_bytes(base64.b64decode(os.environ["ANDROID_KEYSTORE_BASE64"], validate=True))
        run(signer, "sign", "--ks", ks, "--ks-key-alias", "release",
            "--ks-pass", "env:ANDROID_KEYSTORE_PASSWORD", "--v4-signing-enabled", "false",
            "--out", target, apk)
    cert = run(signer, "verify", "--print-certs", target)
    if f"certificate SHA-256 digest: {cfg['certificateSha256']}" not in cert:
        raise ValueError("Unexpected APK signing certificate")
    sha = hashlib.sha256(target.read_bytes()).hexdigest()
    downloads = [
        dict(name="CNB", url=f"https://cnb.cool/{repo}/-/releases/download/{tag}/{target.name}"),
        dict(name="GitHub", url=f"https://github.com/{repo}/releases/download/{tag}/{target.name}"),
    ]
    manifest = dict(app=cfg["app"], channel=channel, version=version, versionCode=int(code),
                    minVersionCode=cfg["minimum"], publishedAt=dt.datetime.now(dt.timezone.utc).isoformat(),
                    changelog=notes, size=target.stat().st_size, sha256=sha, downloads=downloads)
    data = json.dumps(manifest, ensure_ascii=False, separators=(",", ":")).encode()
    sig = key.sign(data)
    key.public_key().verify(sig, data)
    (out / "latest.json").write_bytes(data)
    (out / "latest.json.sig").write_bytes(base64.b64encode(sig))
    (out / "SHA256SUMS.txt").write_text(f"{sha}  {target.name}\n")
    print(cfg["app"], tag, code, sha)


if __name__ == "__main__":
    main()
