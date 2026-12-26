#!/usr/bin/env python3
"""Resolve stable npm package and verify its version-pinned Chromium artifact."""
import base64
import hashlib
import io
import json
import os
from pathlib import Path
import re
import tarfile
import urllib.request

NPM = "https://registry.npmjs.org/betterwright/latest"
GITHUB = "https://api.github.com/repos/BetterWright/betterwright/releases/tags/"
TARGET = Path(".generated")


def request(url):
    headers = {"User-Agent": "betterwright-docker-update", "Accept": "application/json"}
    return urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=90)


def json_url(url):
    with request(url) as response:
        return json.load(response)


def parse_manifest(source):
    version = re.search(r'BETTERWRIGHT_CHROMIUM_VERSION\s*=\s*"(\d+\.\d+\.\d+\.\d+)"', source)
    revision = re.search(r'betterchromium-\$\{BETTERWRIGHT_CHROMIUM_VERSION\}-(r\d+)', source)
    asset = re.search(r'"linux-x64"\s*:\s*Object\.freeze\(\{\s*name\s*:\s*"(betterchromium-linux-x64\.zip)"\s*,\s*sha256\s*:\s*"([0-9a-f]{64})"', source)
    if not version or not revision or not asset:
        raise ValueError("Upstream browser manifest format changed; refusing to guess")
    return "betterchromium-" + version.group(1) + "-" + revision.group(1), asset.group(1), asset.group(2)


def main():
    stable = json_url(NPM)
    version = stable["version"]
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("npm latest is not a stable version")
    dist = stable["dist"]
    expected_url = "https://registry.npmjs.org/betterwright/-/betterwright-" + version + ".tgz"
    if dist["tarball"] != expected_url or not dist["integrity"].startswith("sha512-"):
        raise ValueError("Unexpected npm tarball metadata")
    with request(expected_url) as response:
        content = response.read(64 * 1024 * 1024 + 1)
    if len(content) > 64 * 1024 * 1024:
        raise ValueError("Unexpectedly large npm tarball")
    actual = "sha512-" + base64.b64encode(hashlib.sha512(content).digest()).decode()
    if actual != dist["integrity"]:
        raise ValueError("npm SHA512 integrity mismatch")
    with tarfile.open(fileobj=io.BytesIO(content), mode="r:gz") as archive:
        manifest = archive.extractfile("package/dist/src/chromium-fork.js").read().decode()
    tag, asset_name, checksum = parse_manifest(manifest)
    release = json_url(GITHUB + tag)
    if release["tag_name"] != tag or release["draft"] or release["prerelease"]:
        raise ValueError("Pinned BetterChromium release is not a stable published release")
    matching = [a for a in release["assets"] if a["name"] == asset_name]
    if len(matching) != 1 or matching[0].get("digest") != "sha256:" + checksum:
        raise ValueError("BetterChromium GitHub asset digest mismatches npm manifest")
    key = hashlib.sha256(json.dumps([version, dist["integrity"], tag, checksum], separators=(",", ":")).encode()).hexdigest()
    result = {"version": version, "chromium_tag": tag, "chromium_sha": checksum, "upstream_key": key}
    TARGET.mkdir(exist_ok=True)
    (TARGET / "betterwright.tgz").write_bytes(content)
    (TARGET / "upstream.json").write_text(json.dumps(result, indent=2) + "\n")
    print(json.dumps(result, indent=2))
    if os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a") as out:
            for field, value in result.items():
                out.write(field + "=" + value + "\n")


if __name__ == "__main__":
    main()
