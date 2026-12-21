# Xray for KOReader on Kindle

Browse OPDS catalogs over **VLESS** or **Hysteria 2** directly from your Kindle. The installation ZIP includes [Xray-core v26.11.9](https://github.com/XTLS/Xray-core/releases/tag/v26.11.9). You need Wi-Fi and a working profile link from a server you run or trust. Your computer can stay offline while you read.

## Compatibility

- The package targets jailbroken Kindle Paperwhite devices running the `kindlehf` build of KOReader. It includes a single statically linked 32-bit ARMv7 Linux executable. Older ARMv5 devices, devices without ARM32 support, Android and desktop systems are outside its scope.
- HTTPS requires a KOReader build with [HTTP CONNECT support](https://github.com/koreader/koreader-base/pull/2608). The tests check the networking modules against the December 19, 2026 nightly build, `v2026.07.2-432-gabc1062`. HTTPS may fail on older builds.
- Hysteria 2 requires access to the server’s UDP port. For VLESS with TLS or REALITY, check the date and time on your Kindle.
- The [automated tests](docs/development.md) run the packaged ARMv7 client under QEMU. Testing on a physical Kindle is still pending.

## Installation

1. Download **[koreader-xray-kindle-armv7.zip](https://github.com/wellWINeo/koreader-xray/releases/latest/download/koreader-xray-kindle-armv7.zip)** from the [latest release](https://github.com/wellWINeo/koreader-xray/releases/latest). GitHub’s source archives omit the Xray executable. Download the matching `.sha256` file for an optional integrity check. To verify the ZIP on a Mac, run `shasum -a 256 -c koreader-xray-kindle-armv7.zip.sha256` in the folder containing both files.
2. Exit KOReader from its menu, connect the Kindle over USB and unzip the archive on your computer. On a Mac, you can use OpenMTP for Kindles that use MTP.
3. Open the existing `koreader` folder on your Kindle. Copy `xray.koplugin` from the archive into `plugins/` and `xray` into `settings/`. **Keep the existing `koreader`, `plugins` and `settings` folders and their contents.** For an upgrade, replace only `plugins/xray.koplugin`.
4. Create a plain UTF-8 text file called `profiles.txt` on your computer. Paste one complete `vless://`, `hy2://` or `hysteria2://` link per line. Copy the file to the Kindle next to `profiles.example.txt`. See the [profile reference](docs/profiles.md) for examples and supported options.
5. Disconnect USB, start KOReader and enable Wi-Fi as usual. The plugin leaves airplane mode, Wi-Fi settings and Kindle firmware updates unchanged.

### Files on the Kindle

```text
koreader/
├── plugins/xray.koplugin/
│   ├── main.lua
│   ├── _meta.lua
│   ├── xray_profiles.lua
│   ├── xray_runtime.lua
│   ├── bin/xray
│   ├── LICENSE-Xray.txt
│   └── NOTICE.md
└── settings/xray/
    ├── profiles.example.txt
    └── profiles.txt            ← create this file with your own links
```

## Connect and test

Open **Tools → Xray → Profile**, choose a profile by line number and tap **Connect**. The first valid profile is selected by default. After editing the file, tap **Reload profiles**. Disconnect before switching servers.

**Local proxy started** means Xray is listening on the Kindle. It connects to the remote server on the first request. To test the connection, open an HTTPS OPDS catalog, refresh the list and download a book. **Status** shows whether the local process is running and reports any problems with the profile file.

Xray starts only when you tap **Connect**. The plugin temporarily sets KOReader’s HTTP proxy to `http://127.0.0.1:17890` and preserves the settings saved on disk. When you tap **Disconnect**, exit KOReader or put the Kindle to sleep, the plugin stops Xray and restores the previous proxy unless you changed it manually. Reconnect after waking the Kindle.

## Traffic and privacy

The plugin handles KOReader requests that use the LuaSocket or LuaSec proxy setting. Kindle system services, other apps, direct sockets and separate networking libraries can bypass it. System routing, firewall rules and DNS stay unchanged. **The plugin does not block Kindle firmware updates.**

If Xray exits unexpectedly, the plugin restores the previous proxy at the next status check, normally within 10 seconds while the interface is active. If you had no proxy configured, requests can go directly over the network again.

**`profiles.txt` stores credentials in plain text.** Keep the file and its backups private. The menu identifies profiles by line number and protocol. The plugin sends the configuration to Xray over standard input and disables Xray logging. Other processes on the Kindle can use the loopback proxy without authentication. Keep keys, screenshots containing credentials and the profile file out of bug reports.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| Xray is missing from the menu | Check for `koreader/plugins/xray.koplugin/main.lua`, check the plugin manager and restart KOReader. |
| A profile is missing | Open **Status**, check the line number and review the [supported options](docs/profiles.md). Check that the filename is exactly `profiles.txt`. |
| Xray fails to start | Check that `bin/xray` exists and matches the device architecture. KOReader needs access to `/proc/net/tcp` and the child process’s file descriptors to verify the listener. If the executable bit was lost during transfer, Xray needs about 35 MB of free space in `/var/tmp` for a temporary copy. |
| Port 17890 is busy | Stop the other proxy instance. The plugin only stops its own child process. |
| Xray is running but the catalog won’t open | Check Wi-Fi, the server, the profile link, UDP access for Hysteria 2, the device clock and HTTP CONNECT support in KOReader. Keep certificate verification enabled. |
| The connection broke after changing KOReader’s HTTP proxy | Disconnect Xray and reconnect. KOReader’s network menu shows saved settings and can override the temporary proxy. |

## Uninstall

Disconnect Xray, exit KOReader and delete `koreader/plugins/xray.koplugin`. Keep `koreader/settings/xray` for a future installation or delete it to remove the stored credentials. Books and other settings are unaffected.

This independent implementation was inspired by [koreader-tailscale](https://github.com/TimmyKug/koreader-tailscale).

[Build and test guide](docs/development.md) · [Xray license and source](NOTICE.md)
