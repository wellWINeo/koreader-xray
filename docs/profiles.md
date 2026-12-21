# Xray profiles in KOReader

Create `settings/xray/profiles.txt` in the KOReader data directory. If the file is missing, **Tools → Xray → Status** shows the expected path. Save the file as UTF-8. Keep each line within 16 KiB, including spaces. The initial UTF-8 BOM and line endings are excluded. Blank lines and lines starting with `#` are ignored.

The menu identifies each profile by its line number and protocol. The plugin ignores any label after `#` at the end of a link. If a line is skipped, check its parameters against the tables below.

**Use links from a trusted source.** The file stores credentials in plain text. Keep it private and out of bug reports.

## Example links

These examples use fictional addresses, a sample UUID, a sample key and dummy passwords. Replace each entire link with one from your server.

```text
vless://00000000-0000-4000-8000-000000000001@vpn.example:443?security=reality&type=tcp&encryption=none&flow=xtls-rprx-vision&sni=front.example&fp=chrome&pbk=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa_-A&sid=1234&spx=%2F
vless://00000000-0000-4000-8000-000000000001@vpn.example:443?type=ws&security=tls&sni=edge.example&host=edge.example&path=%2Fsocket
hy2://demo%40pass@vpn.example/?sni=vpn.example
hysteria2://demo:password@[2001:db8::1]:8443/?sni=vpn.example&obfs=salamander&obfs-password=demo%26secret
```

Use an ASCII domain name, an IPv4 address or an IPv6 address in square brackets. Percent-encode special characters in passwords and parameter values. Use `%40` for `@`, `%26` for `&`, `%23` for `#`, `%20` for a space and `%25` for `%`. A plus sign stays a literal `+`. Parameter names are case-sensitive. The parser rejects duplicate, unknown and incompatible parameters.

## VLESS

Provide a standard hyphenated UUID, a server address, a port from 1 to 65535 and an explicit `security` value. You can set `encryption=none` or omit `encryption`. TLS or REALITY protects the connection in either case when selected through `security`.

**Setting `security=none` leaves the VLESS connection unprotected.** Reserve this option for local testing.

| Mode | Supported options |
| --- | --- |
| `security=tls` | `sni` defaults to the server address. You may also specify `fp`, a comma-separated `alpn` list and one certificate fingerprint in `pcs`. |
| `security=reality` | `pbk` is required in unpadded Base64URL. Optional parameters include `sni`, `fp` (defaults to `chrome`), `sid` (up to 8 bytes in hexadecimal) and `spx` (a path starting with `/`). Supported transports are TCP, gRPC and XHTTP. |
| `type=tcp` or `type=raw` | The default transport. With TLS or REALITY, `flow` can be `xtls-rprx-vision` or `xtls-rprx-vision-udp443`. |
| `type=ws` or `type=httpupgrade` | `host` and `path`. The path defaults to `/`. |
| `type=grpc` | `serviceName`, `authority` and either `mode=gun` or `mode=multi`. |
| `type=xhttp` | `host`, `path` and a `mode` of `auto`, `packet-up`, `stream-up` or `stream-one`. |

The parser rejects arbitrary JSON in `extra` or `fm`, custom TCP headers and other `encryption` values. If you specify `headerType`, use `none`. Xray performs the final validation, including support for the requested client fingerprint (`fp`).

## Hysteria 2

The `hy2://` and `hysteria2://` schemes are equivalent. Enter a password or a `username:password` pair before `@`. If the server requires no authentication, omit both the credentials and the `@`. The default port is 443. The server must be reachable over UDP.

| Parameter | Meaning |
| --- | --- |
| `sni` | TLS server name. Defaults to the address in the link. |
| `alpn` | Optional. The only supported value is `h3`. |
| `pinSHA256` | A single SHA-256 certificate fingerprint. |
| `obfs=salamander` | Enables Salamander obfuscation. Requires `obfs-password`. |

The plugin does not support port hopping, port ranges or lists, Gecko, Realm or ECH.

## Certificate verification

The parser rejects links that disable verification with `insecure=1` or `allowInsecure=true`. The values `0` and `false` are accepted.

If your server uses a self-signed certificate, obtain its SHA-256 fingerprint through a trusted channel. Enter 64 hexadecimal digits, either without separators or with a colon between every pair of bytes. Empty and malformed fingerprints are rejected. Use `pinSHA256` for Hysteria 2 or `pcs` for VLESS over TLS. Xray trusts the leaf certificate directly when its fingerprint matches. When the certificate changes, verify the new fingerprint and update your link.

## References

The link syntax follows the [XTLS VLESS proposal](https://github.com/XTLS/Xray-core/discussions/716) and the [Hysteria 2 URI specification](https://v2.hysteria.network/docs/developers/URI-Scheme/). The generated JSON targets [Xray-core v26.11.9](https://github.com/XTLS/Xray-core/tree/v26.11.9/infra/conf). See [Xray’s TLS implementation](https://github.com/XTLS/Xray-core/blob/v26.11.9/transport/internet/tls/config.go) for details on fingerprint verification.
