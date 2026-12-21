-- Run from the repository root with luajit tests/ui.lua.
local profile_file = "./settings/xray/profiles.txt"
local first = "vless://private-id@private-host#private-label"
local second = "hy2://private-password@private-host"
local contents = "\239\187\191# comment\r\n" .. first .. "\r\n\ninvalid-private-line\n" .. second
local expected_output = { [first] = {}, [second] = {} }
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
package.loaded.xray_profiles = { parse = function(uri) return expected_output[uri] end }
G_reader_settings = setmetatable({}, { __index = function() error("Unexpected persistent setting access") end })
local real_open = io.open
io.open = function(path, mode)
    assert(path == profile_file and mode == "rb")
    if not contents then return nil end
    local next_line = (contents .. "\n"):gmatch("([^\n]*)\n")
    return {
        read = function() return next_line() end,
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

local obj, menu = instance()
assert(menu[1].text_func() == "Profile: #2 · VLESS")
assert(menu[2].text_func() == "Connect")
assert(menu[3].text == "Status" and menu[4].text == "Reload profiles")
local choices = menu[1].sub_item_table_func()
assert(#choices == 2 and choices[1].text == "#2 · VLESS" and choices[2].text == "#5 · Hysteria 2")
assert(choices[1].checked_func())
choices[2].callback()
assert(choices[2].checked_func())
menu[3].callback()
assert(notices[#notices]:find("lines: 4", 1, true))
menu[2].callback()
assert(starts == 1 and last_uri == second and http.PROXY == runtime.proxy)
assert(not menu[1].enabled_func() and next(timers))
obj, menu = instance() -- simulates the file manager -> reader switch
assert(menu[2].text_func() == "Disconnect" and starts == 1)
menu[3].callback()
assert(notices[#notices]:find("#5", 1, true))
menu[2].callback()
assert(not running and http.PROXY == "http://old-proxy" and not next(timers))

contents = second
menu[4].callback()
assert(menu[1].text_func():find("#1", 1, true))
http.PROXY = nil
menu[2].callback()
assert(obj:onSuspend() == nil)
assert(not running and http.PROXY == nil and not next(timers))
menu[2].callback()
running = false
local tick = next(timers)
timers[tick] = nil
tick()
assert(http.PROXY == nil and not next(timers))
menu[3].callback()
assert(notices[#notices]:find("exited", 1, true))

menu[2].callback()
http.PROXY = "http://new-proxy"
assert(obj:onExit() == nil)
assert(not running and http.PROXY == "http://new-proxy")
start_error = "Start failed"
menu[2].callback()
assert(not running and http.PROXY == "http://new-proxy" and notices[#notices] == start_error)
start_error = nil
menu[2].callback()
stop_error = "Stop failed"
menu[2].callback()
assert(running and http.PROXY == "http://new-proxy" and notices[#notices] == stop_error)
stop_error = nil
obj:stopPlugin()
assert(not running)
contents = nil
menu[4].callback()
assert(not menu[1].enabled_func() and not menu[2].enabled_func())
assert(notices[#notices]:find(profile_file, 1, true))
io.open = real_open
print("OK: KOReader plugin UI lifecycle, profile menu and proxy restoration")
