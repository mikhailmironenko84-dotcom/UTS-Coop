-- UTSCoop mirror: world interactions (doors, switches, TV, radio, containers, car parts)
-- run on BOTH machines. Each side executes its own action locally and sends it to the other side.
-- Items are NOT mirrored here (picking up would duplicate into both players' hands).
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

local P, Safe, Send = nil, nil, nil
local Registered = {}
local Mirroring = false

local function GameLoop(ms, f) -- v0.5.1: runs on the game thread
  if LoopInGameThreadWithDelay then LoopInGameThreadWithDelay(ms, f); return end
  LoopAsync(ms, function() ExecuteInGameThread(f); return false end)
end

-- ----- stable actor keys (same on host and friend) -----
local function Name(o) return o:GetFName():ToString() end

local function OwnerSpawnerOfLevel(level)
  local spawners = FindAllOf("BP_ChunkSpawner_C") or {}
  for _, sp in ipairs(spawners) do
    if sp:IsValid() then
      local ok1, lv1 = pcall(function() return sp.refLevel:GetLoadedLevel() end)
      if ok1 and lv1 and lv1:IsValid() and lv1:GetAddress() == level:GetAddress() then return "CH", Name(sp) end
      local ok2, lv2 = pcall(function() return sp.refPlace:GetLoadedLevel() end)
      if ok2 and lv2 and lv2:IsValid() and lv2:GetAddress() == level:GetAddress() then return "PL", Name(sp) end
    end
  end
  return nil
end

function M.KeyOf(actor)
  local parent = actor:GetParentActor()
  if parent and parent:IsValid() then
    local pc = actor:GetParentComponent()
    return "CA|" .. parent:GetClass():GetFName():ToString() .. "|" .. Name(pc)
  end
  local level = actor:GetOuter()
  local world = level:GetOuter()
  if Name(world):find("_LevelInstance_", 1, true) then
    local kind, sp = OwnerSpawnerOfLevel(level)
    if not kind then return nil end
    return kind .. "|" .. sp .. "|" .. Name(actor)
  end
  return "FP|" .. actor:GetFullName():match("^%S+%s+(.+)$")
end

local function FindInLevel(level, actorName)
  local found = nil
  level.Actors:ForEach(function(_, elem)
    if found then return end
    local a = elem:get()
    local ok, n = pcall(function() return a:GetFName():ToString() end)
    if ok and n == actorName then found = a end
  end)
  return found
end

function M.Resolve(key)
  local kind, a, b = key:match("^(%u%u)|([^|]+)|?(.*)$")
  if kind == "FP" then
    return StaticFindObject(key:sub(4))
  elseif kind == "CA" then
    for _, car in ipairs(FindAllOf(a) or {}) do
      if car:IsValid() and not car.bActorIsBeingDestroyed then
        local comp = car[b]
        if comp and comp:IsValid() then return comp.ChildActor end
      end
    end
  elseif kind == "CH" or kind == "PL" then
    local sp, actorName = a, b
    for _, s in ipairs(FindAllOf("BP_ChunkSpawner_C") or {}) do
      if s:IsValid() and Name(s) == sp then
        local lvl = (kind == "CH") and s.refLevel:GetLoadedLevel() or s.refPlace:GetLoadedLevel()
        if lvl and lvl:IsValid() then return FindInLevel(lvl, actorName) end
      end
    end
  end
  return nil
end

-- ----- hooks -----
local function TryRegister()
  for _, cls in ipairs(CLASSES) do
    for _, fn in ipairs(FUNCS) do
      local path = cls .. ":" .. fn
      if not Registered[path] and StaticFindObject(path):IsValid() then
        local ok = pcall(RegisterHook, path, function(ctx, comp)
          if Mirroring then return end
          local actor = ctx:get()
          local c = comp:get()
          local okk, k = pcall(M.KeyOf, actor)
          if not okk or not k then P("mirror: no key for " .. tostring(actor:GetFName():ToString())); return end
          local compName = (c and c:IsValid()) and c:GetFName():ToString() or ""
          Send("INT|" .. fn .. "|" .. compName .. "|" .. k)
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

function M.Init(api)
  P, Safe, Send = api.P, api.Safe, api.Send
  api.On("INT", Apply)
  GameLoop(5000, function() Safe("mirror.TryRegister", TryRegister) end)
end

return M
