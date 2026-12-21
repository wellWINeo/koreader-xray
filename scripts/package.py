"""Build a Kindle installation ZIP exclusively from allowlisted files."""
import argparse
import hashlib
from pathlib import Path
import stat
import subprocess
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

ROOT = Path(__file__).resolve().parents[1]
CACHE = ROOT / ".cache"
DIST = ROOT / "dist"
TAG = "v26.11.9"
TARGETS = {
    "linux-arm32-v7a": "19c51e08a6562705fb1cb032a84fd87df21d7e27b194f035be7e754dbe3a97b3",
    "linux-64": "b651f7e1d9966ee2c1b1ee1bf8b52c72771824d3065dce96bbc8bcc19ed95f82",
    "macos-arm64-v8a": "233f0c66681cd0726f81a6b2b6ed6a5710869e312047b522e46ed53035bebd26",
}
ARM_HASH = "71ee3e29e884f7ed4bce2c1b28851db2bcf38306addc72edfbb8ec02e203caea"
LICENSE_HASH = "1f256ecad192880510e84ad60474eab7589218784b9a50bc7ceee34c2b91f1d5"
PLUGIN = "koreader/plugins/xray.koplugin/"
BINARY = PLUGIN + "bin/xray"
LICENSE = PLUGIN + "LICENSE-Xray.txt"
MODULES = ("main.lua", "_meta.lua", "xray_profiles.lua", "xray_runtime.lua")


def source_files():
    files = {PLUGIN + name: ROOT / "xray.koplugin" / name for name in MODULES}
    files[PLUGIN + "NOTICE.md"] = ROOT / "NOTICE.md"
    files["koreader/settings/xray/profiles.example.txt"] = ROOT / "profiles.example.txt"
    return files


def sha(data):
    return hashlib.sha256(data).hexdigest()


def fetch(url, dest, digest):
    dest.parent.mkdir(parents=True, exist_ok=True)
    if not dest.exists():
        tmp = dest.with_suffix(".part")
        subprocess.run(["curl", "-q", "-fLsS", "--retry", "3", "--proto", "=https",
                        "--proto-redir", "=https", "-o", str(tmp), url], check=True)
        if sha(tmp.read_bytes()) != digest:
            raise ValueError(f"Unexpected download checksum for {dest.name}")
        tmp.replace(dest)
    if sha(dest.read_bytes()) != digest:
        raise ValueError(f"Invalid cached file {dest}")
    return dest


def upstream(target):
    name = f"Xray-{target}.zip"
    url = f"https://github.com/XTLS/Xray-core/releases/download/{TAG}/{name}"
    path = fetch(url, CACHE / TAG / name, TARGETS[target])
    with ZipFile(path) as archive:
        return archive.read("xray"), archive.read("LICENSE")


def native(target):
    path = CACHE / TAG / target / "xray"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(upstream(target)[0])
    path.chmod(0o755)
    return path


def verify(path):
    with ZipFile(path) as archive:
        sources = source_files()
        expected = set(sources) | {BINARY, LICENSE}
        if sorted(archive.namelist()) != sorted(expected) or archive.testzip() is not None:
            raise ValueError("Invalid archive layout or CRC")
        binary = archive.read(BINARY)
        if sha(binary) != ARM_HASH or binary[:6] != b"\x7fELF\x01\x01" or binary[18:20] != b"\x28\x00":
            raise ValueError("Expected the pinned Linux ARM32 executable")
        if not (archive.getinfo(BINARY).external_attr >> 16) & 0o111:
            raise ValueError("Missing executable bit")
        if sha(archive.read(LICENSE)) != LICENSE_HASH:
            raise ValueError("Unexpected Xray license")
        for name, source in sources.items():
            if archive.read(name) != source.read_bytes():
                raise ValueError(f"Unexpected content in {name}")


def build():
    binary, license_text = upstream("linux-arm32-v7a")
    files = {name: path.read_bytes() for name, path in source_files().items()}
    files[BINARY] = binary
    files[LICENSE] = license_text
    DIST.mkdir(exist_ok=True)
    path = DIST / "koreader-xray-kindle-armv7.zip"
    with ZipFile(path, "w") as archive:
        for name, data in sorted(files.items()):
            info = ZipInfo(name, (2026, 1, 1, 0, 0, 0))
            info.create_system = 3
            mode = 0o755 if name == BINARY else 0o644
            info.external_attr = (stat.S_IFREG | mode) << 16
            archive.writestr(info, data, compress_type=ZIP_DEFLATED, compresslevel=9)
    verify(path)
    line = f"{sha(path.read_bytes())}  {path.name}\n"
    path.with_suffix(".zip.sha256").write_text(line, encoding="ascii")
    print(line, end="")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--native", choices=TARGETS, help="Extract a pinned Xray binary for tests")
    parser.add_argument("--verify", type=Path, help="Verify an existing installation ZIP")
    args = parser.parse_args()
    if args.native:
        print(native(args.native))
    elif args.verify:
        verify(args.verify)
    else:
        build()
