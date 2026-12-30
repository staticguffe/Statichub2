-- Luau, Roblox client (executor: Delta, touch), StaticHUB v24, target: Prison Life
-- Windows: quick panel (drag the :: grip) + Menu window (drag its header). Menu key: RightShift. Evade toggle: G. Panic (evade + marks off): K.
-- Game-specific names live only in `config` and are marked UNVERIFIED where they were not taken from a dump.
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local HttpService = game:GetService("HttpService")

local genv = (getgenv and getgenv()) or nil
if genv and genv.StaticHUB_unload then pcall(genv.StaticHUB_unload) end

local config = {
    hub_name = "StaticHUB",
    discord_link = "https://discord.gg/BgG4AGPGMA",
    menu_key = Enum.KeyCode.RightShift,
    evade_key = Enum.KeyCode.G,
    panic_key = Enum.KeyCode.K,  -- turns evade and marks off together
    dodge_shots = true,          -- start dodging on a detected incoming shot, before damage (remote layout UNVERIFIED)
    low_boost = true,            -- use the Fast timings while health is at or below low_boost_at
    low_boost_at = 35,           -- percent of max health
    menu_fade = 0,               -- menu see-through, percent
    indicator = true,            -- arrow showing which side of the centre you are on
    speed = "normal",            -- "calm" | "normal" | "fast"  (sets the three timings below)

    evade = true,

    -- Every health loss evades (no damage floor, no attacker check, no cooldown). Distance grows with the share of
    -- max health already lost: lost = 1 - health / max_health
    -- distance = evade_distance + (far - evade_distance) * lost, far = min(evade_distance * evade_far_mult, evade_max_distance)
    evade_distance = 8,          -- studs at full health (slider / Small-Med-High), UNCALIBRATED
    evade_far_mult = 3,          -- studs near 0 HP = evade_distance * this, UNCALIBRATED
    evade_max_distance = 60,     -- hard cap, UNCALIBRATED

    -- Bullet shuffle: fast left/right swaps after an evade (Shuffle tab). Only the replicated position changes;
    -- how the game validates hits is UNKNOWN. Needs the Evade master switch on. Every number is UNCALIBRATED.
    shuffle = true,
    shuffle_steady_camera = true, -- keeps your own camera on the centre of the shuffle, UNVERIFIED in-game
    shuffle_time_min = 0.5,      -- seconds of shuffling after the last hit / incoming shot (random in min..max)
    shuffle_time_max = 1.0,
    shuffle_hop = true,          -- hop on each swap
    move_time = 0.06,            -- seconds to slide between spots (the first evade move is instant), UNCALIBRATED
    hold_right = 0.11,           -- seconds spent on the right, UNCALIBRATED
    hold_left = 0.13,            -- seconds spent on the left, UNCALIBRATED
    max_step_height = 4,         -- studs of floor height difference a swap may cross, UNCALIBRATED
    shuffle_size = 5,            -- studs from the centre per swap (v15 was 1.6)
    shuffle_height = 1.2,        -- studs of hop height per swap, 0 = stay on the ground
    shuffle_random = true,       -- vary swap size, timing and occasionally repeat a side so the rhythm cannot be led
    cam_lift_rate = 5,           -- 1/s, vertical camera follow while shuffling; lower = steadier view
    cam_evade_rate = 9,          -- 1/s, camera catch-up after an evade; lower = smoother, slower
    stabilize = true,            -- no tripping/ragdoll, and bleed off physics pops right after a hop

    -- Shooter marks: whoever shoots at us is painted fully red (through walls) for mark_duration seconds.
    mark_shooters = true,
    mark_remote_scan = true,     -- also mark from incoming gun remotes (shots that miss); arg layout UNVERIFIED
    mark_duration = 5,           -- seconds, refreshed by every new shot at us

    shooter_aim_dot = 0.7,       -- about a 45 degree cone: who counts as having shot us, UNCALIBRATED
    ground_check = 12,           -- studs of ground required below a landing spot
    attacker_range = 300,        -- studs, heuristic for "auto" side and targeted shuffle, UNCALIBRATED

    hazard_guard = true,
    hazard_part_name = "damagePart",   -- from Dex: Workspace.Prison_Fences.*
    hazard_margin = 4,                 -- studs, UNCALIBRATED

    damage_log = true,
    killfeed_folder_name = "Killfeed", -- from Dex: ReplicatedStorage.Killfeed
    remote_folders = { "GunRemotes", "Remotes" }, -- from Dex: ReplicatedStorage
    remote_window = 0.6,
    ui_scale = 0.85,
}

-- grey, silver and white
local WHITE = Color3.fromRGB(255, 255, 255)
local SILVER = Color3.fromRGB(203, 208, 217)
local MIST = Color3.fromRGB(231, 234, 239)
local GREY = Color3.fromRGB(78, 84, 97)
local GREY_LIGHT = Color3.fromRGB(122, 129, 143)
local theme = {
    white = WHITE, silver = SILVER, grey = GREY,
    bg = MIST,           -- windows and inactive choices
    panel = WHITE,       -- cards, pills, buttons, inactive tabs
    off = SILVER,        -- switch and slider tracks
    accent = GREY,       -- active states, fills, values
    text = GREY,
    text_dim = GREY_LIGHT,
    text_dark = WHITE,   -- text drawn on grey fills
    knob = WHITE,
    header_top = GREY_LIGHT, header_bottom = GREY,
}

local local_player = Players.LocalPlayer
local last_safe_cframe = nil

local connections = {}
local function keep(conn) table.insert(connections, conn) return conn end

-- assigned further down (they need the UI and the threat check)
local mark_player = function() end
local on_remote_args = function() end
local extend_shuffle = function() end
local react_to_shot = function() end
local flash_alert = function() end

local function log(...)
    if config.damage_log then print("[StaticHUB]", ...) end
end

-- ===== saved settings =====
-- Needs executor readfile/writefile/isfile; silently skipped if they are missing.
local SETTINGS_FILE = "StaticHUB_PrisonLife.json"
local SETTINGS_VERSION = 20   -- bump when defaults change; older files are ignored
local SAVE_KEYS = {
    "evade", "low_boost", "low_boost_at", "menu_fade", "dodge_shots", "shuffle_size", "shuffle_hop", "indicator", "speed", "shuffle", "evade_distance", "evade_far_mult", "evade_max_distance", "hazard_guard", "stabilize",
    "mark_shooters", "mark_remote_scan", "mark_duration", "damage_log",
}
-- must match the slider ranges in the UI
local RANGES = {
    evade_distance = { 3, 20 }, evade_far_mult = { 1, 6 }, evade_max_distance = { 10, 120 },
    mark_duration = { 1, 15 }, shuffle_size = { 2, 10 }, low_boost_at = { 10, 70 }, menu_fade = { 0, 60 },
}

local defaults = {}
for _, key in ipairs(SAVE_KEYS) do defaults[key] = config[key] end

local sync = {}                          -- key -> setter that updates config AND the widget
local refresh_presets = function() end   -- replaced once the quick panel exists

local function load_settings()
    if not (readfile and isfile and writefile) then return false end
    local ok, data = pcall(function()
        if not isfile(SETTINGS_FILE) then return nil end
        return HttpService:JSONDecode(readfile(SETTINGS_FILE))
    end)
    if not (ok and type(data) == "table" and data.version == SETTINGS_VERSION) then return false end
    for _, key in ipairs(SAVE_KEYS) do
        local v = data[key]
        if type(v) == type(defaults[key]) then
            if type(v) == "number" then
                local r = RANGES[key]
                if v == v and r then config[key] = math.clamp(v, r[1], r[2]) end
            elseif key == "speed" then
                if v == "calm" or v == "normal" or v == "fast" then config[key] = v end
            else
                config[key] = v
            end
        end
    end
    return true
end

local save_pending = false
local function save_soon()
    refresh_presets()
    if not writefile or save_pending then return end
    save_pending = true
    task.delay(0.5, function()
        save_pending = false
        local data = { version = SETTINGS_VERSION }
        for _, key in ipairs(SAVE_KEYS) do data[key] = config[key] end
        pcall(function() writefile(SETTINGS_FILE, HttpService:JSONEncode(data)) end)
    end)
end

if load_settings() then log("settings loaded from " .. SETTINGS_FILE) end

-- slide time, hold right, hold left (seconds), UNCALIBRATED
local SPEEDS = {
    calm = { 0.11, 0.12, 0.14 },
    normal = { 0.08, 0.06, 0.07 },
    fast = { 0.05, 0.035, 0.045 },
}
local function apply_speed(id)
    config.speed = id
    config.move_time, config.hold_right, config.hold_left = table.unpack(SPEEDS[id])
end
apply_speed(config.speed)

