# Building and testing

## Build the Kindle ZIP

Install Python 3.9 or later and curl. Run these commands from the repository root.

```sh
python3 scripts/package.py
python3 scripts/package.py --verify dist/koreader-xray-kindle-armv7.zip
(cd dist && shasum -a 256 -c koreader-xray-kindle-armv7.zip.sha256)
```

The build script downloads [Xray-linux-arm32-v7a.zip](https://github.com/XTLS/Xray-core/releases/tag/v26.11.9) into `.cache` and checks its SHA-256 digest against the pinned value. It packages only explicitly listed files. Verification checks the archive layout, CRCs, executable checksum, ELF format, architecture, execute permissions and Lua module contents. This configuration uses neither `geoip.dat` nor `geosite.dat`.

When upgrading Xray, update the version, all pinned checksums and [NOTICE.md](../NOTICE.md). Check the configuration schema for both protocols.

## Run the tests

On Ubuntu 24.04, start with the standard build tools, Python 3, OpenSSL, Git, curl and patch. Install the remaining dependencies and run the test suite from the repository root.

```sh
sudo apt-get install luajit libluajit-5.1-dev lua-filesystem lua-socket lua-dkjson libssl-dev pkg-config qemu-user
luajit tests/profiles.lua
luajit tests/ui.lua
python3 scripts/package.py
XRAY=$(python3 scripts/package.py --native linux-64)
luajit tests/configs.lua "$XRAY"
python3 scripts/test_stack.py
python3 tests/integration.py "$XRAY"
python3 tests/integration.py "$XRAY" --arm
```

### Test coverage

- **Profiles and menus.** The profile tests cover link parsing, decoding, transport settings, invalid input and credential redaction. The menu tests use mock widgets to check English labels, proxy restoration, book switching and unexpected Xray exits.
- **Xray configuration.** `tests/configs.lua` submits every example in the [profile reference](profiles.md) and additional variants to `xray run -test`. A valid configuration can still be incompatible with a particular server.
- **KOReader networking.** `scripts/test_stack.py` reproduces the HTTP modules from [koreader-base](https://github.com/koreader/koreader-base/tree/7500d3034f3c248cd9adf21fdf3bc969c507d211), builds a test copy of LuaSec and verifies the hashes of the Lua modules and [OPDS client](https://github.com/koreader/koreader/blob/abc1062bdfcee02b4faca73c91e1330d6ebc5b4e/plugins/opds.koplugin/opdsclient.lua). Only the setup step requires downloads.
- **End-to-end requests.** The integration test extracts the release ZIP into a temporary directory, generates a certificate and starts local servers. Only the test Xray server knows where to route `opds.invalid`. Each protocol routes to a different feed so the test detects a repeated or misrouted profile. For each protocol, the test sends OPDS and LuaSec requests, checks rejection of a mismatched hostname and verifies that the previous proxy is restored. It also covers a busy port, another process taking the port during startup on Linux and a missing executable bit. All keys are temporary. No live subscription is required.
- **ARMv7 emulation.** With `--arm`, QEMU runs the exact ARMv7 client from the installation ZIP. LuaJIT, the Linux kernel, the C modules and the test server run on the host. The display, filesystem, memory limits and power management still need testing on a physical Kindle.

## Architecture

`main.lua` updates `socket.http.PROXY` in memory. The reader and file manager share the same session. `xray_profiles.lua` converts each link into one Xray outbound. `xray_runtime.lua` starts a child process using KOReader’s `ffi/util` and `execl`. Xray reads its configuration from an anonymous temporary file through standard input. On Linux, the child requests termination if its parent dies. Before switching proxies, the plugin matches the listening socket in `/proc/net/tcp` to a file descriptor owned by the child. The plugin signals only its own child process and retries if it fails to stop. If KOReader crashes while copying a non-executable binary, an incomplete `/var/tmp/koreader-xray-XXXXXX` file may remain until the temporary filesystem is cleared.

## Releases

[GitHub Actions](../.github/workflows/ci.yml) tests branch pushes, pull requests and tags matching `v*`. Each successful run retains the ZIP and its SHA-256 checksum for seven days. On a tag push, a separate job publishes those same files to GitHub Releases. To release a new version, create a version tag on a tested commit and push it to `origin`. Release access follows the repository’s visibility.

## Manual Kindle checks

Record the current proxy settings and follow the [installation guide](../README.md#installation). For each profile, open a catalog and download a book. Switch books, put the device to sleep and confirm that the previous proxy is restored. Repeat after restarting KOReader. Keep credentials out of test reports.
