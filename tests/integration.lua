-- Execute the installed plugin and KOReader's OPDS client on the host.
-- Replace the screen, cookie jar and scheduler only. Keep real network I/O.
local ffi = require("ffi")
if ffi.os == "Linux" and not ffi.libc then ffi.libc = "gnu" end
package.loaded["libs/libkoreader-lfs"] = require("lfs")
package.loaded.socketutil = { SSL_HANDSHAKE_CODE = "ssl handshake failed" }
package.loaded.datastorage = { getSettingsDir = function() return "koreader/settings" end }
package.loaded["ui/widget/infomessage"] = { new = function(_, box) return box end }
package.loaded["ui/widget/container/widgetcontainer"] = { extend = function(_, klass) return klass end }
package.loaded["ui/uimanager"] = {
    scheduleIn = function() end,
    unschedule = function() end,
    show = function(_, box) print(box.text) end,
}

local socket = require("socket")
local http = require("socket.http")
local https = require("ssl.https")
local ltn12 = require("ltn12")
require("ssl").set_system_ca("cert.pem")
http.TIMEOUT, https.TIMEOUT = 8, 8
local opds = require("opdsclient"):new{
    cookie_jar = { headerFor = function() end, store = function() end },
}
local plugin = "koreader/plugins/xray.koplugin/"
package.path = plugin .. "?.lua;" .. package.path
local ui = dofile(plugin .. "main.lua")
assert(dofile(plugin .. "_meta.lua").fullname == "Xray" and ui.name == "xray")
local runtime = require("xray_runtime")
ui.ui = { menu = { registerToMainMenu = function() end } }
ui:init()
local items = {}
ui:addToMainMenu(items)
local menu = items.xray.sub_item_table

local function test()
    local previous = "http://127.0.0.1:1"
    http.PROXY = previous
    local busy = assert(socket.bind("127.0.0.1", 17890))
    menu[2].callback()
    assert(not runtime.running() and http.PROXY == previous, "took over a busy port")
    busy:close()

    local choices = menu[1].sub_item_table_func()
    assert(#choices == 2, "both generated profiles must load")
    if ffi.os == "Linux" then
        -- Simulate another process claiming the port between the bind probe
        -- and Xray startup. The sleeping child does not own this listener.
        local util = require("ffi/util")
        local spawn, stranger = util.runInSubProcess
        util.runInSubProcess = function()
            local child = spawn(function() socket.sleep(0.5) end)
            stranger = assert(socket.bind("127.0.0.1", 17890))
            return child
        end
        menu[2].callback()
        util.runInSubProcess = spawn
        stranger:close()
        assert(not runtime.running() and http.PROXY == previous, "accepted an unrelated listener")
    end

    local feeds = { "<feed>vless</feed>", "<feed>hysteria</feed>" }
    for i, choice in ipairs(choices) do
        choice.callback()
        menu[2].callback()
        assert(runtime.running() and http.PROXY == runtime.proxy, "child not ready")
        assert(not runtime.start("invalid"), "started duplicate child")
        local body = {}
        local code = opds:request{
            url = "https://opds.invalid/feed",
            sink = ltn12.sink.table(body),
        }
        assert(code == 200, "OPDS request failed: " .. tostring(code))
        assert(table.concat(body) == feeds[i])
        local data = assert(https.request("https://opds.invalid/feed"))
        assert(data == feeds[i])
        local bad, err = https.request("https://wrong.invalid/feed")
        assert(not bad and (tostring(err):find("hostname") or tostring(err):find("certificate verify failed")),
               "expected host verification error, got " .. tostring(err))
        if i == 1 then menu[3].callback() else ui:onSuspend() end
        assert(http.PROXY == previous and not runtime.running(), "proxy not restored")
        print("OK: " .. choice.text .. " / OPDS + LuaSec, CONNECT, TLS hostname, stop")
    end
end

local ok, err = xpcall(test, debug.traceback)
assert(runtime.stop())
if not ok then error(err) end
