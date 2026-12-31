#!/usr/bin/env python3
"""Build the plugin ZIP and the index that ZenPM reads.

The version comes from kofreshrss.koplugin/_meta.lua. Upload the same ZIP to
the GitHub release v<version>, because versions.json holds its checksum.
"""
import hashlib
import json
import re
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# The folder and the ZenPM identifiers keep the first name, so installed copies still update.
PLUGIN = "kofreshrss.koplugin"
SOURCE = "https://github.com/xjrcode/ko-freshink"
RAW = "https://raw.githubusercontent.com/xjrcode/ko-freshink/main/"


def save(name, data):
    (ROOT / name).write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def main():
    version = re.search(r'version = "(\d+\.\d+\.\d+)"', (ROOT / PLUGIN / "_meta.lua").read_text(encoding="utf-8"))[1]
    archive = ROOT / "build" / f"{PLUGIN}.zip"
    archive.parent.mkdir(exist_ok=True)
    with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as target:
        for path in [*sorted((ROOT / PLUGIN).glob("*.lua")), ROOT / "LICENSE"]:
            # A fixed date gives the same ZIP for the same files.
            entry = zipfile.ZipInfo(f"{PLUGIN}/{path.name}", (2026, 1, 1, 0, 0, 0))
            entry.compress_type = zipfile.ZIP_DEFLATED
            entry.external_attr = 0o644 << 16
            target.writestr(entry, path.read_bytes())
    data = archive.read_bytes()

    save("manifest.json", {
        "schema_version": "1",
        "repo": {"id": "ko-freshrss", "name": "KO FreshInk", "url": RAW},
        "packages": [{
            "id": "kofreshrss",
            "name": "KO FreshInk",
            "version": version,
            "description": "Read FreshRSS articles offline and sync read and favorite states.",
            "author": "xjrcode",
            "category": "utility",
            "platforms": ["koreader"],
            "dependencies": [],
            "size": "",
            "source": SOURCE,
            "source_type": "release",
            "source_asset": archive.name,
            "plugin_module": PLUGIN.removesuffix(".koplugin"),
            "readme_url": RAW + "README.md",
            "versions_url": "versions.json",
        }],
    })

    index = ROOT / "versions.json"
    releases = json.loads(index.read_text(encoding="utf-8"))["releases"] if index.exists() else []
    tag = f"v{version}"
    releases = [release for release in releases if release["tag_name"] != tag]
    releases.insert(0, {"tag_name": tag, "name": f"KO FreshInk {version}", "prerelease": False, "assets": [{
        "name": archive.name,
        "size": len(data),
        "digest": "sha256:" + hashlib.sha256(data).hexdigest(),
        "url": f"{SOURCE}/releases/download/{tag}/{archive.name}",
    }]})
    save("versions.json", {"releases": releases})
    print(f"{archive.relative_to(ROOT)}  {tag}")


if __name__ == "__main__":
    main()
