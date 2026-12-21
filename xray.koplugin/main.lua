local DataStorage = require("datastorage")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local http = require("socket.http")
local profiles = require("xray_profiles")
local runtime = require("xray_runtime")

local Xray = WidgetContainer:extend{ name = "xray" }
local profile_path = DataStorage:getSettingsDir() .. "/xray/profiles.txt"

-- KOReader creates a new plugin instance for each book and file manager.
-- The local proxy and its monitor belong to the process, not to a widget.
local entries, selected, active, previous_proxy, file_status, last_error

local function message(value)
    UIManager:show(InfoMessage:new{ text = value })
end

-- Read in bounded chunks so a malformed line cannot exhaust Kindle memory.
-- Keep enough extra bytes for a UTF-8 BOM and a CRLF split across reads.
local function lineReader(file)
    local buffer, eof = "", false
    return function()
        local overflow = false
        while true do
            local newline = buffer:find("\n", 1, true)
            if newline or eof then
                if not newline and buffer == "" and not overflow then return nil end
                local line = newline and buffer:sub(1, newline - 1) or buffer
                buffer = newline and buffer:sub(newline + 1) or ""
                if overflow then return false end
                return (line:gsub("\r$", ""))
            end
            if #buffer > profiles.max_line_bytes + 4 then
                overflow, buffer = true, ""
            end
            local chunk, err = file:read(4096)
            if err then return nil, err end
            if chunk then buffer = buffer .. chunk else eof = true end
        end
    end
end

local protocol_names = { vless = "VLESS", hysteria = "Hysteria 2" }

local function reload()
    local old_uri = selected and selected.uri
    entries, selected = {}, nil
    local file = io.open(profile_path, "rb")
    if not file then
        file_status = "Create or check this file.\n" .. profile_path
        return
    end
    local invalid = {}
    local line_number = 0
    local nextLine = lineReader(file)
    while true do
        local line, read_error = nextLine()
        if line == nil then
            if read_error then
                file:close()
                entries, selected = {}, nil
                file_status = "Could not read the file.\n" .. profile_path
                return
            end
            break
        end
        line_number = line_number + 1
        if line and line_number == 1 then line = line:gsub("^\239\187\191", "") end
        if not line or #line > profiles.max_line_bytes then
            table.insert(invalid, tostring(line_number))
        else
            local uri = line:match("^%s*(.-)%s*$")
            if uri ~= "" and uri:sub(1, 1) ~= "#" then
                local outbound = profiles.parse(uri)
                if outbound then
                    local label = string.format("#%d · %s", line_number, protocol_names[outbound.protocol])
                    local item = { uri = uri, label = label }
                    table.insert(entries, item)
                    if old_uri == uri then selected = item end
                else
                    table.insert(invalid, tostring(line_number))
                end
            end
        end
    end
    file:close()
    selected = selected or entries[1]
    file_status = "Profiles loaded: " .. #entries
    if #invalid > 0 then
        file_status = file_status .. "\nInvalid or unsupported lines: " .. table.concat(invalid, ", ")
    end
    if #entries == 0 then file_status = file_status .. "\n" .. profile_path end
end

local function releaseProxy()
    if active and http.PROXY == runtime.proxy then http.PROXY = previous_proxy end
    previous_proxy, active = nil, nil
end

local function monitor()
    if not active then return end
    if not runtime.running() then
        releaseProxy()
        last_error = "The Xray process exited."
        return
    end
    UIManager:scheduleIn(10, monitor)
end

local stopping, notify_on_resume
local function stop()
    local ok, err = runtime.stop()
    releaseProxy()
    UIManager:unschedule(monitor)
    UIManager:unschedule(stop)
    stopping = not ok and runtime.running()
    if stopping then UIManager:scheduleIn(10, stop) end
    last_error = err
    return ok, err
end

local function start()
    if not selected or runtime.running() then return end
    -- A child may have exited since the menu was drawn.
    UIManager:unschedule(monitor)
    UIManager:unschedule(stop)
    releaseProxy()
    stopping, notify_on_resume = false, false
    -- KOReader's NetworkMgr:setHTTPProxy also writes the proxy to disk.
    local ok, err = runtime.start(selected.uri)
    if not ok then
        if runtime.running() then stop() end
        last_error = err or "Could not start Xray."
        message(last_error)
        return
    end
    previous_proxy, active = http.PROXY, selected
    http.PROXY, last_error = runtime.proxy, nil
    UIManager:scheduleIn(10, monitor)
    message("Local proxy started\n" .. active.label)
end

local function status()
    local running = runtime.running()
    if active and not running then
        UIManager:unschedule(monitor)
        monitor()
    end
    local state = running and "Xray is running." or "Xray is stopped."
    if active then
        state = state .. "\n" .. active.label .. "\n" .. runtime.proxy
        if http.PROXY ~= runtime.proxy then
            state = state .. "\nKOReader's proxy setting has changed."
        end
    end
    if last_error then state = state .. "\n" .. last_error end
    return state .. "\n\n" .. file_status
end

function Xray:init()
    if not entries then reload() end
    self.ui.menu:registerToMainMenu(self)
end

function Xray:addToMainMenu(menu_items)
    menu_items.xray = {
        text = "Xray",
        sorting_hint = "tools",
        sub_item_table = {
            {
                text_func = function()
                    return "Profile" .. (selected and ": " .. selected.label or "")
                end,
                enabled_func = function() return #entries > 0 and not runtime.running() end,
                sub_item_table_func = function()
                    local items = {}
                    for _, item in ipairs(entries) do
                        table.insert(items, {
                            text = item.label,
                            checked_func = function() return selected == item end,
                            callback = function() selected = item end,
                        })
                    end
                    return items
                end,
            },
            -- KOReader caches the labels while a menu is open. Keep each
            -- command stable if the child dies or the device sleeps.
            {
                text = "Connect",
                enabled_func = function() return selected ~= nil and not runtime.running() end,
                callback = start,
            },
            {
                text = "Disconnect",
                enabled_func = function() return active ~= nil or runtime.running() end,
                callback = function()
                    local ok, err = stop()
                    message(ok and "Local proxy stopped." or err)
                end,
            },
            { text = "Status", callback = function() message(status()) end },
            { text = "Reload profiles", callback = function()
                reload()
                message(file_status)
            end },
        },
    }
end

function Xray:stopPlugin()
    if active or runtime.running() then
        local ok, err = stop()
        if not ok then error(err or "Could not stop Xray") end
    end
end

-- Returning true here would consume the event before other widgets receive it.
function Xray:onSuspend()
    if active or runtime.running() or stopping then
        stop()
        notify_on_resume = stopping
    end
end

function Xray:onResume()
    if notify_on_resume and stopping and runtime.running() then message(last_error) end
    notify_on_resume = false
end

Xray.onExit = Xray.onSuspend
Xray.onRestart = Xray.onSuspend
Xray.onPowerOff = Xray.onSuspend
Xray.onReboot = Xray.onSuspend
return Xray
