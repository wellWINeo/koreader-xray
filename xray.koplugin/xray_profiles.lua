-- Parse a single share URI into an Xray-core outbound. No network or file I/O.
local profiles = { max_line_bytes = 16384 }

-- Only messages written here may cross the URI boundary. Never echo user input.
local function check(ok, message)
    if not ok then error({ message = message }, 0) end
end

local function decode(s)
    -- URI components, not form data: '+' is a literal plus.
    check(not s:gsub("%%%x%x", ""):find("%", 1, true), "Invalid percent escape.")
    s = s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)
    check(not s:find("%c"), "Control character in URI.")
    return s
end

local function query_params(query)
    local params = {}
    for pair in query:gmatch("[^&]+") do
        local key, value = pair:match("^([^=]+)=(.*)$")
        check(key, "Expected key=value in query.")
        key = decode(key)
        check(params[key] == nil, "Duplicate query parameter.")
        params[key] = decode(value)
    end
    return params
end

-- Consume supported parameters. Reject anything left over, including options
-- that are valid for some other protocol, security layer or transport.
local function take(params, key, default)
    local value = params[key]
    params[key] = nil
    if value == nil then return default end
    return value
end

local function ipv4(s)
    local count = 0
    for part in (s .. "."):gmatch("([^.]*)%.") do
        if not part:match("^%d+$") or #part > 3 or tonumber(part) > 255 or part:match("^0%d") then return false end
        count = count + 1
    end
    return count == 4
end

