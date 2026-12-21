-- Run from the repository root with luajit tests/ui.lua.
local profile_file = "./settings/xray/profiles.txt"
local first = "vless://private-id@private-host#private-label"
local second = "hy2://private-password@private-host"
local contents = "\239\187\191# comment\r\n" .. first .. "\r\n\ninvalid-private-line\n" .. second
local expected_output = { [first] = { protocol = "vless" }, [second] = { protocol = "hysteria" } }
local notices, timers = {}, {}
local http = { PROXY = "http://old-proxy" }
local running, starts, last_uri, start_error, stop_error = false, 0
local runtime = {
    proxy = "http://127.0.0.1:17890",
    running = function() return running end,
    start = function(uri)
        if start_error then return nil, start_error end
        assert(not running and expected_output[uri])
        running, starts, last_uri = true, starts + 1, uri
        return true
    end,
    stop = function()
        if stop_error then return nil, stop_error end
        running = false
        return true
    end,
}
local function private(value)
    assert(not value:find("private", 1, true), "credential disclosed in UI")
end
local manager = {
    show = function(_, box)
        private(box.text)
        notices[#notices + 1] = box.text
    end,
    scheduleIn = function(_, delay, fun)
        assert(delay > 0 and not timers[fun], "duplicate monitor")
        timers[fun] = true
    end,
    unschedule = function(_, fun) timers[fun] = nil end,
}
package.loaded.datastorage = { getSettingsDir = function() return "./settings" end }
package.loaded["ui/widget/infomessage"] = { new = function(_, box) return box end }
package.loaded["ui/uimanager"] = manager
package.loaded["ui/widget/container/widgetcontainer"] = { extend = function(_, klass) return klass end }
package.loaded["socket.http"] = http
package.loaded.xray_runtime = runtime
package.loaded.xray_profiles = { max_line_bytes = 16384, parse = function(uri) return expected_output[uri] end }
G_reader_settings = setmetatable({}, { __index = function() error("Unexpected persistent setting access") end })
local real_open = io.open
io.open = function(path, mode)
    assert(path == profile_file and mode == "rb")
    if not contents then return nil end
    local offset = 1
    return {
        read = function(_, size)
            assert(type(size) == "number" and size <= 16384, "unbounded profile read")
            if offset > #contents then return nil end
            local chunk = contents:sub(offset, offset + size - 1)
            offset = offset + #chunk
            return chunk
        end,
        close = function() end,
    }
end

local plugin = dofile("xray.koplugin/main.lua")
local function instance()
    local registered
    local ui = { menu = { registerToMainMenu = function(_, obj) registered = obj end } }
    local obj = setmetatable({ ui = ui }, { __index = plugin })
    obj:init()
    assert(registered == obj)
    local menu = {}
    obj:addToMainMenu(menu)
    assert(menu.xray.sorting_hint == "tools" and menu.xray.text == "Xray")
    return obj, menu.xray.sub_item_table
end

local function tick()
    local callback = assert(next(timers))
    timers[callback] = nil
    callback()
end

local obj, menu = instance()
local profile, connect, disconnect, status, reload = unpack(menu)
assert(profile.text_func() == "Profile: #2 · VLESS")
assert(connect.text == "Connect" and connect.enabled_func())
assert(disconnect.text == "Disconnect" and not disconnect.enabled_func())
assert(status.text == "Status" and reload.text == "Reload profiles")
local choices = profile.sub_item_table_func()
assert(#choices == 2 and choices[1].text == "#2 · VLESS" and choices[2].text == "#5 · Hysteria 2")
assert(choices[1].checked_func())
choices[2].callback()
assert(choices[2].checked_func())
status.callback()
assert(notices[#notices]:find("lines: 4", 1, true))
connect.callback()
assert(starts == 1 and last_uri == second and http.PROXY == runtime.proxy)
assert(not profile.enabled_func() and next(timers))
obj, menu = instance() -- simulates the file manager -> reader switch
profile, connect, disconnect, status, reload = unpack(menu)
assert(not connect.enabled_func() and disconnect.enabled_func() and starts == 1)
status.callback()
assert(notices[#notices]:find("#5", 1, true))
disconnect.callback()
assert(not running and http.PROXY == "http://old-proxy" and not next(timers))

contents = second
reload.callback()
assert(profile.text_func():find("#1", 1, true))
http.PROXY = nil
connect.callback()
assert(obj:onSuspend() == nil)
assert(not running and http.PROXY == nil and not next(timers))
-- A tap on an already drawn Disconnect item must never start a fresh process.
local count = starts
disconnect.callback()
assert(starts == count and not running)
connect.callback()
running = false
tick()
assert(http.PROXY == nil and not next(timers))
status.callback()
assert(notices[#notices]:find("exited", 1, true))

connect.callback()
http.PROXY = "http://new-proxy"
assert(obj:onExit() == nil)
assert(not running and http.PROXY == "http://new-proxy")
start_error = "Start failed"
connect.callback()
assert(not running and http.PROXY == "http://new-proxy" and notices[#notices] == start_error)
start_error = nil
connect.callback()
stop_error = "Stop failed"
disconnect.callback()
assert(running and http.PROXY == "http://new-proxy" and notices[#notices] == stop_error)
assert(next(timers) and not connect.enabled_func())
stop_error = nil
tick()
assert(not running and not next(timers))
connect.callback()
stop_error = "Still stopping"
local before = #notices
obj:onSuspend()
assert(running and #notices == before and next(timers))
obj:onResume()
obj:onResume()
assert(#notices == before + 1 and notices[#notices] == stop_error)
tick()
assert(next(timers))
stop_error = nil
tick()
assert(not running and not next(timers))
connect.callback()
obj:stopPlugin()
assert(not running)

-- Measure bytes before trimming. Skip an entire oversized line, then resume.
local exact = first .. string.rep(" ", 16384 - #first)
contents = "\239\187\191" .. exact .. "\r\n" .. exact .. " \n" .. string.rep("x", 65536) .. "\n" .. second
reload.callback()
choices = profile.sub_item_table_func()
assert(#choices == 2 and choices[1].text == "#1 · VLESS" and choices[2].text == "#4 · Hysteria 2")
assert(notices[#notices]:find("lines: 2, 3", 1, true))
contents = exact .. " "
reload.callback()
assert(not profile.enabled_func() and notices[#notices]:find("lines: 1", 1, true))
contents = nil
reload.callback()
assert(not profile.enabled_func() and not connect.enabled_func())
assert(notices[#notices]:find(profile_file, 1, true))
io.open = real_open
print("OK: KOReader plugin UI lifecycle, bounded profile loading, cleanup and proxy restoration")
