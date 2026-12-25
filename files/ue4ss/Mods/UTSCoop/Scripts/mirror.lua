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
  "/Game/_OBJECTS/Containers/BP_Container_Cardboard.BP_Container_Cardboard_C",
  "/Game/_OBJECTS/Lightings/Switches/OBJ_Switch.OBJ_Switch_C",
  "/Game/_OBJECTS/TV/OBJ_Tv.OBJ_Tv_C",
  "/Game/_OBJECTS/RecordPlayer/BP_RecordPlayer.BP_RecordPlayer_C",
  "/Game/_OBJECTS/Trasher/BP_Trasher.BP_Trasher_C",
  "/Game/_CARS/_Components/CeilLight/BP_CarCeilLamp.BP_CarCeilLamp_C",
  "/Game/_CARS/_Components/Magnitola/BP_CarMagnitola.BP_CarMagnitola_C",
  "/Game/_CARS/_Components/SunVisor/BP_CarSunVisor.BP_CarSunVisor_C",
}
local FUNCS = { "DoInteract", "DoInteractStart", "DoInteractEnd", "DoInteractCancel" }

local P, Safe, Send, After, NetRole, LocalPC, Placed
local Registered = {}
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
function M.Resolve(key)
  local class, part = key:match("^CA|([^|]+)|(.+)$")
  for _, car in ipairs(class and FindAllOf(class) or {}) do
    if car:IsValid() and not car.bActorIsBeingDestroyed then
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
-- class -> its state, and the part to click on to get nearer to another state
local STATE = {
  BP_Door_Universal_C = { function(a) return Bit(Turned(a.IsSlide and a.tlSlide or a.tlOpening)) end, function(a) return a.meshDoor end },
  BP_PostContainer_Door_C = { function(a) return Bit(a.LeftOpened) .. Bit(a.RightOpened) end,
    function(a, want) return Bit(a.LeftOpened) ~= want:sub(1, 1) and a.meshLeft or a.meshRight end },
  BP_Container_Cardboard_C = { function(a) return Bit(a.IsOpened) end, function(a) return a.StaticMesh end },
  OBJ_Switch_C = { function(a) return Bit(a.meshSwitch.RelativeScale3D.Z > 0) end, function(a) return a.meshSwitch end },
  OBJ_Tv_C = { function(a) return tostring(a.Channel) end, function(a) return a.Box end },
  BP_RecordPlayer_C = { function(a) return Bit(a.Audio:GetPlayState() ~= 2) end, function(a) return a.StaticMesh end }, -- 2 = paused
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
  if not kind then Send("USE|" .. ((comp and comp:IsValid()) and Name(comp) or "") .. "|" .. key); return end -- the trash press: a click, no state
  After(100, function() Safe("mirror.told", function() -- the hook comes before the game has done it
    if actor:IsValid() and not actor.bActorIsBeingDestroyed then Tell(key, kind[1](actor)) end
  end) end)
end
local function TryRegister()
  for _, cls in ipairs(CLASSES) do
    for _, fn in ipairs(FUNCS) do
      local path = cls .. ":" .. fn
      if not Registered[path] and StaticFindObject(path):IsValid() then
        local ok = pcall(RegisterHook, path, function(ctx, comp)
          if Mirroring then return end
          local actor = ctx:get()
          local c = comp:get()
          local car = CarOf(actor)
          if not car then
            if fn == "DoInteract" then Clicked(actor, c) end -- the others do nothing on these things
            return
          end
          local compName = (c and c:IsValid()) and Name(c) or ""
          Send("INT|" .. fn .. "|" .. compName .. "|CA|" .. Name(car:GetClass()) .. "|" .. Name(actor:GetParentComponent()))
        end)
        if ok then Registered[path] = true; P("mirror: hooked " .. path:match("([^%.]+)$")) end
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
local function SetState(want, key, seen)
  local kind = STATE[key:match("^[^|]+")]
  if not kind then return end
  Known[key] = want
  local actor = Look(key, seen)
  if not actor then P("mirror: not found " .. key); return end
  Mirroring = true
  local ok, err = pcall(function()
    for _ = 1, 6 do -- a TV has five channels
      if kind[1](actor) == want then return end
      actor:DoInteract(kind[2](actor, want))
    end
  end)
  Mirroring = false
  if not ok then P("mirror: failed on " .. key .. ": " .. tostring(err)); return end
  -- both clicked at once, the news has crossed on the way: the host has the last word
  if NetRole() == "server" and os.time() - (ToldAt[key] or 0) <= 3 then Tell(key, want) end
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
  local n, some, size = 0, {}, 0
  for key, state in pairs(Known) do
    if size > 600 then Send("OBJ|" .. table.concat(some, ";")); some, size = {}, 0 end
    n = n + 1; some[#some + 1] = state .. "|" .. key; size = size + #some[#some] + 1
  end
  if #some > 0 then Send("OBJ|" .. table.concat(some, ";")) end
  P("mirror: the friend gets " .. n .. " doors and switches")
end
function M.Forget() Known, ToldAt, askedFor = {}, {}, nil end -- another world is loaded

function M.Init(api)
  P, Safe, Send, After, NetRole, LocalPC, Placed = api.P, api.Safe, api.Send, api.After, api.NetRole, api.LocalPC, api.Placed
  api.On("INT", Apply); api.On("USE", OnUse); api.On("OBJ", OnObj); api.On("OBJS", OnAsked)
  GameLoop(5000, function() Safe("mirror.TryRegister", TryRegister) end)
  GameLoop(1000, function() Safe("mirror.ask", AskTick) end)
end

return M