-- ===== hazard tracking =====
local hazard_parts = {}

local function track_hazard(inst)
    if inst.Name == config.hazard_part_name and inst:IsA("BasePart") then
        hazard_parts[inst] = true
    end
end

for _, inst in ipairs(workspace:GetDescendants()) do track_hazard(inst) end
keep(workspace.DescendantAdded:Connect(track_hazard))
keep(workspace.DescendantRemoving:Connect(function(inst) hazard_parts[inst] = nil end))

local function distance_to_part(point, part)
    local lp = part.CFrame:PointToObjectSpace(point)
    local half = part.Size * 0.5
    local clamped = Vector3.new(
        math.clamp(lp.X, -half.X, half.X),
        math.clamp(lp.Y, -half.Y, half.Y),
        math.clamp(lp.Z, -half.Z, half.Z)
    )
    return (lp - clamped).Magnitude
end

local function nearest_hazard(point)
    local best_part, best_dist = nil, math.huge
    for part in pairs(hazard_parts) do
        if part.Parent then
            local d = distance_to_part(point, part)
            if d < best_dist then best_part, best_dist = part, d end
        end
    end
    return best_part, best_dist
end

-- ===== remote probe (incoming) =====
local recent_remotes = {}

local function describe_args(...)
    local parts = {}
    for i = 1, math.min(select("#", ...), 5) do
        local v = select(i, ...)
        parts[i] = typeof(v) .. ":" .. tostring(v)
    end
    return table.concat(parts, ", ")
end

local function push_remote(name, ...)
    table.insert(recent_remotes, { t = os.clock(), s = name .. "(" .. describe_args(...) .. ")" })
    if #recent_remotes > 40 then table.remove(recent_remotes, 1) end
    on_remote_args(...)
end

local function dump_recent_remotes()
    local now = os.clock()
    for _, entry in ipairs(recent_remotes) do
        if now - entry.t <= config.remote_window then log("  remote", entry.s) end
    end
end

local function hook_remote(inst)
    if inst:IsA("RemoteEvent") then
        keep(inst.OnClientEvent:Connect(function(...) push_remote(inst.Name, ...) end))
    end
end

for _, folder_name in ipairs(config.remote_folders) do
    task.spawn(function()
        local folder = ReplicatedStorage:WaitForChild(folder_name, 10)
        if not folder then return end
        for _, inst in ipairs(folder:GetDescendants()) do hook_remote(inst) end
        keep(folder.DescendantAdded:Connect(hook_remote))
    end)
end

-- ===== evade (sidestep) =====
local char_connections = {}
local touch_originals = setmetatable({}, { __mode = "k" })
local ray_params = RaycastParams.new()
ray_params.FilterType = Enum.RaycastFilterType.Exclude
ray_params.RespectCanCollide = true
local sight_params = RaycastParams.new()
sight_params.FilterType = Enum.RaycastFilterType.Exclude
sight_params.RespectCanCollide = true

local function clear_char_connections()
    for _, c in ipairs(char_connections) do c:Disconnect() end
    table.clear(char_connections)
end

-- Only the fence damage parts lose CanTouch (locally). The character keeps it, so weapon pickups and gates work.
local function restore_touch()
    for part in pairs(touch_originals) do part.CanTouch = true end
    table.clear(touch_originals)
end

local function disable_touch(part)
    if config.evade and config.hazard_guard and part.CanTouch then
        touch_originals[part] = true
        part.CanTouch = false
    end
end

local function refresh_touch()
    if not (config.evade and config.hazard_guard) then restore_touch() return end
    for part in pairs(hazard_parts) do disable_touch(part) end
end

local function flat(v)
    local f = Vector3.new(v.X, 0, v.Z)
    if f.Magnitude < 1e-3 then return nil end
    return f.Unit
end

-- Heuristic, position only, no hit confirmation. Returns the shooter's position, distance and aim dot, or nil.
-- strict: enemy team, holding a Tool, aiming at us inside shooter_aim_dot, clear line of sight.
local function threat_check(plr, root, strict)
    local char = plr ~= local_player and plr.Character
    local other = char and char:FindFirstChild("HumanoidRootPart")
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if not (other and hum) or hum.Health <= 0 then return nil end
    local to_me = root.Position - other.Position
    local dist = to_me.Magnitude
    if dist < 0.1 or dist >= config.attacker_range then return nil end
    local dot = other.CFrame.LookVector:Dot(to_me.Unit)
    if dot <= (strict and config.shooter_aim_dot or 0.5) then return nil end
    if strict then
        if plr.Team ~= nil and plr.Team == local_player.Team then return nil end
        if not char:FindFirstChildOfClass("Tool") then return nil end
        sight_params.FilterDescendantsInstances = { local_player.Character, char }
        if workspace:Raycast(other.Position, to_me, sight_params) then return nil end
    end
    return other.Position, dist, dot
end

-- best candidate = close and well aimed; returns position, player
local function find_attacker(root, strict)
    local best_pos, best_plr, best_score
    for _, plr in ipairs(Players:GetPlayers()) do
        local pos, dist, dot = threat_check(plr, root, strict)
        if pos then
            local score = dist * (2 - dot)
            if not best_score or score < best_score then best_pos, best_plr, best_score = pos, plr, score end
        end
    end
    return best_pos, best_plr
end

-- Incoming gun remotes: any Player / character / part among the first args that passes the strict threat check
-- is treated as a shooter. The real arg layout of Prison Life's gun remotes is UNVERIFIED: read the
-- "remote ..." lines of the damage log after a hit to see what the game actually sends.
on_remote_args = function(...)
    local character = local_player.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    if not root then return end
    for i = 1, math.min(select("#", ...), 8) do
        local v = select(i, ...)
        if typeof(v) == "Instance" then
            local node, plr = v, nil
            while node and node ~= workspace and node ~= game do
                plr = node:IsA("Player") and node or Players:GetPlayerFromCharacter(node)
                if plr then break end
                node = node.Parent
            end
            if plr and plr ~= local_player and threat_check(plr, root, true) then
                extend_shuffle()
                react_to_shot(plr)
                if config.mark_remote_scan then mark_player(plr, "shot") end
                return
            end
        end
    end
end

-- Always the screen's left/right: the body turns around when you walk backwards, the camera does not.
local function sidestep_axis(root)
    local camera = workspace.CurrentCamera
    return (camera and flat(camera.CFrame.RightVector)) or flat(root.CFrame.RightVector) or Vector3.xAxis
end

-- lost = share of max health already gone (0..1); more lost = farther
local function evade_distance_for(lost)
    local base = config.evade_distance
    local far = math.max(base, math.min(base * config.evade_far_mult, config.evade_max_distance))
    return base + (far - base) * math.clamp(lost or 0, 0, 1)
end

local sim_event = RunService.Heartbeat
pcall(function() sim_event = RunService.PreSimulation end)

-- ===== bullet shuffle =====
-- Only after being shot: once the sidestep lands, fast swaps along the same axis, the first one opposite to the
-- evade. Each swap is an offset from the centre along the axis, so nothing drifts; when it ends you are put
-- back on the centre. With shuffle_random the swap size, timing and side vary, so the pattern cannot be led.
-- The camera is locked to the centre every render frame (see steady_camera). All numbers live in config.
local FOOTING_GRACE = 0.35           -- seconds after leaving the floor that still counts as grounded (hops are airborne)
local HOP_SCALES = { 1, 0.7, 0.45, 0.2 }  -- a blocked swap shrinks to these fractions before the other side is tried
local VEL_BLEND = 28                 -- 1/s, how fast leftover hop velocity bleeds toward what the player steers

local function lift_speed()
    return math.sqrt(2 * workspace.Gravity * math.max(config.shuffle_height, 0))
end

local function kick_up(root)
    if not config.shuffle_hop or config.shuffle_height < 0.05 then return end
    local v = root.AssemblyLinearVelocity
    root.AssemblyLinearVelocity = Vector3.new(v.X, math.max(v.Y, lift_speed()), v.Z)
end

local shuffle_until = 0
local shuffle_off = Vector3.zero -- current hop offset from the centre, world space
local evade_resid = Vector3.zero -- distance of a snap evade the camera has not caught up with yet
local evade_resid_vel = Vector3.zero
local move_from, move_to, move_t = Vector3.zero, nil, 0 -- slide in progress (offsets from the centre)
local evade_moves_left, evade_size = 0, 0 -- the right-then-left evade that opens every dodge
local hop_clock, hop_wait = 0, 0
local cam_y_ref, cam_y_vel = nil, 0 -- smoothed camera height while shuffling
local stable_until, last_ground, last_pos = 0, 0, nil
local shuffle_axis = nil
local balance_hum, balance_saved = nil, nil
local BALANCE_STATES = { Enum.HumanoidStateType.FallingDown, Enum.HumanoidStateType.Ragdoll }

