-- MAME autoboot script: run the machine for a while, optionally type some
-- keys, then print the text screen (40 or 80 columns) to stdout and exit.
--
-- Environment variables:
--   EDEN_WAIT   seconds of emulated time before typing (default 3)
--   EDEN_TYPE   keys to type; optional.  Plain text is typed as is
--                 (\n for Return), with Caps Lock off.  Special keys go
--                 in braces:
--                   {LEFT} {RIGHT} {UP} {DOWN} {ESC} {DEL} {TAB} {RET}
--                   {CAPS}     Caps Lock
--                   {^RESET}   Control-Reset
--                   {^X}       control + letter
--                   {OA-LEFT}  Open-Apple + key, {SA-...} Solid-Apple + key
--                   {WAIT}     pause half a second; {WAIT9}, 9 seconds
--                   {LBRACE} {RBRACE}  the characters { and }
--                   {EJECT}    take the disk out of drive 1;
--                   {INSERT}   put it back
--   EDEN_AFTER  seconds to run after typing finishes (default 2)
--   EDEN_PEEK   optional hex range (e.g. 6000-603F) to dump after the
--                 screen
--   EDEN_KEYTIME optional seconds a key is held, and then up, for
--                 the keys typed as keys ({LEFT}, letters...; default
--                 0.05)
--   EDEN_TRACE  optional file: trace every instruction the CPU runs from
--                 the last key to the end into it (MAME must be run with
--                 -debug; scripts/profile.sh does this)

local wait  = tonumber(os.getenv("EDEN_WAIT") or "3")
local text  = os.getenv("EDEN_TYPE") or ""
local after = tonumber(os.getenv("EDEN_AFTER") or "2")
local peek  = os.getenv("EDEN_PEEK")
local trace = os.getenv("EDEN_TRACE")
local keyt  = tonumber(os.getenv("EDEN_KEYTIME") or "0.05")

local machine = manager.machine
local mem = machine.devices[":maincpu"].spaces["program"]
local nat = machine.natkeyboard

-- Find keyboard fields by name.
local fields = {}
for _, port in pairs(machine.ioport.ports) do
    for name, f in pairs(port.fields) do fields[name] = f end
end
-- The first of the names a machine's keyboard has: the //e's and //c's
-- names, or the IIgs's (its ADB keyboard's: its Delete is "Backspace",
-- and its "Delete" deletes forward).
local function field(...)
    for _, name in ipairs({...}) do
        if fields[name] then return fields[name] end
    end
end
local named = {
    LEFT = { "←", "Left Arrow" }, RIGHT = { "→", "Right Arrow" },
    UP = { "↑", "Up Arrow" }, DOWN = { "↓", "Down Arrow" }, ESC = { "Esc" },
    DEL = { "Backspace", "Delete" }, TAB = { "Tab" }, RET = { "Return" },
    CAPS = { "Caps Lock" }, RESET = { "RESET", "Reset" },
}
local shift = field("Left Shift", "Shift")
local control = field("Control")
local openapple = field("Open Apple", "Command / Open Apple")
local solidapple = field("Solid Apple", "Option / Solid Apple")
local function keyfield(k)
    if named[k] then return field(table.unpack(named[k])) end
    if #k == 1 and k:match("%a") then
        return field(k:upper() .. "  " .. k:lower(), k:lower() .. "  " .. k:upper())
    end
    -- Other keys are named for both their characters ("/  ?"): an
    -- Apple key and one of them is typed as {OA-/} or {OA-?}.
    if #k == 1 then
        for name, f in pairs(fields) do
            if name:sub(1, 1) == k and name:sub(2, 3) == "  " or
               name:sub(-1) == k and name:sub(-3, -2) == "  " then
                return f
            end
        end
    end
    error("unknown key {" .. k .. "}")
end

