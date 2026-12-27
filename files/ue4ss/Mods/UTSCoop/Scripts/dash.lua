-- dash.lua: v0.15.1. In the dark night (v0.13.0) the instruments of a car cannot be read: only the light of the sky fell on them.
-- Two small warm lamps for each car, no shadows: one in front of the instruments, a weaker and wider one for the rest of the panel.
-- They are on at night, while somebody sits in the car, its engine runs or its headlights are on. Each PC makes its own, nothing is sent.
local M = {}
local parts = require("parts")
local CAR, HERO, LAMP = "Vehicle_DemoBase_C", "BP_Hero_C", "/Script/Engine.PointLightComponent"
local WARM = { R = 1, G = 0.55, B = 0.22, A = 1 }
local GAUGES = { power = 0.25, radius = 40, out = 14 } -- cm: so far from the middle of the two instruments towards the eyes of the driver
local PANEL = { power = 1.5, radius = 72, out = 22 }   -- the same from the middle between the speedometer and the radio; wider, and the roof is lit
local api, strength, part
local cars = {} -- address of a car -> { name, lamps = { { it, power }, ... } }

local function Here(o) return (type(o) == "userdata" or type(o) == "table") and o:IsValid() end
local function Place(car, name) local l = parts.Object(car, name):K2_GetComponentLocation(); return { l.X, l.Y, l.Z } end
local function Middle(a, b) return { (a[1] + b[1]) / 2, (a[2] + b[2]) / 2, (a[3] + b[3]) / 2 } end
local function Towards(from, to, way)
  local d = { to[1] - from[1], to[2] - from[2], to[3] - from[3] }
  local long = math.sqrt(d[1] ^ 2 + d[2] ^ 2 + d[3] ^ 2)
  parts.Need(long > 5 and long < 400, "camInside") -- the eyes are not in the cab: better no lamp than one in the sky
  way = math.min(way, long * 0.6)                  -- never behind the eyes
  for i = 1, 3 do from[i] = from[i] + d[i] / long * way end
  return from
end
local function Local(car, p) -- place in the world -> place in the car
  local o, out = car:K2_GetActorLocation(), {}
  local d = { p[1] - o.X, p[2] - o.Y, p[3] - o.Z }
  for i, name in ipairs({ "GetActorForwardVector", "GetActorRightVector", "GetActorUpVector" }) do
    local v = car[name](car)
    out[i] = d[1] * v.X + d[2] * v.Y + d[3] * v.Z
  end
  return { X = out[1], Y = out[2], Z = out[3] }
end
local function Lamp(car, kind, p)
  local class = StaticFindObject(LAMP)
  parts.Need(class:IsValid(), LAMP); parts.Object(car, "AddComponentByClass"); parts.Object(car, "FinishAddComponent")
  local at = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = Local(car, p), Scale3D = { X = 1, Y = 1, Z = 1 } }
  local it = car:AddComponentByClass(class, false, at, true) -- finished below: the engine reads these three only once
  parts.Need(Here(it), "AddComponentByClass")
  it.bUseInverseSquaredFalloff, it.LightFalloffExponent, it.CastShadows = false, 2, false
  car:FinishAddComponent(it, false, at)
  it:SetAttenuationRadius(kind.radius); it:SetLightColor(WARM, true)
  it:SetSpecularScale(0.2); it:SetVolumetricScatteringIntensity(0) -- no spot in the glass, no glowing air in the cab
  it:SetIntensity(0)
  return { it = it, power = kind.power, now = 0 }
end
local function Equip(car) -- the places of the instruments are those of the car itself, there is no list of models
  local eye = Place(car, "camInside")
  local speed, fuel, radio = Place(car, "actorScaleSpeedometer"), Place(car, "actorScaleFuel"), Place(car, "childMagnitola")
  local gauges, panel = Towards(Middle(speed, fuel), eye, GAUGES.out), Towards(Middle(speed, radio), eye, PANEL.out) -- all places first, then the lamps
  return { Lamp(car, GAUGES, gauges), Lamp(car, PANEL, panel) }
end
local said = {} -- class of a car -> true
local function TryEquip(car) -- a new model may lack one of the instruments: only that car stays dark
  local ok, lamps = pcall(Equip, car)
  if ok then return lamps end
  local class = car:GetClass():GetFName():ToString()
  if not said[class] then said[class] = true; api.P("dash: no light in " .. class .. ", " .. (type(lamps) == "table" and lamps.gone and lamps.gone .. " not found" or tostring(lamps))) end
  return {}
end
local function Used(car, heroes)
  if car.EngineRunning == true or car.HeadlightOn == true then return true end
  for _, hero in ipairs(heroes) do
    local a, b = hero.ImInCar, hero:GetAttachParentActor()
    if Here(a) and a:GetAddress() == car:GetAddress() or Here(b) and b:GetAddress() == car:GetAddress() then return true end
  end
  return false
end
local function Shine(lamps, times)
  for _, l in ipairs(lamps) do
    local v = l.power * times
    if math.abs(v - l.now) > 0.005 * l.power and Here(l.it) then l.now = v; l.it:SetIntensity(v) end
  end
end
local function All(class)
  local out = {}
  for _, it in ipairs(FindAllOf(class) or {}) do if it:IsValid() and not it.bActorIsBeingDestroyed then out[#out + 1] = it end end
  return out
end
local function Work()
  if not api.WorldReady() then return end
  local night = require("night")
  local dark = night.Dark()
  if dark <= 0 and next(cars) == nil then return end -- by day there is nothing to do, not even to look for cars
  local gain = 2 ^ night.More()                      -- the camera takes in more light at night (B-72), the lamp gives as much less
  local heroes, seen = All(HERO), {}
  for _, car in ipairs(All(CAR)) do
    local a, name = car:GetAddress(), car:GetFullName()
    local k = cars[a]
    if k and (k.name ~= name or k.lamps[1] and not Here(k.lamps[1].it)) then k = nil end -- another car at an old address
    local on = dark > 0 and Used(car, heroes)
    if on and not k then k = { name = name, lamps = TryEquip(car) } end
    if k then Shine(k.lamps, on and strength * dark / gain or 0) end
    seen[a] = k
  end
  cars = seen
end
local function Back()
  for _, k in pairs(cars) do
    for _, l in ipairs(k.lamps) do pcall(function() if l.it:IsValid() then l.it:K2_DestroyComponent(l.it:GetOwner()) end end) end
  end
  cars = {}
end

function M.Init(a)
  api, strength = a, tonumber(a.cfg.DashLight) or 1
  if strength == 0 then return end
  if strength < 0 or strength > 10 then strength = 1 end
  part = parts.New("dash", Work, Back)
  api.GameLoop(300, part.Run)
end
function M.Forget() cars = {} end -- the lamps went with their world
return M