local function restore_balance()
    if balance_hum then
        for state, was in pairs(balance_saved) do
            pcall(balance_hum.SetStateEnabled, balance_hum, state, was)
        end
    end
    balance_hum, balance_saved = nil, nil
end

local function update_balance(hum)
    if not (config.evade and config.stabilize) then
        restore_balance()
    elseif balance_hum ~= hum then
        restore_balance()
        balance_hum, balance_saved = hum, {}
        for _, state in ipairs(BALANCE_STATES) do
            balance_saved[state] = hum:GetStateEnabled(state)
            hum:SetStateEnabled(state, false)
        end
    end
end

-- Only runs for a short window after a hop, so normal physics is left alone otherwise.
-- Horizontal: leftover velocity is blended toward what the player is steering (no pop, no hard zero), then capped.
-- Vertical: a normal hop kick is kept, a collision pop (far above the kick) is thrown away, in between is capped.
local function stabilize(root, hum, dt)
    local v = root.AssemblyLinearVelocity
    local flat_v = Vector3.new(v.X, 0, v.Z)
    local intended = hum.MoveDirection * hum.WalkSpeed
    flat_v = flat_v:Lerp(intended, 1 - math.exp(-VEL_BLEND * math.clamp(dt, 0, 0.1)))
    local limit = math.max(hum.WalkSpeed, 16) * 1.25
    if flat_v.Magnitude > limit then flat_v = flat_v.Unit * limit end

    local y = v.Y
    if hum:GetState() ~= Enum.HumanoidStateType.Jumping then
        local max_up = os.clock() < shuffle_until and lift_speed() + 1 or 10
        if y > max_up * 3 then y = 0 elseif y > max_up then y = max_up end
    end
    root.AssemblyLinearVelocity = Vector3.new(flat_v.X, y, flat_v.Z)
    root.AssemblyAngularVelocity = Vector3.zero
    if root.CFrame.UpVector.Y < 0.9 then
        local look = flat(root.CFrame.LookVector)
        if look then root.CFrame = CFrame.lookAt(root.Position, root.Position + look) end
    end
end

local function release_camera()
    cam_y_ref, cam_y_vel = nil, 0
end

-- critically damped follow: no overshoot, no start jerk, exact for any dt
local function damp(x, v, dt, rate)
    local e = math.exp(-rate * dt)
    local c = v + x * rate
    return (x + c * dt) * e, (v - c * rate * dt) * e
end

-- Runs every frame right after the default camera script has positioned the camera.
-- Subtracts the hop offset (exact, the view stays on the centre) and the unfinished part of a snap evade
-- (eased), so other players see the hops and you see a steady view. The hop height is followed softly.
local function steady_camera(dt)
    local camera = workspace.CurrentCamera
    local character = local_player.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    if not (camera and root) or not config.evade or not config.shuffle_steady_camera then
        evade_resid, evade_resid_vel, cam_y_ref, cam_y_vel = Vector3.zero, Vector3.zero, nil, 0
        return
    end
    dt = math.clamp(dt, 0, 0.1)

    if evade_resid.Magnitude > 0.01 or evade_resid_vel.Magnitude > 0.01 then
        evade_resid, evade_resid_vel = damp(evade_resid, evade_resid_vel, dt, config.cam_evade_rate)
    else
        evade_resid, evade_resid_vel = Vector3.zero, Vector3.zero
    end

    -- the upward kicks come from physics, so they are not part of shuffle_off: follow the height softly instead
    local now = os.clock()
    local y_off = 0
    if now < shuffle_until + 0.3 and shuffle_axis then
        if cam_y_ref == nil then cam_y_ref, cam_y_vel = root.Position.Y, 0 end
        local rel, vel = damp(cam_y_ref - root.Position.Y, cam_y_vel, dt, config.cam_lift_rate)
        cam_y_ref, cam_y_vel = root.Position.Y + rel, vel
        y_off = -rel
    else
        cam_y_ref, cam_y_vel = nil, 0
    end

    local off = Vector3.new(shuffle_off.X + evade_resid.X, y_off + evade_resid.Y, shuffle_off.Z + evade_resid.Z)
    if off.Magnitude > 0.005 then camera.CFrame = camera.CFrame - off end
end

local function shuffle_reset(hum)
    shuffle_until = 0
    evade_moves_left, move_to = 0, nil
    shuffle_off = Vector3.zero
    evade_resid, evade_resid_vel = Vector3.zero, Vector3.zero
    hop_clock, hop_wait = 0, 0
    stable_until, last_pos, shuffle_axis = 0, nil, nil
    release_camera()
end

local function hold_time()
    local lo, hi = config.shuffle_time_min, math.max(config.shuffle_time_min, config.shuffle_time_max)
    return lo + math.random() * (hi - lo)
end

-- more incoming fire while already shuffling keeps it going; never starts a shuffle by itself
extend_shuffle = function()
    local now = os.clock()
    if config.shuffle and now < shuffle_until then shuffle_until = math.max(shuffle_until, now + hold_time()) end
end

-- body-sized sweep, so a hop cannot clip a shoulder into a wall the centre ray misses
local function path_clear(character, from, to)
    ray_params.FilterDescendantsInstances = { character }
    local delta = to - from
    if delta.Magnitude <= 0.05 then return true end
    return workspace:Blockcast(CFrame.new(from), Vector3.new(2, 2, 2), delta + delta.Unit * 0.5, ray_params) == nil
end

-- wall-free path, floor at about the current height, no fence near the landing spot
local function landing_ok(character, from, to)
    if not path_clear(character, from, to) then return false end
    local down = Vector3.new(0, -config.ground_check, 0)
    local here = workspace:Raycast(from, down, ray_params)
    local there = workspace:Raycast(to, down, ray_params)
    if not (here and there) then return false end
    if math.abs(there.Distance - here.Distance) > config.max_step_height then return false end
    if config.hazard_guard then
        local _, d = nearest_hazard(to)
        if d <= config.hazard_margin then return false end
    end
    return true
end

-- returns the new offset from the centre, or nil if that side is blocked
local function pick_hop(character, root, sign, size)
    local base = root.Position - shuffle_off
    for _, scale in ipairs(HOP_SCALES) do
        local offset = shuffle_axis * (sign * size * scale)
        if landing_ok(character, root.Position, base + offset) then return offset end
    end
    return nil
end

-- kick = true adds the upward hop; swaps that happen mid-air only move sideways
local function hop_to(root, new_off, kick)
    local delta = new_off - shuffle_off
    if delta.Magnitude < 0.01 then return end
    root.CFrame = root.CFrame + delta
    shuffle_off = new_off
    if kick then kick_up(root) end
end

local function shuffle_step(character, dt)
    local root = character:FindFirstChild("HumanoidRootPart")
    local hum = character:FindFirstChildOfClass("Humanoid")
    if not (root and hum) or hum.Health <= 0 then
        shuffle_reset(hum)
        return
    end
    local now = os.clock()
    update_balance(hum)

    -- the game moved us (arrest, spawn, vehicle): the old offset no longer means anything
    if last_pos and (root.Position - last_pos).Magnitude > math.max(25, config.shuffle_size * 3) then
        shuffle_off, evade_resid, evade_resid_vel = Vector3.zero, Vector3.zero, Vector3.zero
        move_to = nil
    end
    if hum.FloorMaterial ~= Enum.Material.Air then last_ground = now end

    local state = hum:GetState()
    local footing = not hum.Sit and now - last_ground < FOOTING_GRACE
        and state ~= Enum.HumanoidStateType.Climbing and state ~= Enum.HumanoidStateType.Swimming

    if move_to then
        -- eased slide toward the chosen spot
        move_t = move_t + dt
        local a = math.clamp(move_t / math.max(config.move_time, 1e-3), 0, 1)
        hop_to(root, move_from:Lerp(move_to, a * a * a * (a * (a * 6 - 15) + 10)), false)
        stable_until = now + 0.35
        if a >= 1 then move_to = nil end
    elseif not (config.evade and now < shuffle_until and footing) then
        evade_moves_left = 0
        if shuffle_off.Magnitude > 0.01 then
            if not hum.Sit and path_clear(character, root.Position, root.Position - shuffle_off) then
                move_from, move_to, move_t = shuffle_off, Vector3.zero, 0
            else
                shuffle_off = Vector3.zero -- walking back would clip geometry, so this spot is the new centre
            end
        end
    else
        hop_clock = hop_clock + dt
        if hop_clock >= hop_wait and (evade_moves_left > 0 or config.shuffle) then
            hop_clock = 0
            local sign, size, hold, target
            if evade_moves_left > 0 then
                sign = evade_moves_left == 2 and 1 or -1 -- right, then left
                size = evade_size
                hold = sign > 0 and config.hold_right or config.hold_left
                target = pick_hop(character, root, sign, size)
            else
                -- random spot left or right of the centre; skip ones too close to where we already are
                hold = config.hold_right + math.random() * 0.04
                for _ = 1, 4 do
                    sign = math.random() < 0.5 and -1 or 1
                    size = config.shuffle_size * (0.3 + math.random() * 0.7)
                    target = pick_hop(character, root, sign, size)
                    if target and (target - shuffle_off).Magnitude >= config.shuffle_size * 0.5 then break end
                end
            end

            if target then
                if evade_moves_left == 2 then
                    hop_to(root, target, false) -- the first move is instant
                else
                    move_from, move_to, move_t = shuffle_off, target, 0
                    if evade_moves_left == 0 and hum.FloorMaterial ~= Enum.Material.Air then kick_up(root) end
                end
                stable_until = now + 0.35
            end
            evade_moves_left = math.max(evade_moves_left - 1, 0)
            hop_wait = hold -- the clock stops while sliding, so this is time spent standing on the spot
        end
    end

    if config.stabilize and not hum.Sit and now < stable_until then stabilize(root, hum, dt) end
    last_pos = root.Position
