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
    while true do
        local line, read_error = file:read("*l")
        if not line then
            if read_error then
                file:close()
                entries, selected = {}, nil
                file_status = "Could not read the file.\n" .. profile_path
                return
            end
            break
        end
        line_number = line_number + 1
        if line_number == 1 then line = line:gsub("^\239\187\191", "") end
        local uri = line:match("^%s*(.-)%s*$")
        if uri ~= "" and uri:sub(1, 1) ~= "#" then
            local ok, outbound = pcall(profiles.parse, uri)
            if ok and outbound then
                local protocol = uri:match("^([^:]+)"):lower() == "vless" and "VLESS" or "Hysteria 2"
                local item = { uri = uri, label = string.format("#%d · %s", line_number, protocol) }
                table.insert(entries, item)
                if old_uri == uri then selected = item end
            else
                table.insert(invalid, tostring(line_number))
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

local function stop()
    local ok, err = runtime.stop()
    releaseProxy()
    UIManager:unschedule(monitor)
    last_error = err
    return ok, err
end

local function start()
    if not selected or runtime.running() then return end
    -- KOReader's NetworkMgr:setHTTPProxy also writes the proxy to disk.
    local ok, err = runtime.start(selected.uri)
    if not ok then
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
            {
                text_func = function()
                    return runtime.running() and "Disconnect" or "Connect"
                end,
                enabled_func = function() return runtime.running() or selected ~= nil end,
                callback = function()
                    if runtime.running() then
                        local ok, err = stop()
                        message(ok and "Local proxy stopped." or err)
                    else
                        if active then
                            UIManager:unschedule(monitor)
                            releaseProxy()
                        end
                        start()
                    end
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
    if active or runtime.running() then stop() end
end

Xray.onExit = Xray.onSuspend
Xray.onRestart = Xray.onSuspend
Xray.onPowerOff = Xray.onSuspend
Xray.onReboot = Xray.onSuspend
return Xray
