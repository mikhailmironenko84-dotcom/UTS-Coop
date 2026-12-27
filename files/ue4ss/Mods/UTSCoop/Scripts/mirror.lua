-- UTSCoop mirror: world interactions (doors, switches, TV, radio, containers, car parts)
-- run on BOTH machines. Each side executes its own action locally and tells the other side.
-- Items are NOT mirrored here (picking up would duplicate into both players' hands).
-- v0.9.4: things of the world are found by their place. The engine numbers the loaded levels on each PC on its own
-- (PLACE_15_LevelInstance_73), so names differ. And the state is told, not the click: a door that was already open when the
-- friend came in would be the wrong way round for ever.
local M = {}

-- The ignition is not here: seats.lua sends the state of the engine.
local CLASSES = {
  "/Game/_OBJECTS/Doors/BP_Door_Universal.BP_Door_Universal_C",
  "/Game/_OBJECTS/PostContainer/BP_PostContainer_Door.BP_PostContainer_Door_C",
  "/Game/_OBJECTS/PostContainer/BP_PostContainer.BP_PostContainer_C",
  "/Game/_OBJECTS/SandSecret/BP_SandSecret.BP_SandSecret_C",
  "/Game/_OBJECTS/Containers/BP_Container_Cardboard.BP_Container_Cardboard_C",
  "/Game/_OBJECTS/Lightings/Switches/OBJ_Switch.OBJ_Switch_C",
  "/Game/_OBJECTS/TV/OBJ_Tv.OBJ_Tv_C",
  "/Game/_OBJECTS/Trasher/BP_Trasher.BP_Trasher_C",
  "/Game/_OBJECTS/Animals/BP_Animal_parent.BP_Animal_parent_C",
  "/Game/_ITEMS/SteeringWheels/_ITEM_SteeringWheel_parent._ITEM_SteeringWheel_parent_C",
  "/Game/_CARS/_Components/CeilLight/BP_CarCeilLamp.BP_CarCeilLamp_C",
  "/Game/_CARS/_Components/Magnitola/BP_CarMagnitola.BP_CarMagnitola_C",
  "/Game/_CARS/_Components/SunVisor/BP_CarSunVisor.BP_CarSunVisor_C",
}
local FUNCS = "DoInteract DoInteractStart DoInteractEnd DoInteractCancel "
local MORE = { BP_SandSecret_C = "Dig", BP_Animal_parent_C = "GotFood GotWater" }

local P, Safe, Send, After, NetRole, LocalPC, LocalHero, Placed
local Registered = {}
local Whole = {} -- class -> all it has is hooked
local Mirroring = false

local function GameLoop(ms, f) -- v0.5.1: runs on the game thread
  if LoopInGameThreadWithDelay then LoopInGameThreadWithDelay(ms, f); return end
  LoopAsync(ms, function() ExecuteInGameThread(f); return false end)
end

-- ----- things in a car: the car moves, so by the name of the part -----
local function Name(o) return o:GetFName():ToString() end
local function CarOf(actor) -- the car or trailer that this thing is a part of
  local parent = actor:GetParentActor()
  if not (parent and parent:IsValid()) then return nil end
  for _, class in ipairs({ "Vehicle_DemoBase_C", "Vehicle_Demo_TrailerBase_C" }) do
    for _, car in ipairs(FindAllOf(class) or {}) do if car:IsValid() and car:GetAddress() == parent:GetAddress() then return car end end
  end
end
local function KeyOfCar(car) -- v0.12.0: with a number, when there are two of a model. A trailer has none
  local class = Name(car:GetClass())
  return class:find("^CAR_") and require("seats").CarKey(car) or class
end
function M.Resolve(key)
  local class, part = key:match("^CA|([^|]+)|(.+)$")
  for _, car in ipairs(class and FindAllOf(class:match("^[^#]+")) or {}) do
    if car:IsValid() and not car.bActorIsBeingDestroyed and KeyOfCar(car) == class then
      local comp = car[part]
      if comp and comp:IsValid() then return comp.ChildActor end
    end
  end
end

-- ----- things of the world: by class and place -----
local function Turned(t) -- a timeline: where it is or where it is going
  if t:IsPlaying() then return not t:IsReversing() end
  return t:GetPlaybackPosition() > t:GetTimelineLength() / 2 -- some doors stand a little ajar from the start
end
local function Bit(on) return on and "1" or "0" end
local function Depth(a) return a.SM_Generic_Ground_Dirt_01.RelativeScale3D.Z end
-- class -> its state, and the part to click on to get nearer to another state, or how else to get there
local STATE = {
  BP_Door_Universal_C = { function(a) return Bit(Turned(a.IsSlide and a.tlSlide or a.tlOpening)) end, function(a) return a.meshDoor end },
  BP_PostContainer_Door_C = { function(a) return Bit(a.LeftOpened) .. Bit(a.RightOpened) end,
    function(a, want) return Bit(a.LeftOpened) ~= want:sub(1, 1) and a.meshLeft or a.meshRight end },
  BP_Container_Cardboard_C = { function(a) return Bit(a.IsOpened) end, function(a) return a.StaticMesh end },
  OBJ_Switch_C = { function(a) return Bit(a.meshSwitch.RelativeScale3D.Z > 0) end, function(a) return a.meshSwitch end },
  OBJ_Tv_C = { function(a) return tostring(a.Channel) end, function(a) return a.Box end },
  BP_RecordPlayer_C = { function(a) return string.format("%s,%.3f", Bit(a.Audio:GetPlayState() ~= 2), a.Audio.VolumeMultiplier) end, nil, -- 2 = paused. NowVolume is 0 until somebody turns the wheel, though it plays
    function(a, want)
      local on, volume = want:match("^([01]),([%d.]+)$")
      if not on then return end
      if Bit(a.Audio:GetPlayState() ~= 2) ~= on then a.Audio:SetPaused(on == "0") end
      a.NowVolume = tonumber(volume); a.Audio:SetVolumeMultiplier(a.NowVolume)
    end },
  BP_SandSecret_C = { function(a) return string.format("%.0f", Depth(a) * 100) end, nil, -- v0.11.0: the sand over a treasure
    function(a, want) if tonumber(want) < tonumber(string.format("%.0f", Depth(a) * 100)) then a:Dig(Depth(a) - want / 100, {}) end end }, -- both dig: the deeper one counts
}
local Known = {}  -- key -> state, everything that anybody has touched in this world
local ToldAt = {} -- key -> when it was told last

local function KeyOf(actor)
  local l = actor:K2_GetActorLocation()
  return string.format("%s|%.0f,%.0f,%.0f|%s", Name(actor:GetClass()), l.X, l.Y, l.Z, Name(actor))
end
local function Look(key, seen) -- seen: the things of a class with their places, only for the news of one message: a level may be unloaded later
  local class, x, y, z, name = key:match("^([^|]+)|(%-?%d+),(%-?%d+),(%-?%d+)|(.*)$")
  if not class then return nil end
  if not seen[class] then
    seen[class] = {}
    for _, a in ipairs(FindAllOf(class) or {}) do
      if a:IsValid() and not a.bActorIsBeingDestroyed then
        local l = a:K2_GetActorLocation()
        table.insert(seen[class], { a, l.X, l.Y, l.Z })
      end
    end
  end
  local near = {}
  for _, t in ipairs(seen[class]) do
    if (t[2] - x) ^ 2 + (t[3] - y) ^ 2 + (t[4] - z) ^ 2 < 5 ^ 2 then near[#near + 1] = t[1] end -- cm, these things do not move
  end
  for _, a in ipairs(near) do if Name(a) == name then return a end end -- two in one place: inside the level the names are the same on both PCs
  return near[1]
end
local function Tell(key, state)
  Known[key], ToldAt[key] = state, os.time()
  Send("OBJ|" .. state .. "|" .. key)
end

-- ----- hooks -----
local function Clicked(actor, comp)
  local key = KeyOf(actor)
  local kind = STATE[Name(actor:GetClass())]
  if key:find("^BP_PostContainer_C|") then
    -- v0.11.0: things go home only on the PC of the one who has paid, and the host's are the real ones. To the friend he says where they are now
    if NetRole() == "client" and comp and comp:IsValid() and Name(comp) == "meshCap" then After(100, function() Safe("mirror.post", function()
      if actor:IsValid() and not actor.bActorIsBeingDestroyed and actor.tlOpenAlpha:IsPlaying() then Send("POST|" .. key) end -- the lid closes: he had the money
    end) end) end
    return
  end
  if not kind then Send("USE|" .. ((comp and comp:IsValid()) and Name(comp) or "") .. "|" .. key); return end -- the trash press: a click, no state
  After(100, function() Safe("mirror.told", function() -- the hook comes before the game has done it
    if actor:IsValid() and not actor.bActorIsBeingDestroyed then Tell(key, kind[1](actor)) end
  end) end)
end
local function TryRegister()
  for _, cls in ipairs(CLASSES) do
    -- v0.11.0: one such thing is there, so the class is loaded, and what it does not have it never will: to look for that takes 8 ms each time
    local name = cls:match("[^.]+$")
    local look = not Whole[cls] and #(FindAllOf(name) or {}) > 0
    Whole[cls] = Whole[cls] or look
    for fn in (look and FUNCS .. (MORE[name] or "") or ""):gmatch("%a+") do
      local path = cls .. ":" .. fn
      if not Registered[path] and StaticFindObject(path):IsValid() then
        local ok = pcall(RegisterHook, path, function(ctx, comp)
          if Mirroring then return end
          local actor = ctx:get()
          if fn == "Dig" then Clicked(actor); return end
          if fn == "GotFood" or fn == "GotWater" then Send("PET|" .. fn .. "|" .. KeyOf(actor)); return end
          local c = comp:get()
          if cls:find("SteeringWheel", 1, true) then -- of a click on it only the horn is told, the wheel itself is a thing like any other
            local on = actor.AttachedInCar
            if fn == "DoInteract" and c and c:IsValid() and Name(c) == "boxHorn" and on:IsValid() then Send("HORN|" .. KeyOfCar(on)) end
            return
          end
          local car = CarOf(actor)
          if not car then
            if fn == "DoInteract" then Clicked(actor, c) end -- the others do nothing on these things
            return
          end
          local compName = (c and c:IsValid()) and Name(c) or ""
          if Name(actor:GetClass()) == "BP_CarMagnitola_C" then
            -- v0.11.0: seats.lua tells about the cassette, the pause and the volume. A click would throw the cassette out into the hands of the other one
            if compName == "boxNextTrack" then After(100, function() Safe("mirror.tape", function() if car:IsValid() then require("seats").TellTape(car) end end) end) end
            return
          end
          Send("INT|" .. fn .. "|" .. compName .. "|CA|" .. KeyOfCar(car) .. "|" .. Name(actor:GetParentComponent()))
        end)
        if ok then Registered[path] = true; P("mirror: hooked " .. path:match("([^%.]+)$")) else Whole[cls] = nil end
      end
    end
  end
end

local function Apply(rest)
  local fn, compName, key = rest:match("^([^|]+)|([^|]*)|(.+)$")
  if not fn then return end
  local actor = M.Resolve(key)
  if not actor or not actor:IsValid() then P("mirror: not found " .. key); return end
  local comp = nil
  if compName ~= "" then
    local okc, c = pcall(function() return actor[compName] end)
    if okc and c and c:IsValid() then comp = c end
  end
  Mirroring = true
  local ok, err = pcall(function() actor[fn](actor, comp) end)
  Mirroring = false
  if not ok then P("mirror: " .. fn .. " failed on " .. key .. ": " .. tostring(err)) end
end
local function OnUse(rest)
  local compName, key = rest:match("^([^|]*)|(.+)$")
  local actor = key and Look(key, {})
  if not actor then P("mirror: not found " .. tostring(key)); return end
  local comp = compName ~= "" and actor[compName] or nil
  Mirroring = true
  local ok, err = pcall(function() actor:DoInteract(comp) end)
  Mirroring = false
  if not ok then P("mirror: failed on " .. key .. ": " .. tostring(err)) end
end
local function OnHorn(key) -- v0.11.0: only the sound, a click might take the steering wheel into the hand here
  local car = require("seats").CarsByKey()[key]
  local wheel = car and car.Attached_SteeringWheel
  if not (wheel and wheel:IsValid()) then return end
  StaticFindObject("/Script/Engine.Default__GameplayStatics"):PlaySoundAtLocation(wheel, StaticFindObject("/Game/_SOUNDS/Car/Part2/SND_Horn.SND_Horn"),
    wheel:K2_GetActorLocation(), { Pitch = 0, Yaw = 0, Roll = 0 }, 0.8, 1, 0, StaticFindObject("/Game/FootstepSound/Sounds/FootstepsSoundAttenuation.FootstepsSoundAttenuation"), nil, nil) -- as the game does it
end
local function OnPet(rest) -- v0.11.0: the cat at home. Who feeds it has used up the food, here it only eats
  local fn, key = rest:match("^([^|]+)|(.+)$")
  local cat = (fn == "GotFood" or fn == "GotWater") and Look(key, {})
  if not cat or cat.Busy then return end
  Mirroring = true
  local ok, err = pcall(function() cat[fn](cat) end)
  Mirroring = false
  if not ok then P("mirror: failed on " .. key .. ": " .. tostring(err)) end
end
-- ----- the music at home (v0.11.0) -----
-- The player takes a random song on each PC, and out of hearing the game may run through them. So the one who stands by it says
-- what plays: who was there first, or else the host.
local Music = {} -- this very player -> { song, time, state, dj = this PC says what plays, told, heard }
local function Song(a)
  local now = a.Audio.Sound
  for i = 1, now and now:IsValid() and #a.MusicToPlay or 0 do if a.MusicToPlay[i]:GetAddress() == now:GetAddress() then return i end end
end
local function Near(a, hero)
  if not (hero and hero:IsValid()) then return false end
  local l, m = a:K2_GetActorLocation(), hero:K2_GetActorLocation()
  return (l.X - m.X) ^ 2 + (l.Y - m.Y) ^ 2 < 3000 ^ 2
end
local function MusicTick()
  local role, seen = NetRole(), {}
  for _, a in ipairs(FindAllOf("BP_RecordPlayer_C") or {}) do
    if a:IsValid() and not a.bActorIsBeingDestroyed and a.Audio:IsValid() then
      local id, key, song, state = a:GetFullName(), KeyOf(a), Song(a), STATE.BP_RecordPlayer_C[1](a)
      local w = Music[id] or { last = os.time(), time = 0 } -- just loaded it has no song yet
      seen[id] = w
      if song ~= w.song then w.song, w.time = song, 0 elseif a.Audio:GetPlayState() ~= 2 then w.time = w.time + os.time() - w.last end
      w.last = os.time()
      if role ~= "standalone" then
        if state ~= w.state then
          if w.state then Tell(key, state) elseif role == "server" then Known[key] = state end -- the friend's game has only just begun to play
        end
        local mine, his = Near(a, LocalHero()), Near(a, require("seats").OtherHero())
        w.both = mine and his and (w.both or 0) + 1 or 0
        w.dj = mine and (w.dj or not his or role == "server" and w.both > 3 and not w.heard)
        if not mine then w.heard = nil end
        if not his then w.told = nil
        elseif w.dj and song and w.told ~= song then w.told = song; Send("SONG|" .. song .. "|" .. w.time .. "|" .. key) end
      end
      w.state = state
    end
  end
  Music = seen
end
local function OnSong(rest)
  local song, time, key = rest:match("^(%d+)|(%d+)|(.+)$")
  local a = key and Look(key, {})
  local w = a and Music[a:GetFullName()]
  if not w or NetRole() == "server" and w.dj then return end
  song, time, w.dj, w.heard = tonumber(song), tonumber(time), false, true
  if w.song == song and math.abs(w.time - time) <= 3 then return end
  local paused = a.Audio:GetPlayState() == 2
  a.Audio:SetSound(a.MusicToPlay[song]); a.Audio:Play(time)
  if paused then a.Audio:SetPaused(true) end
  w.song, w.time = song, time
end
local function OnPost(key) -- host
  local actor = NetRole() == "server" and Look(key, {})
  if actor then actor:GoItems() end
end
local function SetState(want, key, seen)
  local kind = STATE[key:match("^[^|]+")]
  if not kind then return end
  Known[key] = want
  local actor = Look(key, seen)
  if not actor then P("mirror: not found " .. key); return end
  Mirroring = true
  local ok, err = pcall(function()
    if kind[3] then kind[3](actor, want); Known[key] = kind[1](actor); if Music[actor:GetFullName()] then Music[actor:GetFullName()].state = Known[key] end; return end
    for _ = 1, 6 do -- a TV has five channels
      if kind[1](actor) == want then return end
      actor:DoInteract(kind[2](actor, want))
    end
  end)
  Mirroring = false
  if not ok then P("mirror: failed on " .. key .. ": " .. tostring(err)); return end
  -- both clicked at once, the news has crossed on the way: the host has the last word
  if NetRole() == "server" and os.time() - (ToldAt[key] or 0) <= 3 then Tell(key, Known[key]) end
end
local function OnObj(rest)
  local seen = {}
  for want, key in rest:gmatch("([^|;]*)|([^;]+)") do SetState(want, key, seen) end
end

-- The friend comes into a world as it was saved: all doors shut. He asks what has been touched since the host loaded it.
local askedFor = nil
local function AskTick()
  if NetRole() ~= "client" or not Placed() then return end
  local pc = LocalPC():GetFullName()
  if askedFor ~= pc then askedFor = pc; Send("OBJS") end
end
local function OnAsked() -- host
  if NetRole() ~= "server" then return end
  for _, w in pairs(Music) do w.told = nil end
  local n, some, size = 0, {}, 0
  for key, state in pairs(Known) do
    if size > 600 then Send("OBJ|" .. table.concat(some, ";")); some, size = {}, 0 end
    n = n + 1; some[#some + 1] = state .. "|" .. key; size = size + #some[#some] + 1
  end
  if #some > 0 then Send("OBJ|" .. table.concat(some, ";")) end
  P("mirror: the friend gets " .. n .. " doors and switches")
end
function M.Forget() Known, ToldAt, Music, askedFor = {}, {}, {}, nil end -- another world is loaded

function M.Init(api)
  P, Safe, Send, After, NetRole, LocalPC, LocalHero, Placed = api.P, api.Safe, api.Send, api.After, api.NetRole, api.LocalPC, api.LocalHero, api.Placed
  api.On("INT", Apply); api.On("USE", OnUse); api.On("OBJ", OnObj); api.On("OBJS", OnAsked); api.On("POST", OnPost); api.On("SONG", OnSong); api.On("PET", OnPet); api.On("HORN", OnHorn)
  GameLoop(5000, function() Safe("mirror.TryRegister", TryRegister) end)
  GameLoop(1000, function() Safe("mirror.ask", AskTick); Safe("mirror.music", MusicTick) end)
end

return M