end

-- Every health loss: right (next frame), left, then the hop shuffle. More health lost = wider evade.
-- All moves are offsets from one centre, so a new hit restarts the sequence without drifting.
local function sidestep(character, root, lost, damage)
    -- timings for this dodge only: the saved speed choice is not changed
    local hum = character:FindFirstChildOfClass("Humanoid")
    local low = config.low_boost and hum ~= nil and hum.Health <= hum.MaxHealth * config.low_boost_at / 100
    config.move_time, config.hold_right, config.hold_left = table.unpack(SPEEDS[low and "fast" or config.speed])
    shuffle_axis = sidestep_axis(root)
    evade_moves_left, evade_size = 2, evade_distance_for(lost)
    hop_clock, hop_wait, last_pos = 0, 0, nil
    local moves = config.hold_right + config.hold_left + config.move_time + 0.05
    shuffle_until = os.clock() + moves + (config.shuffle and hold_time() or 0)
    log(string.format("evade: %.1f studs each way, %.0f%% health lost, -%.1f HP",
        evade_size, (lost or 0) * 100, damage or 0))
end

-- a detected shot (hit or miss): show it, and start moving right away if not already dodging
react_to_shot = function(plr)
    flash_alert("SHOT: " .. plr.DisplayName)
    if not (config.evade and config.dodge_shots) or os.clock() < shuffle_until then return end
    local character = local_player.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    local hum = character and character:FindFirstChildOfClass("Humanoid")
    if root and hum and hum.Health > 0 then
        sidestep(character, root, 1 - hum.Health / math.max(hum.MaxHealth, 1), 0)
    end
end

local function protect(character)
    clear_char_connections()
    last_safe_cframe = nil
    shuffle_reset(nil)
    refresh_touch()
    table.insert(char_connections, sim_event:Connect(function(dt)
        shuffle_step(character, dt)
    end))

    local humanoid = character:WaitForChild("Humanoid", 10)
    if not humanoid then return end

    local last_health = humanoid.Health

    table.insert(char_connections, humanoid.HealthChanged:Connect(function(health)
        local damage = last_health - health
        if damage > 0 then
            local root = character:FindFirstChild("HumanoidRootPart")
            local part, dist = nil, math.huge
            if root then part, dist = nearest_hazard(root.Position) end
            log(string.format("health %.1f -> %.1f (-%.1f) | nearest %s %.1f studs",
                last_health, health, damage, part and part.Name or "none", dist))
            dump_recent_remotes()
            flash_alert(string.format("HIT  -%.0f", damage))
            if config.mark_shooters and root and dist > config.hazard_margin + 2 then
                local _, shooter = find_attacker(root, true)
                if shooter then mark_player(shooter, "hit") end
            end
            if config.evade and root and health > 0 then
                local lost = 1 - health / math.max(humanoid.MaxHealth, 1)
                sidestep(character, root, lost, damage)
            end
        end
        last_health = health
    end))

    table.insert(char_connections, humanoid.Died:Connect(function()
        log("died")
        shuffle_reset(humanoid)
    end))
end

local function apply_evade(enabled)
    config.evade = enabled
    refresh_touch()
end

-- ===== hazard guard =====
keep(RunService.Heartbeat:Connect(function()
    local character = local_player.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    if not (root and humanoid) or humanoid.Health <= 0 then return end

    refresh_touch()
    local hazard_ok = true
    if config.hazard_guard then
        local _, dist = nearest_hazard(root.Position)
        hazard_ok = dist > config.hazard_margin
    end

    if hazard_ok then
        if humanoid.FloorMaterial ~= Enum.Material.Air then
            last_safe_cframe = root.CFrame - shuffle_off
        end
    elseif last_safe_cframe then
        root.AssemblyLinearVelocity = Vector3.zero
        root.CFrame = last_safe_cframe + Vector3.new(0, 5, 0)
        shuffle_off = Vector3.zero
    end
end))

-- ===== killfeed watcher =====
task.spawn(function()
    local folder = ReplicatedStorage:WaitForChild(config.killfeed_folder_name, 10)
    if not folder then return end
    keep(folder.ChildAdded:Connect(function(child)
        local text = child.Name
        if text:find(local_player.Name, 1, true) or text:find(local_player.DisplayName, 1, true) then
            log("killfeed:", text)
        end
    end))
end)

-- ===== clipboard =====
local function copy_text(text)
    local copy_fn = setclipboard or toclipboard or (Clipboard and Clipboard.set)
    if not copy_fn then return false end
    return (pcall(copy_fn, text))
end

-- ===== UI helpers =====
local function make(class, props, parent)
    local inst = Instance.new(class)
    for k, v in pairs(props) do inst[k] = v end
    inst.Parent = parent
    return inst
end

