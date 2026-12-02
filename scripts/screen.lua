-- MAME autoboot script: run the machine for a while, optionally type some
-- text, then print the 40-column text screen to stdout and exit.
--
-- Environment variables:
--   ALTROM_WAIT   seconds of emulated time before typing (default 3)
--   ALTROM_TYPE   text to type (use \n for Return); optional
--   ALTROM_AFTER  seconds to run after typing (default 2)

local wait  = tonumber(os.getenv("ALTROM_WAIT") or "3")
local text  = os.getenv("ALTROM_TYPE")
local after = tonumber(os.getenv("ALTROM_AFTER") or "2")

local mem = manager.machine.devices[":maincpu"].spaces["program"]
local typed = false
local done = false

local function dump()
    for row = 0, 23 do
        local base = 0x400 + (row % 8) * 0x80 + math.floor(row / 8) * 0x28
        local line = {}
        for col = 0, 39 do
            local c = mem:read_u8(base + col) & 0x7f
            if c < 0x20 then c = c + 0x40 end          -- inverse/flash upper case
            if c == 0x7f then c = 0x20 end
            line[#line + 1] = string.char(c)
        end
        print((table.concat(line):gsub("%s+$", "")))
    end
end

local function tick()
    if done then return end
    local t = manager.machine.time:as_double()
    if not typed and t >= wait then
        typed = true
        if text and text ~= "" then
            manager.machine.natkeyboard:post((text:gsub("\\n", "\n")))
        end
    elseif typed and t >= wait + after then
        done = true
        print("----- screen -----")
        dump()
        print("------------------")
        manager.machine:exit()
    end
end

-- Keep a reference to the subscription so it is not garbage collected.
if emu.add_machine_frame_notifier then
    altrom_sub = emu.add_machine_frame_notifier(tick)
else
    emu.register_frame_done(tick)
end
