-- jam.lua: v0.17.0. A rim with less than 25 of 100 may jam: every 2 minutes above 40 the game rolls the dice for each wheel (_ITEM_WheelBody_Parent, timerTryJammed), and a jammed
-- wheel stays so until it is taken off and put on again. Each PC rolled for itself: a wheel that was whole for one player stood still for the other (first real game, 29.12.2026, B-89).
-- Now only the host's dice count, and a wheel that has been repaired to 25 or more turns again on both PCs.
local parts = require("parts")
local M = {}
local api, part
local WHOLE = 25000                  -- of 100000: below it the game may jam it
local TIMER = "timerTryJammed"
local TIRE, JAMMED = "/VehicleSystemPlugin/VehicleAssets/PhysMat/Tire.Tire", "/Game/_EFFECTS/PhysMaterials/Tires/PHYS_Tire_Jammed.PHYS_Tire_Jammed"
local told = {}                      -- host: car -> what the friend has been told, at = when
local set = {}                       -- friend: the very same car and wheel -> the host has said that it is jammed
local freed = {}                     -- friend: the same -> when he has put it on anew himself

local function Kismet() return StaticFindObject("/Script/Engine.Default__KismetSystemLibrary") end
local function Wheels(car) -- name of the wheel on the car, the same on both PCs -> wheel, its rim
  local out = {}
  for i = 1, #car.Wheels do
    local wheel = car.Wheels[i]
    local rim = wheel:IsValid() and wheel.MyItem
    if rim and rim:IsValid() and not rim.bActorIsBeingDestroyed then
      parts.Need(type(rim.JammedInCar) == "boolean", "JammedInCar")
      out[wheel:GetFName():ToString()] = { wheel = wheel, rim = rim }
    end
  end
  return out
end
local function Strength(rim)
  local v, max = {}, {}
  rim:GetParameterCurrent("Durability", v, {}, max, {})
  return (max.MaxValue or 0) > 0 and v.Value or nil
end
local function Surface(w, path) -- without the material the wheel still stands or turns, it only slides otherwise
  local m = StaticFindObject(path)
  if m:IsValid() then w.wheel.WheelMesh:SetPhysMaterialOverride(m) end
end
local function Free(car, w)
  w.rim.JammedInCar = false
  Surface(w, TIRE)
  parts.Object(car, "UpdateWheelLocks"); car:UpdateWheelLocks() -- by the brakes and the gear, as the game does it
end
local function Jam(w)
  w.rim.JammedInCar = true -- from now on the game itself stops the wheel in every picture
  Surface(w, JAMMED)
end

local function Host()
  for key, car in pairs(api.Seats.CarsByKey()) do
    local list = {}
    for name, w in pairs(Wheels(car)) do
      if w.rim.JammedInCar and (Strength(w.rim) or 0) >= WHOLE then
        Free(car, w); Kismet():K2_UnPauseTimer(w.rim, TIMER) -- the game has stopped its dice when it jammed
        api.P("jam: " .. name .. " of " .. key .. " is repaired, it turns again")
      end
      if w.rim.JammedInCar then list[#list + 1] = name end
    end
    table.sort(list)
    local id, now = car:GetFullName(), table.concat(list, ",")
    if not told[id] or told[id].what ~= now or os.time() - told[id].at >= 10 then
      told[id] = { what = now, at = os.time() }
      api.Send("JAM|" .. key .. "|" .. now)
    end
  end
end
local function Friend()
  for key, car in pairs(api.Seats.CarsByKey()) do
    for name, w in pairs(Wheels(car)) do
      local id = car:GetFullName() .. name
      Kismet():K2_PauseTimer(w.rim, TIMER) -- no dice of his own; every time, a wheel put on starts them anew
      if set[id] and not w.rim.JammedInCar then -- taken off and put on again
        set[id], freed[id] = nil, os.time()
        api.Send("UNJAM|" .. key .. "|" .. name)
      elseif not set[id] and w.rim.JammedInCar then Free(car, w) end
    end
  end
end
local function OnJam(rest)
  if api.NetRole() ~= "client" or not api.Placed() then return end
  local key, list = rest:match("^([^|]+)|(.*)$")
  local car = key and api.Seats.CarByKey(key)
  if not car then return end
  local want = {}
  for name in list:gmatch("[^,]+") do want[name] = true end
  for name, w in pairs(Wheels(car)) do
    local id = car:GetFullName() .. name
    if want[name] and not set[id] and os.time() - (freed[id] or 0) >= 5 then set[id] = true; Jam(w)
    elseif not want[name] and set[id] then set[id] = nil; Free(car, w) end
  end
end
local function OnUnjam(rest)
  if api.NetRole() ~= "server" then return end
  local key, name = rest:match("^([^|]+)|([^|]+)$")
  local car = key and api.Seats.CarByKey(key)
  local w = car and Wheels(car)[name]
  if w and w.rim.JammedInCar then Free(car, w); Kismet():K2_UnPauseTimer(w.rim, TIMER) end
end
local function Work()
  local role = api.NetRole()
  if role == "server" and #api.RemotePCs() > 0 then Host() else told = {} end
  if role == "client" and api.Placed() then Friend() elseif role ~= "client" then set, freed = {}, {} end
end

function M.Forget() told, set, freed = {}, {}, {} end
function M.Init(a)
  api = a
  part = parts.New("jam", Work, function() end) -- a wheel stays as it is, the game goes on with it by itself
  api.On("JAM", function(rest) part.Run(function() OnJam(rest) end) end)
  api.On("UNJAM", function(rest) part.Run(function() OnUnjam(rest) end) end)
  api.GameLoop(1000, function() part.Run() end)
end
return M