local function tween(inst, props, time)
    TweenService:Create(inst, TweenInfo.new(time or 0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props):Play()
end

local function corner(parent, radius)
    return make("UICorner", { CornerRadius = UDim.new(0, radius) }, parent)
end

local function soft_stroke(parent)
    return make("UIStroke", { Color = theme.grey, Thickness = 1, Transparency = 0.7 }, parent)
end

local function is_pointer(input)
    return input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch
end

local function orderer()
    local n = 0
    return function() n = n + 1 return n end
end

local gui_parent = (gethui and gethui()) or game:GetService("CoreGui")
if not pcall(function() return gui_parent.Name end) then
    gui_parent = local_player:WaitForChild("PlayerGui")
end

local old_gui = gui_parent:FindFirstChild("StaticHUB")
if old_gui then old_gui:Destroy() end

local screen_gui = make("ScreenGui", {
    Name = "StaticHUB", ResetOnSpawn = false, ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, gui_parent)

-- ===== shooter marks =====
-- Highlight: flat red fill + red outline, always on top, so the whole body shows red through walls.
-- Parented to the hidden GUI container with Adornee; falls back to the character if that container is PlayerGui.
-- Rendering of Highlights from that container is UNVERIFIED on Delta: use "Test mark" on the Mark tab.
local MARK_COLOR = Color3.fromRGB(255, 0, 0)
local MARK_NAME = "StaticHUB_mark"
local marks = {}   -- [Player] = { expires, character, highlight, tag, label }
local mark_in_gui = gui_parent ~= local_player:FindFirstChild("PlayerGui")

local function clear_mark(plr)
    local m = marks[plr]
    if not m then return end
    marks[plr] = nil
    if m.highlight then m.highlight:Destroy() end
    if m.tag then m.tag:Destroy() end
end

local function build_mark(plr, character)
    local m = marks[plr]
    if m.highlight then m.highlight:Destroy() end
    if m.tag then m.tag:Destroy() end
    m.character = character

    local highlight = make("Highlight", {
        Name = MARK_NAME, Adornee = character, FillColor = MARK_COLOR, OutlineColor = MARK_COLOR,
        FillTransparency = 0, OutlineTransparency = 0, DepthMode = Enum.HighlightDepthMode.AlwaysOnTop,
    }, mark_in_gui and gui_parent or character)
    m.highlight = highlight

    local anchor = character:FindFirstChild("Head") or character:FindFirstChild("HumanoidRootPart")
    local tag = make("BillboardGui", {
        Name = MARK_NAME, Adornee = anchor, AlwaysOnTop = true, ResetOnSpawn = false,
        Size = UDim2.fromOffset(170, 22), StudsOffset = Vector3.new(0, 2.8, 0),
    }, mark_in_gui and gui_parent or character)
    m.label = make("TextLabel", {
        Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Font = Enum.Font.GothamBold, TextSize = 13,
        TextColor3 = WHITE, TextStrokeColor3 = MARK_COLOR, TextStrokeTransparency = 0, Text = plr.DisplayName,
    }, tag)
    m.tag = tag
end

mark_player = function(plr, reason)
    if not config.mark_shooters or plr == local_player then return end
    local character = plr.Character
    if not character then return end
    local m = marks[plr]
    if not m then
        m = {}
        marks[plr] = m
    end
    m.expires = os.clock() + config.mark_duration
    if m.character ~= character then build_mark(plr, character) end
    log("marked", plr.Name, reason)
end

keep(RunService.Heartbeat:Connect(function()
    if next(marks) == nil then return end
    local now = os.clock()
    local mine = local_player.Character
    local my_root = mine and mine:FindFirstChild("HumanoidRootPart")
    for plr, m in pairs(marks) do
        local character = plr.Character
        local hum = character and character:FindFirstChildOfClass("Humanoid")
        if now >= m.expires or not plr.Parent or not (hum and hum.Health > 0) then
            clear_mark(plr)
        else
            if m.character ~= character then build_mark(plr, character) end
            local their_root = character:FindFirstChild("HumanoidRootPart")
            if m.label and my_root and their_root then
                m.label.Text = string.format("%s  %d studs", plr.DisplayName,
                    math.floor((their_root.Position - my_root.Position).Magnitude))
            end
        end
    end
end))

-- ===== swipe guard =====
-- One tracker watches EVERY pointer press, wherever it landed. A press that ever travels past TAP_SLOP is a
-- swipe for good: it can never fire a button, toggle, tab or slider, even if it ends back where it started.
-- After any swipe, presses are ignored for SWIPE_QUIET seconds, and while a page is still scrolling
-- (momentum) nothing on it reacts. The Lock pill disables page widgets completely.
local TAP_SLOP = 10             -- px of travel that turns a press into a swipe
local SCROLL_QUIET = 0.15       -- seconds a page must be still before a press on it counts
local ui_locked = false
local gestures = setmetatable({}, { __mode = "k" })
local scroll_stamp = setmetatable({}, { __mode = "k" })

local function note_move(g, pos)
    if (pos - g.start).Magnitude > TAP_SLOP then g.swipe = true end
end

keep(UserInputService.InputBegan:Connect(function(input)
    if is_pointer(input) then
        gestures[input] = {
            start = input.Position, t0 = os.clock(), swipe = false,
            mouse = input.UserInputType == Enum.UserInputType.MouseButton1,
        }
    end
end))

keep(UserInputService.InputChanged:Connect(function(input)
    local t = input.UserInputType
    if t == Enum.UserInputType.Touch then
        local g = gestures[input]
        if g then note_move(g, input.Position) end
    elseif t == Enum.UserInputType.MouseMovement then
        for _, g in pairs(gestures) do
            if g.mouse and not g.done then note_move(g, input.Position) end
        end
    end
end))

keep(UserInputService.InputEnded:Connect(function(input)
    local g = gestures[input]
    if g then
        note_move(g, input.Position)
        g.done = true
        -- the mouse reuses one InputObject: only drop the gesture this release belongs to
        task.delay(0.5, function()
            if gestures[input] == g then gestures[input] = nil end
        end)
    end
end))

local function scroll_idle(page)
    return not page or (os.clock() - (scroll_stamp[page] or 0)) > SCROLL_QUIET
end

local function press_allowed(page)
    if page and ui_locked then return false end
    return scroll_idle(page)
end

-- Buttons are real TextButtons: Roblox's own Activated handles touch, mouse and gamepad and is cancelled when
-- the press turns into a scroll. Only the Lock pill and scroll momentum are filtered here.
local function on_tap(gui, callback, page)
    gui.Activated:Connect(function()
        if press_allowed(page) then callback() end
    end)
end

local function make_hit(row)
    return make("TextButton", {
        Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "", AutoButtonColor = false, ZIndex = 5,
    }, row)
end

-- drag `frame` by `handle` only, clamped to the screen
local function make_draggable(handle, frame)
    local dragging, drag_input, drag_start, start_offset = false, nil, nil, nil
    handle.InputBegan:Connect(function(input)
        if is_pointer(input) then
            dragging, drag_input, drag_start = true, input, input.Position
            start_offset = frame.AbsolutePosition - screen_gui.AbsolutePosition
        end
    end)
    keep(UserInputService.InputChanged:Connect(function(input)
        if not dragging then return end
        if input == drag_input or input.UserInputType == Enum.UserInputType.MouseMovement then
            local d = input.Position - drag_start
            local max_x = math.max(screen_gui.AbsoluteSize.X - frame.AbsoluteSize.X, 0)
            local max_y = math.max(screen_gui.AbsoluteSize.Y - frame.AbsoluteSize.Y, 0)
            frame.Position = UDim2.fromOffset(
                math.clamp(start_offset.X + d.X, 0, max_x),
                math.clamp(start_offset.Y + d.Y, 0, max_y))
        end
    end))
    keep(UserInputService.InputEnded:Connect(function(input)
        if dragging and input == drag_input then dragging = false end
    end))
end

-- ===== quick panel: Evade, Menu, presets =====
local quick = make("CanvasGroup", {
    Size = UDim2.fromOffset(204, 116), Position = UDim2.fromOffset(16, 70),
    BackgroundColor3 = theme.bg, BorderSizePixel = 0,
}, screen_gui)
corner(quick, 12)
make("UIStroke", { Color = theme.header_top, Thickness = 1.5, Transparency = 0.35 }, quick)

local grip = make("TextLabel", {
    Size = UDim2.fromOffset(30, 34), Position = UDim2.fromOffset(6, 6), BackgroundColor3 = theme.panel,
    BorderSizePixel = 0, Text = "::", Font = Enum.Font.GothamBold, TextSize = 16, TextColor3 = theme.text_dim,
}, quick)
corner(grip, 8)

local evade_pill = make("TextButton", {
    AutoButtonColor = false,
    Size = UDim2.fromOffset(96, 34), Position = UDim2.fromOffset(42, 6), BorderSizePixel = 0,
    BackgroundColor3 = theme.panel, Text = "", Font = Enum.Font.GothamBold, TextSize = 13,
    TextColor3 = theme.text_dim,
}, quick)
corner(evade_pill, 8)

local menu_pill = make("TextButton", {
    AutoButtonColor = false,
    Size = UDim2.fromOffset(54, 34), Position = UDim2.fromOffset(144, 6), BorderSizePixel = 0,
    BackgroundColor3 = theme.panel, Text = "Menu", Font = Enum.Font.GothamMedium, TextSize = 12,
    TextColor3 = theme.text,
}, quick)
corner(menu_pill, 8)

make_draggable(grip, quick)

local function render_quick()
    local on = config.evade
    evade_pill.Text = on and "Evade ON" or "Evade OFF"
    tween(evade_pill, {
        BackgroundColor3 = on and theme.accent or theme.panel,
        TextColor3 = on and theme.text_dark or theme.text_dim,
    })
end

keep(RunService.Heartbeat:Connect(function()
    local text = not config.evade and "Evade OFF" or (os.clock() < shuffle_until and "DODGING" or "Evade ON")
    if evade_pill.Text ~= text then evade_pill.Text = text end
end))

local function set_evade(value)
    apply_evade(value)
    render_quick()
    save_soon()
end
sync.evade = set_evade
render_quick()
on_tap(evade_pill, function() set_evade(not config.evade) end)

-- one way only: pressing it again never turns anything back on
local function panic()
    set_evade(false)
    if sync.mark_shooters then sync.mark_shooters(false) end
    for plr in pairs(marks) do clear_mark(plr) end
end

local panic_button = make("TextButton", {
    AutoButtonColor = false, Size = UDim2.fromOffset(94, 28), Position = UDim2.fromOffset(104, 80),
    BackgroundColor3 = theme.panel, BorderSizePixel = 0, Text = "PANIC",
    Font = Enum.Font.GothamBold, TextSize = 12, TextColor3 = theme.text,
}, quick)
corner(panic_button, 7)
on_tap(panic_button, panic)

local shuffle_button = make("TextButton", {
    AutoButtonColor = false, Size = UDim2.fromOffset(94, 28), Position = UDim2.fromOffset(6, 80),
    BackgroundColor3 = theme.accent, BorderSizePixel = 0, Text = "Shuffle",
    Font = Enum.Font.GothamBold, TextSize = 12, TextColor3 = theme.text_dark,
}, quick)
corner(shuffle_button, 7)

local alert = make("TextLabel", {
    AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.28, 0), Size = UDim2.fromOffset(260, 30),
    BackgroundTransparency = 1, Font = Enum.Font.GothamBold, TextSize = 20, TextColor3 = Color3.fromRGB(255, 60, 60),
    TextStrokeColor3 = WHITE, TextStrokeTransparency = 0, Text = "", Visible = false,
}, screen_gui)
local alert_id = 0
flash_alert = function(text)
    alert_id = alert_id + 1
    local id = alert_id
    alert.Text, alert.Visible = text, true
    task.delay(0.6, function()
        if id == alert_id then alert.Visible = false end
    end)
end

-- arrow in the middle of the screen: which side of the dodge centre you are on
local indicator = make("TextLabel", {
    AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.62, 0), Size = UDim2.fromOffset(60, 36),
    BackgroundTransparency = 1, Font = Enum.Font.GothamBold, TextSize = 30, TextColor3 = WHITE,
    TextStrokeColor3 = GREY, TextStrokeTransparency = 0, Text = "", Visible = false,
}, screen_gui)
keep(RunService.RenderStepped:Connect(function()
    local camera = workspace.CurrentCamera
    local side = camera and shuffle_off:Dot(camera.CFrame.RightVector) or 0
    indicator.Visible = config.indicator and config.evade and math.abs(side) > 0.5
    if indicator.Visible then indicator.Text = side > 0 and ">>" or "<<" end
end))

