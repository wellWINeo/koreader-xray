-- One child per KOReader process. Only this process may signal/reap it.
local ffi = require("ffi")
local util = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local socket = require("socket")
local json = require("dkjson")
local profiles = require("xray_profiles")
local C = ffi.C

ffi.cdef[[
int prctl(int, unsigned long, unsigned long, unsigned long, unsigned long);
]]

local host, port = "127.0.0.1", 17890
local runtime = { proxy = "http://" .. host .. ":" .. port }
local plugin_dir = debug.getinfo(1, "S").source:match("^@(.*/)")
local pid
local parent = C.getpid()

local function config(uri)
    local outbound, err = profiles.parse(uri)
    if not outbound then return nil, err end
    return json.encode{
        log = { loglevel = "none" },
        inbounds = { { listen = host, port = port, protocol = "http" } },
        outbounds = { outbound },
    }
end

-- Some MTP/FAT installations lose the executable bit. On those only, stage
-- the binary in a private file on tmpfs, unlinking it as soon as Xray starts.
local function stage(path)
    local source = io.open(path, "rb")
    if not source then return nil end
    local name = ffi.new("char[64]", "/var/tmp/koreader-xray-XXXXXX")
    local fd = C.mkstemps(name, 0)
    if fd < 0 then source:close() return nil end
    local ok = true
    while ok do
        local block, err = source:read(65536)
        if not block then ok = not err break end
        ok = C.write(fd, block, #block) == #block
    end
    source:close()
    ok = ok and C.fchmod(fd, 448) == 0 -- 0700
    local closed = C.close(fd)
    local temp_path = ffi.string(name)
    if closed == 0 and ok then return temp_path end
    os.remove(temp_path)
end

local function launch(binary, input)
    if ffi.os == "Linux" then
        -- PR_SET_PDEATHSIG, SIGKILL. Check the race if the reader just died.
        if C.prctl(1, 9, 0, 0, 0) ~= 0 or C.getppid() ~= parent then C._exit(1) end
    end
    local devnull = C.open("/dev/null", C.O_WRONLY)
    if devnull < 0 or C.dup2(C.fileno(input), 0) < 0
        or C.dup2(devnull, 1) < 0 or C.dup2(devnull, 2) < 0 then C._exit(1) end
    if ffi.os == "Linux" then
        -- Don't keep reader files, database locks or input devices open.
        local fds = {}
        for file in lfs.dir("/proc/self/fd") do
            local fd = tonumber(file)
            if fd and fd > 2 then fds[#fds + 1] = fd end
        end
        for _, fd in ipairs(fds) do C.close(fd) end
    else
        C.close(devnull)
        C.close(C.fileno(input))
    end
    C.setenv("GOMAXPROCS", "1", 1)
    C.setenv("GOMEMLIMIT", "48MiB", 1)
    C.execl(binary, binary, "run", "-format", "json", "-c", "stdin:", nil)
    C._exit(127)
end

function runtime.running()
    if not pid or C.getpid() ~= parent then return false end
    local result
    repeat
        result = C.waitpid(pid, nil, C.WNOHANG)
    until result >= 0 or ffi.errno() ~= C.EINTR
    if result == 0 then return true end
    pid = nil
    return false
end

function runtime.stop()
    if not runtime.running() then return true end
    for _, signal in ipairs({ 15, 9 }) do
        C.kill(pid, signal)
        for _ = 1, 20 do
            if not runtime.running() then return true end
            socket.sleep(0.025)
        end
    end
    return nil, "Xray did not stop."
end

-- A successful TCP handshake alone could be with another program that took
-- the port between closing the probe and Xray binding its listener.
local function ownsListener()
    local tcp = io.open("/proc/net/tcp", "r")
    if not tcp then return false end
    local inode
    local address = string.format("0100007F:%04X", port) -- 127.0.0.1, little endian
    for line in tcp:lines() do
        if line:find(address, 1, true) then
            local fields = {}
            for value in line:gmatch("%S+") do fields[#fields + 1] = value end
            if fields[2] == address and fields[4] == "0A" then -- TCP_LISTEN
                inode = tonumber(fields[10])
                break
            end
        end
    end
    tcp:close()
    if not inode or inode == 0 then return false end
    local dir = "/proc/" .. pid .. "/fd/"
    -- The child can exit between opening /proc/net/tcp and listing its fds.
    local ok, iter, state = pcall(lfs.dir, dir)
    if not ok or not iter then return false end
    for fd in iter, state do
        if tonumber(fd) and lfs.attributes(dir .. fd, "ino") == inode then
            state:close()
            return true
        end
    end
    return false
end

local function ready()
    if ffi.os == "Linux" then return ownsListener() end
    local tcp = socket.tcp()
    if not tcp then return false end
    tcp:settimeout(0.1)
    local ok = tcp:connect(host, port)
    tcp:close()
    return ok
end

function runtime.start(uri)
    if C.getpid() ~= parent or runtime.running() then return nil, "Xray already started." end
    local data, err = config(uri)
    if not data then return nil, err end
    local binary = plugin_dir and plugin_dir .. "bin/xray"
    if not binary or C.access(binary, C.R_OK) ~= 0 then return nil, "Missing Xray binary. Install the Kindle release ZIP." end
    local probe = socket.bind(host, port)
    if not probe then return nil, "Local port 17890 unavailable." end

    -- No URI in argv, shell commands, logs or named configuration files.
    local input = io.tmpfile()
    if not input or not input:write(data) or not input:seek("set", 0) then
        if input then input:close() end
        probe:close()
        return nil, "Cannot prepare Xray configuration."
    end
    local staged
    if C.access(binary, C.X_OK) ~= 0 then
        staged = stage(binary)
        if not staged then
            input:close()
            probe:close()
            return nil, "Cannot prepare Xray executable. Check free space in /var/tmp."
        end
        binary = staged
    end
    probe:close()
    pid = util.runInSubProcess(function() launch(binary, input) end)
    input:close()
    for _ = 1, 100 do
        if not runtime.running() then break end
        if ready() and runtime.running() then
            if staged then os.remove(staged) end
            return true
        end
        socket.sleep(0.05)
    end
    if staged then os.remove(staged) end
    runtime.stop()
    return nil, "Xray startup failed. Check profile, Kindle architecture and permissions."
end

return runtime