-- Parse EDEN_TYPE into a list of actions.  MAME remembers Caps Lock
-- between runs, so start by turning it off if it is on.
local actions = {}
local caps = fields["Caps Lock"]
if caps and caps.port:read() & caps.mask ~= 0 then
    actions[#actions + 1] = { kind = "key", mods = {}, key = caps }
end
text = text:gsub("\\n", "\n")
local pos = 1
while pos <= #text do
    local s, e, code = text:find("{([^}]+)}", pos)
    local plain = text:sub(pos, (s or #text + 1) - 1)
    -- MAME's natural keyboard types letters as if Caps Lock were down, so
    -- letters are typed by pressing their keys (with Shift for upper case;
    -- Caps Lock is off).
    while #plain > 0 do
        local a = plain:find("%a")
        if a == nil then
            actions[#actions + 1] = { kind = "text", text = plain }; break
        end
        if a > 1 then
            actions[#actions + 1] = { kind = "text", text = plain:sub(1, a - 1) }
        end
        local c = plain:sub(a, a)
        actions[#actions + 1] = { kind = "key", key = keyfield(c),
            mods = c:match("%u") and { shift } or {} }
        plain = plain:sub(a + 1)
    end
    if not s then break end
    if code:match("^WAIT%d*$") then
        actions[#actions + 1] = { kind = "wait",
            t = tonumber(code:sub(5)) or 0.5 }
    elseif code == "EJECT" or code == "INSERT" then
        actions[#actions + 1] = { kind = code:lower() }
    elseif code == "LBRACE" or code == "RBRACE" then
        actions[#actions + 1] = { kind = "text",
            text = code == "LBRACE" and "{" or "}" }
    else
        local mods = {}
        while true do
            if code:sub(1, 1) == "^" then
                mods[#mods + 1] = control; code = code:sub(2)
            elseif code:sub(1, 3) == "OA-" then
                mods[#mods + 1] = openapple; code = code:sub(4)
            elseif code:sub(1, 3) == "SA-" then
                mods[#mods + 1] = solidapple; code = code:sub(4)
            else
                break
            end
        end
        actions[#actions + 1] = { kind = "key", mods = mods, key = keyfield(code) }
    end
    pos = e + 1
end

local function dump()
    local col80 = mem:read_u8(0xC01F) >= 0x80
    local aux = {}
    if col80 then
        -- read the aux half of the screen: 80STORE off, RAMRD aux
        local store = mem:read_u8(0xC018) >= 0x80
        local rd = mem:read_u8(0xC013) >= 0x80
        mem:write_u8(0xC000, 0); mem:write_u8(0xC003, 0)
        for a = 0x400, 0x7FF do aux[a] = mem:read_u8(a) end
        mem:write_u8(rd and 0xC003 or 0xC002, 0)
        mem:write_u8(store and 0xC001 or 0xC000, 0)
    end
    local function ch(c)
        c = c & 0x7f
        if c < 0x20 then c = c + 0x40 end
        return string.char(c)
    end
    for row = 0, 23 do
        local base = 0x400 + (row % 8) * 0x80 + math.floor(row / 8) * 0x28
        local line = {}
        for col = 0, 39 do
            if col80 then line[#line + 1] = ch(aux[base + col]) end
            line[#line + 1] = ch(mem:read_u8(base + col))
        end
        print((table.concat(line):gsub("%s+$", "")))
    end
end

local flop, flopname    -- the disk {EJECT} took out
local i = 0             -- current action
local state = "boot"
local t_next = wait
local done = false
if trace then machine.debugger.execution_state = "run" end

local function tick()
    if done then return end
    local t = machine.time:as_double()
    if t < t_next then return end
    if state == "boot" or state == "next" then
        if state == "next" and not nat.empty then return end
        i = i + 1
        local a = actions[i]
        if not a then
            state = "after"; t_next = t + after
            if trace then
                machine.debugger:command("trace " .. trace .. ",maincpu,noloop")
            end
            return
        end
        if a.kind == "text" then
            nat:post(a.text); state = "next"; t_next = t + 0.05
        elseif a.kind == "eject" then
            for _, img in pairs(machine.images) do
                if img.exists then
                    flop, flopname = img, img.filename; img:unload(); break
                end
            end
            state = "next"; t_next = t + 0.5
        elseif a.kind == "insert" then
            flop:load(flopname)
            state = "next"; t_next = t + 0.5
        elseif a.kind == "wait" then
            state = "next"; t_next = t + a.t
        else
            for _, m in ipairs(a.mods) do m:set_value(1) end
            a.key:set_value(1)
            state = "release"; t_next = t + keyt
        end
    elseif state == "release" then
        local a = actions[i]
        a.key:clear_value()
        for _, m in ipairs(a.mods) do m:clear_value() end
        state = "next"; t_next = t + keyt
    elseif state == "after" then
        done = true
        if trace then machine.debugger:command("trace off") end
        print("----- screen -----")
        dump()
        print("------------------")
        if peek then
            local from, to = peek:match("^(%x+)-(%x+)$")
            from, to = tonumber(from, 16), tonumber(to, 16)
            for a = from, to, 16 do
                local line = { string.format("%04X:", a) }
                for b = a, math.min(a + 15, to) do
                    line[#line + 1] = string.format("%02X", mem:read_u8(b))
                end
                print(table.concat(line, " "))
            end
        end
        machine:exit()
    end
end

-- Keep a reference to the subscription so it is not garbage collected.
if emu.add_machine_frame_notifier then
    altrom_sub = emu.add_machine_frame_notifier(tick)
else
    emu.register_frame_done(tick)
end