-- presets (UNCALIBRATED starting values); the active one is detected from the current settings
local PRESETS = {
    small  = { evade_distance = 5 },
    medium = { evade_distance = 8 },
    high   = { evade_distance = 12 },
}
local preset_ids = { "small", "medium", "high" }
local preset_text = { small = "Small", medium = "Med", high = "High" }
local preset_buttons = {}

local function preset_matches(preset)
    for key, value in pairs(preset) do
        local cur = config[key]
        if type(value) == "number" then
            if type(cur) ~= "number" or math.abs(cur - value) > 1e-6 then return false end
        elseif cur ~= value then
            return false
        end
    end
    return true
end

refresh_presets = function()
    for id, button in pairs(preset_buttons) do
        local on = preset_matches(PRESETS[id])
        tween(button, {
            BackgroundColor3 = on and theme.accent or theme.panel,
            TextColor3 = on and theme.text_dark or theme.text_dim,
        })
    end
end

local function apply_preset(id)
    for key, value in pairs(PRESETS[id]) do
        if sync[key] then sync[key](value) else config[key] = value end
    end
    save_soon()
end

for i, id in ipairs(preset_ids) do
    local button = make("TextButton", {
        AutoButtonColor = false,
        Size = UDim2.fromOffset(62, 28), Position = UDim2.fromOffset(6 + (i - 1) * 65, 46),
        BackgroundColor3 = theme.panel, BorderSizePixel = 0, Text = preset_text[id],
        Font = Enum.Font.GothamMedium, TextSize = 11, TextColor3 = theme.text_dim,
    }, quick)
    corner(button, 7)
    preset_buttons[id] = button
    on_tap(button, function() apply_preset(id) end)
end

-- ===== Menu window =====
local viewport = (workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize) or Vector2.new(800, 400)
local menu_height = math.clamp(math.floor((viewport.Y - 56) / config.ui_scale), 260, 320)
local landscape = viewport.X >= 560

local main = make("CanvasGroup", {
    Size = UDim2.fromOffset(330, menu_height),
    Position = landscape and UDim2.fromOffset(232, 6) or UDim2.fromOffset(12, 192),
    BackgroundColor3 = theme.bg, BorderSizePixel = 0,
}, screen_gui)
make("UIScale", { Scale = config.ui_scale }, main)
corner(main, 14)
make("UIStroke", { Color = theme.header_top, Thickness = 1.5, Transparency = 0.35 }, main)

local header = make("Frame", {
    Size = UDim2.new(1, -12, 0, 50), Position = UDim2.fromOffset(6, 6), BackgroundColor3 = theme.white, BorderSizePixel = 0,
}, main)
corner(header, 11)
make("UIGradient", {
    Color = ColorSequence.new(theme.header_top, theme.header_bottom), Rotation = 90,
}, header)
make("TextLabel", {
    Size = UDim2.new(1, -140, 0, 24), Position = UDim2.fromOffset(14, 7),
    BackgroundTransparency = 1, Text = config.hub_name, Font = Enum.Font.GothamBold,
    TextSize = 18, TextColor3 = theme.white, TextXAlignment = Enum.TextXAlignment.Left,
}, header)
make("TextLabel", {
    Size = UDim2.new(1, -140, 0, 14), Position = UDim2.fromOffset(14, 30),
    BackgroundTransparency = 1, Text = "v24  |  Prison Life", Font = Enum.Font.Gotham,
    TextSize = 11, TextColor3 = theme.silver, TextXAlignment = Enum.TextXAlignment.Left,
}, header)

local lock_pill = make("TextButton", {
    AutoButtonColor = false,
    Size = UDim2.fromOffset(60, 28), Position = UDim2.new(1, -106, 0, 11), BorderSizePixel = 0,
    BackgroundColor3 = theme.bg, Text = "Lock", Font = Enum.Font.GothamMedium, TextSize = 12,
    TextColor3 = theme.text_dim,
}, header)
corner(lock_pill, 8)

local close_button = make("TextButton", {
    AutoButtonColor = false,
    Size = UDim2.fromOffset(34, 28), Position = UDim2.new(1, -42, 0, 11), BorderSizePixel = 0,
    BackgroundColor3 = theme.bg, Text = "-", Font = Enum.Font.GothamBold, TextSize = 20,
    TextColor3 = theme.text_dim,
}, header)
corner(close_button, 8)

make_draggable(header, main)

local function render_lock()
    lock_pill.Text = ui_locked and "Locked" or "Lock"
    tween(lock_pill, {
        BackgroundColor3 = ui_locked and theme.accent or theme.bg,
        TextColor3 = ui_locked and theme.text_dark or theme.text_dim,
    })
end
on_tap(lock_pill, function()
    ui_locked = not ui_locked
    render_lock()
end)

-- tabs + pages
local tab_names = { "Evade", "Mark", "Misc" }
local tab_bar = make("Frame", {
    Size = UDim2.new(1, -24, 0, 36), Position = UDim2.fromOffset(12, 64), BackgroundColor3 = theme.panel,
    BorderSizePixel = 0,
}, main)
corner(tab_bar, 11)
soft_stroke(tab_bar)
make("UIPadding", {
    PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4),
    PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4),
}, tab_bar)
make("UIListLayout", {
    FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder,
}, tab_bar)

local page_holder = make("Frame", {
    Size = UDim2.new(1, -24, 1, -116), Position = UDim2.fromOffset(12, 108), BackgroundTransparency = 1,
}, main)

local pages, tab_buttons = {}, {}
local on_tab_selected = {}

local function select_tab(name)
    for n, page in pairs(pages) do
        page.Visible = (n == name)
        page.ScrollingEnabled = true   -- failsafe in case a slider drag never got its release
    end
    for n, button in pairs(tab_buttons) do
        local on = (n == name)
        tween(button, {
            BackgroundColor3 = on and theme.accent or theme.panel,
            TextColor3 = on and theme.text_dark or theme.text_dim,
        })
    end
    if on_tab_selected[name] then on_tab_selected[name]() end
end

for i, name in ipairs(tab_names) do
    local n = #tab_names
    local button = make("TextButton", {
        AutoButtonColor = false,
        Size = UDim2.new(1 / n, -4 * (n - 1) / n, 1, 0), BackgroundColor3 = theme.panel, BorderSizePixel = 0,
        Text = name, Font = Enum.Font.GothamMedium, TextSize = 11, TextColor3 = theme.text_dim, LayoutOrder = i,
    }, tab_bar)
    corner(button, 8)
    tab_buttons[name] = button

    local page = make("ScrollingFrame", {
        Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0,
        ScrollBarThickness = 4, ScrollBarImageColor3 = theme.header_top,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        AutomaticCanvasSize = Enum.AutomaticSize.Y, CanvasSize = UDim2.new(), Visible = false,
    }, page_holder)
    make("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, page)
    make("UIPadding", { PaddingRight = UDim.new(0, 8), PaddingBottom = UDim.new(0, 16) }, page)
    pages[name] = page
    page:GetPropertyChangedSignal("CanvasPosition"):Connect(function() scroll_stamp[page] = os.clock() end)

    on_tap(button, function() select_tab(name) end)
end

-- Widgets are plain frames/labels (never buttons) grouped in cards, so a swipe always scrolls the page.
local function make_section(page, order, text)
    local label = make("TextLabel", {
        Size = UDim2.new(1, 0, 0, 22), BackgroundTransparency = 1, Text = string.upper(text),
        Font = Enum.Font.GothamBold, TextSize = 10, TextColor3 = theme.grey,
        TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Bottom,
        LayoutOrder = order,
    }, page)
    make("UIPadding", { PaddingLeft = UDim.new(0, 12), PaddingBottom = UDim.new(0, 2) }, label)
    local bar = make("Frame", {
        Size = UDim2.fromOffset(3, 10), Position = UDim2.new(0, -9, 1, -11), BorderSizePixel = 0,
        BackgroundColor3 = theme.accent,
    }, label)
    corner(bar, 2)
    return label
end

local function make_note(page, order, text, height)
    local label = make("TextLabel", {
        Size = UDim2.new(1, 0, 0, height or 32), BackgroundTransparency = 1, Text = text,
        Font = Enum.Font.Gotham, TextSize = 11, TextColor3 = theme.text_dim,
        TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
        TextWrapped = true, LayoutOrder = order,
    }, page)
    make("UIPadding", { PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4) }, label)
    return label
