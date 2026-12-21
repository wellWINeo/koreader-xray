"""Reproduce the KOReader Lua modules used in the network integration test."""
from pathlib import Path
import shlex
import shutil
import sys
import subprocess
import tarfile
import tempfile

from package import CACHE, fetch, sha

OUTPUT = CACHE / "koreader"
BASE = "7500d3034f3c248cd9adf21fdf3bc969c507d211"
FRONTEND = "abc1062bdfcee02b4faca73c91e1330d6ebc5b4e"


def unpack(repo, rev, digest, dest, files):
    url = f"https://codeload.github.com/{repo}/tar.gz/{rev}"
    src = fetch(url, CACHE / f"{rev}.tar.gz", digest)
    with tarfile.open(src) as archive:
        for name in files:
            path = dest / name
            path.parent.mkdir(parents=True, exist_ok=True)
            data = archive.extractfile(f"{repo.split('/')[-1]}-{rev}/{name}").read()
            path.write_bytes(data)


def prepare(work):
    patches = {
        "luasocket": ["http_headers_callback", "https_proxy"],
        "luasec": ["ca_bundle", "check_hostname", "default_verify", "https_proxy"],
    }
    names = [f"thirdparty/{lib}/{p}.patch" for lib, group in patches.items() for p in group]
    unpack("koreader/koreader-base", BASE,
           "f3fbea6adbfc3674efcb5b023eb55fdbca7555a2d349d32ff303967b7798644b",
           work, names + ["ffi/util.lua", "ffi/posix.lua", "ffi/posix_h.lua"])
    unpack("lunarmodules/luasocket", "a3bcaed18cb6d69e6e2ae711c93dbe99c7a220bb",
           "000f740ccc257a2307e0d6d9f12d9280adfd58a7dbcc34b396ea4812ace61f6f",
           work, [f"src/{name}.lua" for name in ("http", "url", "headers", "ltn12", "socket", "mime")])
    native_sources = ["options", "x509", "context", "ssl", "config", "ec",
                      "luasocket/buffer", "luasocket/io", "luasocket/timeout", "luasocket/usocket"]
    native_headers = ["compat", "options", "x509", "context", "ssl", "ec", "luasocket/socket",
                      "luasocket/buffer", "luasocket/io", "luasocket/timeout", "luasocket/usocket"]
    unpack("lunarmodules/luasec", "bf4770833c0f1b3a45f116f2f29168d67d0ce7a0",
           "fed6844d9a939a0fb0f8198166674c5705dec949c4f67dc015e7986d90528f11",
           work, ["src/https.lua", "src/ssl.lua"] + [f"src/{name}.c" for name in native_sources]
           + [f"src/{name}.h" for name in native_headers])
    # KOReader's LuaSec calls sethost(), missing from the distro's older C module.
    OUTPUT.mkdir(exist_ok=True, parents=True)
    flags = subprocess.check_output(["pkg-config", "--cflags", "--libs", "luajit", "openssl"], text=True)
    shared = ["-bundle", "-undefined", "dynamic_lookup"] if sys.platform == "darwin" else ["-shared"]
    subprocess.run(["cc", "-O2", "-fPIC", "-Wno-deprecated-declarations", "-DWITH_LUASOCKET",
                    "-I.", *shared, "-o", str(OUTPUT / "ssl.so"), *[n + ".c" for n in native_sources],
                    *shlex.split(flags)], cwd=work / "src", check=True)
    for lib, group in patches.items():
        for name in group:
            with (work / f"thirdparty/{lib}/{name}.patch").open("rb") as patch:
                subprocess.run(["patch", "-s", "-p1"], cwd=work, stdin=patch, check=True)
    for name in ("socket/http", "socket/url", "socket/headers", "ltn12", "socket", "mime", "ssl/https", "ssl"):
        path = OUTPUT / (name + ".lua")
        path.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(work / "src" / path.name, path)
    shutil.copytree(work / "ffi", OUTPUT / "ffi", dirs_exist_ok=True)
    # SHA-256 from the installed kindlehf Nightly, 2026-12-19.
    for name, digest in {
        "socket/http.lua": "f1c296f7bf1b0aeb3625a948b9106eff969a5c7c1edbfa7215cbafaad7190f75",
        "ssl/https.lua": "d750315c21f323cca6472487dab75085ed08160481b2a0bde27f525e6ec62a71",
        "ssl.lua": "f0c1c66430d5df1845e3678b3b8444db23b59f37e42f59588f3981db76da5d4a",
    }.items():
        if sha((OUTPUT / name).read_bytes()) != digest:
            raise ValueError(f"{name} differs from KOReader Nightly")
    fetch(f"https://raw.githubusercontent.com/koreader/koreader/{FRONTEND}/plugins/opds.koplugin/opdsclient.lua",
          OUTPUT / "opdsclient.lua", "3b4cc1a11abce697592e680b2d5358e82b2ccae0ef91a6ff64c5fff5f14b978c")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as work:
        prepare(Path(work))
    print("OK: KOReader HTTP, HTTPS, TLS and OPDS client matched the pinned Nightly")