local function ipv6(s)
    if #s > 45 then return false end
    local suffix = s:match(":([%d.]+%.[%d.]+)$")
    if suffix then
        if not ipv4(suffix) then return false end
        s = s:sub(1, -#suffix - 1) .. "0:0"
    end
    if s:find("[^%x:]") or s:find(":::") or s:find("^:[^:]") or s:find("[^:]:$") then return false end
    local _, gaps = s:gsub("::", "")
    local count = 0
    for part in s:gmatch("[^:]+") do
        if #part > 4 then return false end
        count = count + 1
    end
    return (gaps == 1 and count < 8) or (gaps == 0 and count == 8)
end

local function valid_host(host)
    if host:find(":") then return ipv6(host) end
    if host:match("^[%d.]+$") then return ipv4(host) end
    host = host:gsub("%.$", "")
    if #host == 0 or #host > 253 then return false end
    for label in (host .. "."):gmatch("([^.]*)%.") do
        if #label > 63 or not label:match("^[%w%-]+$") or label:find("^%-") or label:find("%-$") then
            return false
        end
    end
    return true
end

local function endpoint(server, default_port)
    local host, tail
    if server:sub(1, 1) == "[" then
        host, tail = server:match("^%[([^%]]+)%](.*)$")
        check(host and ipv6(host), "Invalid IPv6 address.")
    else
        host, tail = server:match("^([^:]*)(.*)$")
        check(valid_host(host), "Invalid server address. Use brackets around IPv6.")
    end
    if tail == "" and default_port then return host, default_port end
    check(not tail:find("[,%-]"), "Port hopping is unsupported.")
    local port = tail:match("^:(%d+)$")
    check(port and #port <= 5 and tonumber(port) >= 1 and tonumber(port) <= 65535, "Expected a port from 1 to 65535.")
    return host, tonumber(port)
end

local function serverName(params, address)
    local server = take(params, "sni", address)
    check(valid_host(server), "Invalid server name (sni).")
    return server
end

local function tls(params, server, hy2)
    local pin = take(params, hy2 and "pinSHA256" or "pcs")
    if pin then
        local err = "Expected one SHA-256 certificate fingerprint in hex."
        if pin:find(":", 1, true) then
            check(#pin == 95, err)
            for byte in (pin .. ":"):gmatch("([^:]*):") do
                check(byte:match("^%x%x$"), err)
            end
            pin = pin:gsub(":", "")
        end
        check(#pin == 64 and pin:match("^%x+$"), err)
    end
    local settings = { serverName = server, pinnedPeerCertSha256 = pin }
    local alpn = take(params, "alpn")
    if hy2 then
        check(not alpn or alpn == "h3", "Hysteria 2 requires HTTP/3.")
        settings.alpn = { "h3" }
    else
        settings.fingerprint = take(params, "fp")
        check(not settings.fingerprint or settings.fingerprint:lower() ~= "unsafe", "Unsafe TLS fingerprint is unsupported.")
        if alpn then
            settings.alpn = {}
            for value in (alpn .. ","):gmatch("([^,]*),") do
                check(#value > 0 and #value <= 255 and not value:find("%s"), "Invalid TLS ALPN list.")
                table.insert(settings.alpn, value)
            end
        end
    end
    return settings
end

local function reality(params, server)
    local key = take(params, "pbk")
    local sid = take(params, "sid", "")
    local spider = take(params, "spx", "/")
    local fp = take(params, "fp", "chrome")
    check(key and #key == 43 and key:match("^[%w_%-]+$"), "Expected a REALITY public key (pbk).")
    check(#sid <= 16 and #sid % 2 == 0 and not sid:find("%X"), "Invalid REALITY short ID (sid).")
    check(spider:sub(1, 1) == "/", "REALITY spx must start with a slash.")
    check(fp:lower() ~= "unsafe" and fp:lower() ~= "hellogolang", "Unsupported REALITY fingerprint.")
    return { serverName = server, password = key, shortId = sid, spiderX = spider, fingerprint = fp }
end

local function transport(params, network)
    if network == "tcp" then network = "raw" end
    local stream = { network = network }
    check(take(params, "headerType", "none") == "none", "Custom transport headers are unsupported.")
    if network == "grpc" then
        local mode = take(params, "mode", "gun")
        check(mode == "gun" or mode == "multi", "Unsupported gRPC mode.")
        stream.grpcSettings = {
            serviceName = take(params, "serviceName", ""),
            authority = take(params, "authority"),
            multiMode = mode == "multi",
        }
    elseif network == "ws" or network == "httpupgrade" or network == "xhttp" then
        local http = { path = take(params, "path", "/"), host = take(params, "host") }
        check(http.path:sub(1, 1) == "/", "HTTP path must start with a slash.")
        if network == "xhttp" then
            local mode = take(params, "mode", "auto")
            check(mode == "auto" or mode == "packet-up" or mode == "stream-up" or mode == "stream-one", "Unsupported XHTTP mode.")
            http.mode = mode
        end
        stream[network .. "Settings"] = http
    else
        check(network == "raw", "Unsupported VLESS transport.")
    end
    return stream
end

local function vless(id, address, port, params)
    check(#id == 36 and id:match("^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$"),
          "Expected a VLESS UUID.")
    check(take(params, "encryption", "none") == "none", "Unsupported VLESS encryption.")
    local stream = transport(params, take(params, "type", "tcp"))
    local security = take(params, "security")
    check(security == "tls" or security == "reality" or security == "none", "Set VLESS security to tls, reality or explicitly none.")
    stream.security = security
    if security ~= "none" then
        local server = serverName(params, address)
        if security == "reality" then
            check(stream.network ~= "ws" and stream.network ~= "httpupgrade", "REALITY requires TCP, gRPC or XHTTP.")
            stream.realitySettings = reality(params, server)
        else
            stream.tlsSettings = tls(params, server, false)
        end
    end
    local flow = take(params, "flow")
    if flow == "" then flow = nil end -- Some clients export an empty optional flow.
    if flow then
        check(flow == "xtls-rprx-vision" or flow == "xtls-rprx-vision-udp443", "Unsupported VLESS flow.")
        check(stream.network == "raw" and security ~= "none", "Vision requires TCP with TLS or REALITY.")
    end
    return {
        protocol = "vless",
        settings = { id = id, address = address, port = port, encryption = "none", flow = flow },
        streamSettings = stream,
    }
end

local function hysteria(auth, address, port, params)
    local server = serverName(params, address)
    local stream = {
        network = "hysteria",
        security = "tls",
        tlsSettings = tls(params, server, true),
        hysteriaSettings = { version = 2, auth = auth },
    }
    local obfs = take(params, "obfs")
    if obfs then
        check(obfs == "salamander", "Only Salamander obfuscation is supported.")
        local password = take(params, "obfs-password")
        check(password and password ~= "", "Missing Salamander obfs-password.")
        stream.finalmask = { udp = { { type = "salamander", settings = { password = password } } } }
    end
    return {
        protocol = "hysteria",
        settings = { version = 2, address = address, port = port },
        streamSettings = stream,
    }
end

local function parse(uri)
    check(type(uri) == "string" and #uri <= profiles.max_line_bytes, "Expected a URI of at most 16 KiB.")
    uri = uri:match("^%s*(.-)%s*$")
    check(not uri:find("%c"), "Expected one share URI per line.")
    local scheme, body = uri:match("^([%w]+)://([^#]*)")
    scheme = scheme and scheme:lower()
    check(scheme == "vless" or scheme == "hy2" or scheme == "hysteria2", "Expected a vless, hy2 or hysteria2 URI.")
    check(not body:find("%s"), "Escape spaces in the URI.")
    local authority, query = body:match("^([^?]*)%??(.*)$")
    authority = authority:gsub("/$", "")
    check(not authority:find("/"), "Use a query parameter for the path.")
    local auth, server = authority:match("^([^@]+)@([^@]+)$")
    if not auth then
        check(scheme ~= "vless" and not authority:find("@"), "Invalid URI credentials.")
        auth, server = "", authority
    end
    local address, port = endpoint(server, scheme ~= "vless" and 443 or nil)
    local params = query_params(query)
    for _, option in ipairs({ "insecure", "allowInsecure" }) do
        local value = take(params, option, "0")
        check(value == "0" or value == "false", "Disabling TLS verification is unsupported. Use a valid certificate or SHA-256 pin.")
    end
    local build = scheme == "vless" and vless or hysteria
    local outbound = build(decode(auth), address, port, params)
    check(not next(params), "Unsupported or misplaced URI parameter. See docs/profiles.md.")
    return outbound
end

function profiles.parse(uri)
    local ok, result = pcall(parse, uri)
    if ok then return result end
    if type(result) == "table" then return nil, result.message end
    return nil, "Invalid profile URI."
end

return profiles