end

local function new_card(page, order)
    local frame = make("Frame", {
        Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundColor3 = theme.panel, BorderSizePixel = 0, LayoutOrder = order,
    }, page)
    corner(frame, 12)
    soft_stroke(frame)
    make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder }, frame)
    return { frame = frame, page = page, n = 0 }
end

local function row_base(card, height)
    card.n = card.n + 1
    local row = make("Frame", {
        Size = UDim2.new(1, 0, 0, height), BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = card.n,
    }, card.frame)
    if card.n > 1 then
        make("Frame", {
            Size = UDim2.new(1, -28, 0, 1), Position = UDim2.fromOffset(14, 0), BorderSizePixel = 0,
            BackgroundColor3 = theme.grey, BackgroundTransparency = 0.8,
        }, row)
    end
    return row
end

local function row_label(row, text, width_trim)
    return make("TextLabel", {
        Size = UDim2.new(1, -(width_trim or 28), 0, 18), Position = UDim2.fromOffset(14, 8),
        BackgroundTransparency = 1, Text = text, Font = Enum.Font.GothamMedium, TextSize = 13,
        TextColor3 = theme.text, TextXAlignment = Enum.TextXAlignment.Left,
    }, row)
end

local function make_toggle(card, label, initial, on_change)
    local row = row_base(card, 44)
    local text = row_label(row, label, 80)
    text.Position = UDim2.fromOffset(14, 13)
    local pill = make("Frame", {
        Size = UDim2.fromOffset(42, 24), Position = UDim2.new(1, -56, 0.5, -12),
        BackgroundColor3 = theme.off, BorderSizePixel = 0,
    }, row)
    corner(pill, 12)
    local knob = make("Frame", {
        Size = UDim2.fromOffset(20, 20), Position = UDim2.fromOffset(2, 2),
        BackgroundColor3 = theme.knob, BorderSizePixel = 0,
    }, pill)
    corner(knob, 10)
    make("UIStroke", { Color = theme.grey, Thickness = 1, Transparency = 0.4 }, knob)

    local state = initial
    local function render()
        tween(pill, { BackgroundColor3 = state and theme.accent or theme.off })
        tween(knob, { Position = state and UDim2.fromOffset(20, 2) or UDim2.fromOffset(2, 2) })
    end
    local function set(value)
        state = value
        render()
        on_change(state)
        save_soon()
    end
    render()
    on_tap(make_hit(row), function() set(not state) end, card.page)
    return set, function() return state end
end

local function make_segmented(card, label, options, initial, on_change)
    local row = row_base(card, 70)
    row_label(row, label)
    local holder = make("Frame", {
        Size = UDim2.new(1, -28, 0, 28), Position = UDim2.fromOffset(14, 34), BackgroundTransparency = 1,
    }, row)
    make("UIListLayout", {
        FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder,
    }, holder)

    local buttons, current = {}, initial
    local function render()
        for id, button in pairs(buttons) do
            local on = (id == current)
            tween(button, {
                BackgroundColor3 = on and theme.accent or theme.bg,
                TextColor3 = on and theme.text_dark or theme.text_dim,
            })
        end
    end
    local n = #options
    for i, option in ipairs(options) do
        local button = make("TextButton", {
        AutoButtonColor = false,
            Size = UDim2.new(1 / n, -4 * (n - 1) / n, 1, 0), BackgroundColor3 = theme.bg, BorderSizePixel = 0,
            Text = option.text, Font = Enum.Font.GothamMedium, TextSize = 12, TextColor3 = theme.text_dim,
            LayoutOrder = i,
        }, holder)
        corner(button, 7)
        buttons[option.id] = button
        on_tap(button, function()
            current = option.id
            render()
            on_change(current)
            save_soon()
        end, card.page)
    end
    render()
    return function(id) current = id render() on_change(id) save_soon() end
end

-- The slider moves only by a deliberate horizontal drag, and it moves RELATIVE to where the finger first was:
-- no jump on press, no tap-to-set. A vertical or diagonal swipe is handed straight back to the page scroll.
local function make_slider(card, label, min, max, step, initial, fmt, on_change)
    local page = card.page
    local row = row_base(card, 58)
    row_label(row, label).Size = UDim2.new(0.6, -14, 0, 18)
    local value_label = make("TextLabel", {
        Size = UDim2.new(0.4, -14, 0, 18), Position = UDim2.new(0.6, 0, 0, 8), BackgroundTransparency = 1,
        Text = "", Font = Enum.Font.GothamBold, TextSize = 12, TextColor3 = theme.accent,
        TextXAlignment = Enum.TextXAlignment.Right,
    }, row)
    local track = make("Frame", {
        Size = UDim2.new(1, -28, 0, 6), Position = UDim2.new(0, 14, 0, 40),
        BackgroundColor3 = theme.off, BorderSizePixel = 0,
    }, row)
    corner(track, 3)
    local fill = make("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = theme.accent, BorderSizePixel = 0 }, track)
    corner(fill, 3)
    local knob = make("Frame", {
        Size = UDim2.fromOffset(18, 18), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0, 0.5),
        BackgroundColor3 = theme.knob, BorderSizePixel = 0,
    }, track)
    corner(knob, 9)
    make("UIStroke", { Color = theme.grey, Thickness = 1, Transparency = 0.2 }, knob)
    local hit = make("Frame", {
        Size = UDim2.new(1, 0, 0, 34), Position = UDim2.new(0, 0, 0, 24), BackgroundTransparency = 1,
        BorderSizePixel = 0,
    }, row)

    local value = initial
    local function render(v)
        value = v
        local a = (v - min) / (max - min)
        fill.Size = UDim2.fromScale(a, 1)
        knob.Position = UDim2.fromScale(a, 0.5)
        value_label.Text = string.format(fmt, v)
    end
    local function apply_a(a)
        local v = math.clamp(math.floor((min + a * (max - min)) / step + 0.5) * step, min, max)
        if v ~= value then
            render(v)
            on_change(v)
            save_soon()
        end
    end

    local press, x0, y0, base_a, dragging = nil, 0, 0, 0, false
    hit.InputBegan:Connect(function(input)
        if is_pointer(input) and press_allowed(page) then
            press, dragging = input, false
            x0, y0 = input.Position.X, input.Position.Y
        end
    end)
    keep(UserInputService.InputChanged:Connect(function(input)
        if not press then return end
        if not (input == press or input.UserInputType == Enum.UserInputType.MouseMovement) then return end
        local dx, dy = input.Position.X - x0, input.Position.Y - y0
        if not dragging then
            if math.abs(dy) > 8 and math.abs(dy) > math.abs(dx) * 0.7 then
                press = nil   -- vertical intent: it is a scroll, leave it alone
                return
            end
            if math.abs(dx) >= 12 and math.abs(dx) > math.abs(dy) * 2.2 then
                dragging = true
                page.ScrollingEnabled = false
                x0 = input.Position.X
                base_a = (value - min) / (max - min)
                dx = 0
            else
                return
            end
        end
        apply_a(math.clamp(base_a + dx / math.max(track.AbsoluteSize.X, 1), 0, 1))
    end))
    keep(UserInputService.InputEnded:Connect(function(input)
        if press and input == press then
            if dragging then page.ScrollingEnabled = true end
            press, dragging = nil, false
        end
    end))

    render(initial)
    return function(v) render(v) on_change(v) save_soon() end
end

local function make_button(page, order, text, primary, callback)
    local button = make("TextButton", {
        AutoButtonColor = false,
        Size = UDim2.new(1, 0, 0, 40), BackgroundColor3 = primary and theme.accent or theme.panel,
        BorderSizePixel = 0, Text = text, Font = Enum.Font.GothamBold, TextSize = 13,
        TextColor3 = primary and theme.text_dark or theme.text, LayoutOrder = order,
    }, page)
    corner(button, 12)
    if not primary then soft_stroke(button) end
    on_tap(button, function() callback(button) end, page)
    return button
