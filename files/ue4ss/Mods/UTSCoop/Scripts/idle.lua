-- idle.lua: v0.15.0. A car works in every picture, also when it has stood for an hour where nobody is: its camera, the sound of the ground, the visible
-- wheels. What nobody is near does that 5 times a second. The physics are no part of this work: on a slope it stands as firmly as before (measured).
-- Each PC decides for itself, nothing is sent.
local M = {}
local parts = require("parts")
local CAR, WHEEL = "Vehicle_DemoBase_C", "_ITEM_WheelBody_Parent_C"
local SLOW = 0.2                -- s between two times
local WALKS, RIDES = 1500, 4000 -- cm: so near is a player on foot, or one who sits in a car and may drive 100 km/h
local TUNNEL = 15000            -- cm: in the tunnels to the next biome the game counts and moves the cars itself
local EVERY, STILL, WAIT = 500, 5, 5 -- ms between two looks; cm that a car trembles from one look to the next; s that it has to stand.
                                -- Its place and not its speed: at the friend the engine gives a car that stands 15 to 25 cm/s, one step of gravity
local api
local own, since = {}, {}       -- full name -> its own interval while it is slowed; since when a car stands
local last, now = {}, {}        -- full name -> where it was at the last look, where it is at this one

local function All(class) -- found anew each time: when a piece of the world goes, another object may lie at the address of a kept one
  local out = {}
  for _, it in ipairs(FindAllOf(class) or {}) do if it:IsValid() and not it.bActorIsBeingDestroyed then out[#out + 1] = it end end
  return out
end
local function Awake() -- the places around which everything works in every picture; nil: nobody is in the world yet
  local out = {}
  for _, hero in ipairs(All("BP_Hero_C")) do
    local l, on = hero:K2_GetActorLocation(), hero:GetAttachParentActor()
    out[#out + 1] = { l.X, l.Y, l.Z, on and on:IsValid() and RIDES or WALKS }
  end
  if #out == 0 then return nil end
  for _, class in ipairs({ "BPChangeBiomStart_C", "BP_ChangeBiom_C" }) do
    for _, tunnel in ipairs(All(class)) do local l = tunnel:K2_GetActorLocation(); out[#out + 1] = { l.X, l.Y, l.Z, TUNNEL } end
  end
  return out
end
local function Alone(it, name, awake) -- it stands still and nobody is near
  local l, was = it:K2_GetActorLocation(), last[name]
  now[name] = { l.X, l.Y, l.Z }
  if not was or (l.X - was[1]) ^ 2 + (l.Y - was[2]) ^ 2 + (l.Z - was[3]) ^ 2 > STILL ^ 2 then return false end
  for _, p in ipairs(awake) do if (l.X - p[1]) ^ 2 + (l.Y - p[2]) ^ 2 + (l.Z - p[3]) ^ 2 < p[4] ^ 2 then return false end end
  return true
end
local function Pace(it, name, slow)
  parts.Object(it, "SetActorTickInterval")
  if not slow then
    if own[name] then it:SetActorTickInterval(own[name]); own[name] = nil end
    return
  end
  local s = parts.Object(it, "GetActorTickInterval") and it:GetActorTickInterval()
  if s < SLOW - 1e-3 then own[name] = s; it:SetActorTickInterval(SLOW) end
end
local function Work()
  if not api.WorldReady() then return end
  local awake, cars, towing = Awake(), All(CAR), {}
  if not awake then return end
  last, now = now, {}
  for _, car in ipairs(cars) do
    local on = parts.Object(car, "Vehicle_Hitch").TrailerHitch
    if on and on:IsValid() then towing[car:GetAddress()] = true; towing[on:GetOwner():GetAddress()] = true end
  end
  local rests = {} -- address of a car -> does it work less often
  for _, car in ipairs(cars) do
    local name, a, run = car:GetFullName(), car:GetAddress(), car.EngineRunning
    parts.Need(type(run) == "boolean", "EngineRunning")
    since[name] = Alone(car, name, awake) and not run and not towing[a] and (since[name] or os.time()) or nil
    rests[a] = since[name] ~= nil and os.time() - since[name] >= WAIT
    Pace(car, name, rests[a])
  end
  for _, wheel in ipairs(All(WHEEL)) do
    local name, on, slow = wheel:GetFullName(), wheel:GetAttachParentActor(), nil
    if on and on:IsValid() then slow = rests[on:GetAddress()] end
    if slow == nil then slow = Alone(wheel, name, awake) end -- it lies somewhere, or in something that is no car
    Pace(wheel, name, slow)
  end
end
local function Back()
  for _, class in ipairs({ CAR, WHEEL }) do
    for _, it in ipairs(All(class)) do pcall(function() if own[it:GetFullName()] then it:SetActorTickInterval(own[it:GetFullName()]) end end) end
  end
  own, since, now = {}, {}, {}
end

function M.Init(a)
  api = a
  api.GameLoop(EVERY, parts.New("idle", Work, Back).Run)
end
function M.Forget() own, since, now = {}, {}, {} end
return M
