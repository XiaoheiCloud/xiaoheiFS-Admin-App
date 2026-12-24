"""Publish the versioned APK first, then update the signed channel pointer."""
import base64
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
import requests


def gh(*args):
    subprocess.run(["gh", "release", *args], check=True)


def main():
    cfg = json.loads(Path("release/config.json").read_text())
    key = Ed25519PublicKey.from_public_bytes(base64.b64decode(cfg["publicKey"]))
    out = Path("build/public")
    data = (out / "latest.json").read_bytes()
    key.verify(base64.b64decode((out / "latest.json.sig").read_bytes()), data)
    m = json.loads(data)
    tag = os.environ["RELEASE_TAG"]
    channel = m["channel"]
    if cfg["app"] != m["app"] or cfg["repo"] != os.environ["GITHUB_REPOSITORY"] or tag != "v" + m["version"]:
        raise ValueError("Unexpected release target")
    beta = channel == "beta"
    apk = out / (cfg["app"] + "-" + tag + "-arm64.apk")
    if hashlib.sha256(apk.read_bytes()).hexdigest() != m["sha256"]:
        raise ValueError("APK hash mismatch")
    pointer = [out / "latest.json", out / "latest.json.sig"]
    assets = [apk, out / "SHA256SUMS.txt", *pointer]
    mirror = "--mirror" in sys.argv
    base = ("https://cnb.cool/" + cfg["repo"] + "/-/releases/download/" if mirror else
            "https://github.com/" + cfg["repo"] + "/releases/download/")
    latest = base + channel + "/latest.json"
    current = requests.get(latest, timeout=30)
    if current.status_code != 404:
        current.raise_for_status()
        previous_signature = requests.get(latest + ".sig", timeout=30)
        previous_signature.raise_for_status()
        key.verify(base64.b64decode(previous_signature.content), current.content)
        prior = current.json()
        if prior["app"] != cfg["app"] or prior["channel"] != channel:
            raise ValueError("Channel identity mismatch")
        if prior["versionCode"] > m["versionCode"] or (
            prior["versionCode"] == m["versionCode"] and prior["sha256"] != m["sha256"]
        ):
            raise ValueError("Bump versionCode before publishing a new build")
    notes = "release/notes.md"
    if mirror:
        from cnb import mirror as upload
        upload(tag, m["changelog"], beta, assets)
        upload(channel, m["changelog"], True, pointer)
        return
    # A failed mirror can be retried without replacing a published binary.
    if subprocess.run(["gh", "release", "view", tag], stdout=subprocess.DEVNULL).returncode:
        gh("create", tag, "--verify-tag", "--notes-file", notes, *(
            ["--prerelease"] if beta else []
        ), *assets)
    elif subprocess.check_output(["gh", "release", "view", tag, "--json", "isDraft", "--jq", ".isDraft"], text=True).strip() == "true":
        gh("upload", tag, "--clobber", *assets)
        gh("edit", tag, "--target", os.environ["GITHUB_SHA"], "--draft=false",
           "--prerelease=" + str(beta).lower())
    downloaded = requests.get(base + tag + "/" + apk.name, stream=True, timeout=120)
    downloaded.raise_for_status()
    digest = hashlib.sha256()
    for block in downloaded.iter_content(1024 * 1024):
        digest.update(block)
    if digest.hexdigest() != m["sha256"]:
        raise ValueError("Published package differs. Do not overwrite a versioned APK.")
    if subprocess.run(["gh", "release", "view", channel], stdout=subprocess.DEVNULL).returncode:
        gh("create", channel, "--target", os.environ["GITHUB_SHA"], "--prerelease",
           "--latest=false", "--title", channel + " update manifest", "--notes", "App 自动更新清单", *pointer)
    else:
        gh("upload", channel, "--clobber", *pointer)


if __name__ == "__main__":
    main()