end

-- ===== tab helpers: one widget per config key, registered in `sync` so Reset restores it =====
local function toggle_for(card, label, key)
    sync[key] = (make_toggle(card, label, config[key], function(v) config[key] = v end))
end
local function slider_for(card, label, key, min, max, step, fmt)
    sync[key] = make_slider(card, label, min, max, step, config[key], fmt, function(v) config[key] = v end)
end

-- ===== Evade tab =====
local o = orderer()
make_section(pages.Evade, o(), "Distance")
local card = new_card(pages.Evade, o())
slider_for(card, "Distance (full health)", "evade_distance", 3, 20, 0.5, "%.1f studs")
slider_for(card, "Far multiplier (near 0 HP)", "evade_far_mult", 1, 6, 0.25, "x%.2f")
slider_for(card, "Max distance", "evade_max_distance", 10, 120, 5, "%.0f studs")
make_note(pages.Evade, o(), "Evade goes right, then left, then shuffles to random spots (if Shuffle is on). The more health you have lost, the wider it goes. Small / Med / High set the first slider.", 58)

make_section(pages.Evade, o(), "Safety")
card = new_card(pages.Evade, o())
toggle_for(card, "Fence guard", "hazard_guard")
toggle_for(card, "No trip + smooth velocity", "stabilize")

make_button(pages.Evade, o(), "Test hit (as 50% health lost)", false, function()
    local character = local_player.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    if root then sidestep(character, root, 0.5, 0) end
end)

-- ===== Bullet shuffle window =====
do
    local window = make("CanvasGroup", {
        Size = UDim2.fromOffset(260, 280), Position = UDim2.new(1, -240, 0, 50),
        BackgroundColor3 = theme.bg, BorderSizePixel = 0, Visible = false, ZIndex = 2,
    }, screen_gui)
    make("UIScale", { Scale = config.ui_scale }, window)
    corner(window, 14)
    make("UIStroke", { Color = theme.header_top, Thickness = 1.5, Transparency = 0.35 }, window)

    local bar = make("TextLabel", {
        Size = UDim2.new(1, -12, 0, 34), Position = UDim2.fromOffset(6, 6), BackgroundColor3 = theme.accent,
        BorderSizePixel = 0, Text = "Bullet Shuffle", Font = Enum.Font.GothamBold, TextSize = 14,
        TextColor3 = theme.text_dark,
    }, window)
    corner(bar, 10)
    make_draggable(bar, window)

    local close = make("TextButton", {
        AutoButtonColor = false, Size = UDim2.fromOffset(28, 24), Position = UDim2.new(1, -38, 0, 11),
        BackgroundColor3 = theme.panel, BorderSizePixel = 0, Text = "X", Font = Enum.Font.GothamBold,
        TextSize = 12, TextColor3 = theme.text, ZIndex = 3,
    }, window)
    corner(close, 7)
    on_tap(close, function() window.Visible = false end)
    on_tap(shuffle_button, function() window.Visible = not window.Visible end)

    local page = make("ScrollingFrame", {
        Size = UDim2.new(1, -16, 1, -52), Position = UDim2.fromOffset(8, 46), BackgroundTransparency = 1,
        BorderSizePixel = 0, ScrollBarThickness = 4, ScrollBarImageColor3 = theme.header_top,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        AutomaticCanvasSize = Enum.AutomaticSize.Y, CanvasSize = UDim2.new(),
    }, window)
    make("UIPadding", { PaddingRight = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8) }, page)
    page:GetPropertyChangedSignal("CanvasPosition"):Connect(function() scroll_stamp[page] = os.clock() end)

    local card = new_card(page, 1)
    toggle_for(card, "Shuffle", "shuffle")
    toggle_for(card, "Dodge near misses", "dodge_shots")
    toggle_for(card, "Hop", "shuffle_hop")
    toggle_for(card, "Direction arrow", "indicator")
    sync.speed = make_segmented(card, "Speed", {
        { id = "calm", text = "Calm" }, { id = "normal", text = "Normal" }, { id = "fast", text = "Fast" },
    }, config.speed, apply_speed)
    slider_for(card, "Width", "shuffle_size", 2, 10, 0.5, "%.1f studs")
    toggle_for(card, "Low-health boost", "low_boost")
    slider_for(card, "Boost below", "low_boost_at", 10, 70, 5, "%.0f%% HP")
end

-- ===== Mark tab =====
o = orderer()
make_section(pages.Mark, o(), "Shooter marks")
card = new_card(pages.Mark, o())
toggle_for(card, "Mark who shoots me", "mark_shooters")
toggle_for(card, "Also from gun remotes", "mark_remote_scan")
slider_for(card, "Mark time", "mark_duration", 1, 15, 1, "%.0f s")
make_note(pages.Mark, o(), "The shooter turns fully red, through walls, with a name tag. Every new shot refreshes the timer; the mark ends when they die. A hit marks the nearest enemy aiming at you; gun remotes can also catch shots that miss, if the game sends the shooter in them (unverified).", 100)
make_button(pages.Mark, o(), "Test mark (nearest player)", false, function(button)
    local character = local_player.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    local best, best_dist = nil, math.huge
    for _, plr in ipairs(Players:GetPlayers()) do
        local other = plr ~= local_player and plr.Character and plr.Character:FindFirstChild("HumanoidRootPart")
        if other and root and (other.Position - root.Position).Magnitude < best_dist then
            best, best_dist = plr, (other.Position - root.Position).Magnitude
        end
    end
    if best then
        mark_player(best, "test")
        button.Text = "Marked " .. best.DisplayName
    else
        button.Text = "No other player found"
    end
    task.delay(1.5, function() button.Text = "Test mark (nearest player)" end)
end)

-- ===== Misc tab =====
o = orderer()
make_section(pages.Misc, o(), "General")
card = new_card(pages.Misc, o())
toggle_for(card, "Damage log", "damage_log")

local function apply_fade(value)
    config.menu_fade = value
    for _, child in ipairs(screen_gui:GetChildren()) do
        if child:IsA("CanvasGroup") then child.GroupTransparency = value / 100 end
    end
end
sync.menu_fade = make_slider(card, "Menu see-through", 0, 60, 5, config.menu_fade, "%.0f%%", apply_fade)
apply_fade(config.menu_fade)
make_button(pages.Misc, o(), "Copy Discord", true, function(button)
    local ok = copy_text(config.discord_link)
    if not ok then print(config.discord_link) end
    button.Text = ok and "Copied!" or "No clipboard, see console"
    task.delay(1.5, function() button.Text = "Copy Discord" end)
end)
make_section(pages.Misc, o(), "Settings")
make_button(pages.Misc, o(), "Reset settings to defaults", false, function(button)
    for _, key in ipairs(SAVE_KEYS) do
        if sync[key] then sync[key](defaults[key]) end
    end
    button.Text = "Reset done"
    task.delay(1.5, function() button.Text = "Reset settings to defaults" end)
end)
local unload
make_button(pages.Misc, o(), "Unload StaticHUB", false, function() unload() end)

local function toggle_menu() main.Visible = not main.Visible end
on_tap(menu_pill, toggle_menu)
on_tap(close_button, function() main.Visible = false end)

select_tab("Evade")
refresh_presets()

-- ===== input + lifecycle =====
-- one past the Camera priority, so it runs after the default camera script has placed the camera this frame
pcall(function() RunService:UnbindFromRenderStep("StaticHUB_camera") end)
RunService:BindToRenderStep("StaticHUB_camera", Enum.RenderPriority.Camera.Value + 1, steady_camera)

keep(UserInputService.InputBegan:Connect(function(input, processed)
    if processed then return end
    if input.KeyCode == config.menu_key then
        toggle_menu()
    elseif input.KeyCode == config.panic_key then
        panic()
    elseif input.KeyCode == config.evade_key then
        set_evade(not config.evade)
    end
end))

keep(local_player.CharacterAdded:Connect(function(character)
    protect(character)
end))
if local_player.Character then task.spawn(protect, local_player.Character) end

unload = function()
    for _, c in ipairs(connections) do pcall(function() c:Disconnect() end) end
    clear_char_connections()
    restore_touch()
    restore_balance()
    pcall(function() RunService:UnbindFromRenderStep("StaticHUB_camera") end)
    release_camera()
    for plr in pairs(marks) do clear_mark(plr) end
    screen_gui:Destroy()
    if genv then genv.StaticHUB_unload = nil end
end
if genv then genv.StaticHUB_unload = unload end
