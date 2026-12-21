-- Validate synthetic profiles with the release binary, without opening sockets.
-- Run from the repository root: luajit tests/configs.lua /absolute/path/to/xray
package.path = "./xray.koplugin/?.lua;" .. package.path
local json = require("dkjson")
local profiles = require("xray_profiles")
local xray = assert(arg[1], "Pass the path to the Xray binary.")
local outbounds = {}

local function add(uri)
    local outbound, err = profiles.parse(uri)
    assert(outbound, ("Fixture %d failed: %s"):format(#outbounds + 1, err or "unknown error"))
    outbounds[#outbounds + 1] = outbound
end

for line in io.lines("docs/profiles.md") do
    if line:match("^%w+://") then add(line) end
end
local examples = #outbounds
assert(examples >= 4, "Expected the documented example URIs.")

local vless = "vless://00000000-0000-4000-8000-000000000001@vpn.example:443?"
local reality = "security=reality&sni=front.example&pbk=" .. string.rep("a", 40) .. "_-A"
local pin = string.rep("ab", 32)
for _, security in ipairs({ "security=none", "security=tls", reality }) do
    add(vless .. security)
    add(vless .. security .. "&type=raw&headerType=none")
    add(vless .. security .. "&type=grpc&serviceName=example&mode=gun")
    add(vless .. security .. "&type=grpc&mode=multi&authority=front.example")
    for _, mode in ipairs({ "auto", "packet-up", "stream-up", "stream-one" }) do
        add(vless .. security .. "&type=xhttp&path=%2Fx&host=front.example&mode=" .. mode)
    end
    if security ~= reality then
        add(vless .. security .. "&type=ws&path=%2Fsocket%3Fed%3D2048")
        add(vless .. security .. "&type=httpupgrade&host=front.example&path=%2Fu")
    end
    if security ~= "security=none" then
        add(vless .. security .. "&type=tcp&flow=xtls-rprx-vision")
        add(vless .. security .. "&type=tcp&flow=xtls-rprx-vision-udp443")
    end
end
add(vless .. "security=tls&fp=firefox&alpn=h2%2Chttp%2F1.1&pcs=" .. pin)
add("hy2://vpn.example")
add("hy2://test@127.0.0.1:8443?sni=localhost&alpn=h3&insecure=0&pinSHA256=" .. pin)

-- Build one config to check every generated outbound in a single process.
-- Quoting protects both the binary path and any punctuation in public examples.
local function quote(s)
    return "'" .. s:gsub("'", "'\\''") .. "'"
end
local config = json.encode({ outbounds = outbounds })
local command = "printf '%s' " .. quote(config) .. " | " .. quote(xray) .. " run -test -format json -c stdin:"
local status = os.execute(command)
assert(status == 0 or status == true, "Xray rejected the generated configuration.")
print(("OK: %d Xray outbounds including %d documented examples"):format(#outbounds, examples))
