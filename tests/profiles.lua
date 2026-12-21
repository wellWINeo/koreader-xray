-- Run from the repository root with luajit tests/profiles.lua
package.path = "./xray.koplugin/?.lua;" .. package.path
local profiles = require("xray_profiles")
local uuid = "00000000-0000-4000-8000-000000000001"
local base = "vless://" .. uuid .. "@vpn.example:8443?"
local pbk = string.rep("a", 40) .. "_-A"
local pin = string.rep("1f", 32)
local count = 0

local function parse(uri)
    local result, err = profiles.parse(uri)
    assert(result, err)
    assert(err == nil and result.tag == nil)
    count = count + 1
    return result
end

local function reject(uri, reason)
    local result, err = profiles.parse(uri)
    assert(result == nil and type(err) == "string" and #err > 0, "Unexpected acceptance at test " .. (count + 1))
    assert(not err:find(uuid, 1, true) and not err:find("SECRET", 1, true) and not err:find(pbk, 1, true))
    assert(not reason or err:find(reason, 1, true), err)
    count = count + 1
end

local v = parse(base .. "security=none&type=tcp&encryption=none&headerType=none#Test")
assert(v.protocol == "vless" and v.settings.id == uuid and v.settings.encryption == "none")
assert(v.settings.address == "vpn.example" and v.settings.port == 8443)
assert(v.streamSettings.security == "none" and v.streamSettings.network == "raw")
assert(v.streamSettings.tlsSettings == nil and v.settings.flow == nil)

local r = parse(base .. "security=reality&type=raw&flow=xtls-rprx-vision&sni=front.example&pbk=" .. pbk
    .. "&fp=firefox&sid=a01F&spx=%2Fa%3Fx%3D%252F%26z%3D2#Display label")
local rs = r.streamSettings.realitySettings
assert(r.settings.flow == "xtls-rprx-vision" and rs.fingerprint == "firefox")
assert(rs.serverName == "front.example" and rs.shortId == "a01F" and rs.password == pbk)
assert(rs.spiderX == "/a?x=%2F&z=2")

local w = parse(base .. "security=tls&type=ws&host=edge.example&path=%2Fsocket%3Fed%3D2048&alpn=h2%2Chttp%2F1.1&fp=chrome&allowInsecure=0")
local ws, tls = w.streamSettings.wsSettings, w.streamSettings.tlsSettings
assert(ws.path == "/socket?ed=2048" and ws.host == "edge.example")
assert(tls.serverName == "vpn.example" and tls.fingerprint == "chrome" and not tls.allowInsecure)
assert(#tls.alpn == 2 and tls.alpn[1] == "h2" and tls.alpn[2] == "http/1.1")
assert(not parse(base .. "security=tls&sni=localhost").streamSettings.tlsSettings.fingerprint)
assert(parse(base .. "security=tls&type=httpupgrade&pcs=" .. pin).streamSettings.tlsSettings.pinnedPeerCertSha256 == pin)
assert(parse(base .. "security=tls&type=httpupgrade").streamSettings.httpupgradeSettings.path == "/")
local grpc = parse(base .. "security=reality&pbk=" .. pbk .. "&type=grpc&serviceName=a%2Fb&authority=front.example&mode=multi").streamSettings
assert(grpc.grpcSettings.serviceName == "a/b" and grpc.grpcSettings.multiMode == true)
assert(grpc.grpcSettings.authority == "front.example" and grpc.realitySettings.fingerprint == "chrome")
assert(grpc.realitySettings.shortId == "" and grpc.realitySettings.spiderX == "/")
assert(parse(base .. "security=tls&type=grpc").streamSettings.grpcSettings.multiMode == false)
assert(parse(base .. "security=tls&type=xhttp&mode=stream-one").streamSettings.xhttpSettings.mode == "stream-one")

local h = parse("  Hy2://user:p%40ss+%2B%2F%23%25%3F%3D%26@[2001:db8::1]/?sni=host.example&insecure=0#Name ⭐  \n")
assert(h.protocol == "hysteria" and h.settings.version == 2 and h.settings.port == 443)
assert(h.settings.address == "2001:db8::1" and h.settings.auth == nil)
local hs = h.streamSettings
assert(hs.network == "hysteria" and hs.security == "tls" and hs.hysteriaSettings.version == 2)
assert(hs.hysteriaSettings.auth == "user:p@ss++/#%?=&" and hs.tlsSettings.serverName == "host.example")
assert(hs.tlsSettings.alpn[1] == "h3" and not hs.tlsSettings.allowInsecure)
local obfs = parse("hysteria2://pass@127.0.0.1:50000?obfs=salamander&obfs-password=a%26b%3Dc&alpn=h3&pinSHA256=" .. string.rep("1f:", 31) .. "1f")
assert(obfs.settings.port == 50000 and obfs.streamSettings.tlsSettings.pinnedPeerCertSha256 == pin)
assert(obfs.streamSettings.finalmask.udp[1].type == "salamander")
assert(obfs.streamSettings.finalmask.udp[1].settings.password == "a&b=c")
assert(parse("hy2://localhost").streamSettings.hysteriaSettings.auth == "")
assert(parse("hy2://[::ffff:192.0.2.1]:1/").settings.address == "::ffff:192.0.2.1")
assert(parse("hy2://[::1]:65535").settings.port == 65535)

-- Explicit pins must never be treated as missing or silently reformatted.
for _, invalid in ipairs({ "", "a:" .. pin:sub(2), ":" .. pin, pin .. ":", pin:sub(1, 2) .. "::" .. pin:sub(3),
                            string.rep("1f:", 30) .. "1f1f", pin:sub(1, 63), pin .. "00" }) do
    reject(base .. "security=tls&pcs=" .. invalid)
    reject("hy2://vpn.example?pinSHA256=" .. invalid)
end
local separated = string.rep("1f:", 31) .. "1f"
assert(parse(base .. "security=tls&pcs=" .. separated).streamSettings.tlsSettings.pinnedPeerCertSha256 == pin)
reject("hy2://vpn.example?alpn=")
reject("hy2://vpn.example?obfs=salamander&obfs-password=")
reject(base .. "security=tls&headerType=")
reject(base .. "security=tls&encryption=")
reject(nil)
reject({})
reject("hy2://" .. string.rep("a", 16384))
for _, uri in ipairs({
    "", "https://example.com", "hy2://", "hy2://SECRET@", "hy2://@example.org",
    "hy2://SECRET@@example.org", "hy2://SECRET@a b", "hy2://SECRET@a/b", "hy2://a\nhy2://b",
    "hy2://SECRET@a:", "hy2://a:0", "hy2://a:65536", "hy2://a:-1", "hy2://a:abc",
    "hy2://a:1,2", "hy2://a:100-200", "hy2://a..b", "hy2://.b", "hy2://a.-b",
    "hy2://999.0.0.1", "hy2://::1", "hy2://[1::2::3]", "hy2://[:::]", "hy2://[ab:cd]",
    "hy2://[11111::a]", "hy2://[::ffff:256.0.0.1]", "hy2://[::1]443", "hy2://[::1]:",
    "hy2://SECRET%@test", "hy2://SECRET%0G@test", "hy2://SECRET%00@test",
    "hy2://test?sni=foo%0Abar", "hy2://test?sni=a&%73ni=b", "hy2://test?sni", "hy2://test?=a",
    "hy2://test?SECRET=foo", "hy2://test?alpn=http%2F1.1", "hy2://test?obfs=gecko",
    "hy2://test?obfs=salamander", "hy2://test?obfs-password=SECRET", "hy2://test?pinSHA256=SECRET",
    "hy2://test?ech=SECRET", "hy2://test?security=none", "hy2://test?insecure=true",
    "vless://SECRET@test:443?security=none", "vless://" .. uuid .. "@test?security=tls",
}) do reject(uri) end

for _, params in ipairs({
    "", "security=", "security=xtls", "security=tls&security=none", "security=tls&encryption=SECRET",
    "security=tls&type=kcp", "security=tls&flow=SECRET", "security=none&flow=xtls-rprx-vision",
    "security=tls&type=ws&flow=xtls-rprx-vision", "security=tls&type=ws&path=SECRET",
    "security=tls&type=grpc&mode=guna", "security=tls&type=xhttp&extra=SECRET",
    "security=tls&headerType=http", "security=tls&fp=unsafe", "security=tls&alpn=h2%2C",
    "security=tls&pcs=SECRET", "security=tls&allowInsecure=true", "security=none&sni=SECRET",
    "security=reality", "security=reality&pbk=SECRET", "security=reality&pbk=" .. pbk .. "&sid=abc",
    "security=reality&pbk=" .. pbk .. "&sid=gg", "security=reality&pbk=" .. pbk .. "&spx=SECRET",
    "security=reality&pbk=" .. pbk .. "&type=ws", "security=tls&pbk=" .. pbk,
}) do reject(base .. params) end
reject("hy2://SECRET@test?insecure=1", "TLS verification")
reject("hy2://SECRET@test:443,444", "Port hopping")
print("OK: " .. count .. " profile URI cases")
