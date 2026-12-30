-- lights.lua: v0.13.0. The headlights of the game shine 20 to 25 m, that is 1.4 s at 60 km/h. Every lamp with "Headlight" in its name, on
-- a car or on a part, reaches HeadlightReach times as far, from its own value; as bright as before at the car.
-- At night the camera takes in more light (B-72): headlights three times as strong would burn the walls white, they give as much less, with any reach.
-- v0.17.0: with (1 - d2/r2)^5 a reach of three times is also 3.7 times as bright at 20 m, a white car there was one white spot (first real game, B-89). So at night they begin weaker: HeadlightNear.
local M = {}
local parts = require("parts")
local LIMIT, SMALL = "r.MinScreenRadiusForLights", 0.03 -- the game's 0.89 makes the engine leave out a big lamp altogether; 0.03 is the engine's own value and costs nothing (8.1 against 8.5 ms)
local api, reach, near, limit, part
local FIELDS = { "AttenuationRadius", "VolumetricScatteringIntensity", "Intensity" }
local HIGH = { 1e6, 1e6, 1e9 }
local lamps = {} -- address -> { lamp, own = its own three values, set = those it has now }; the lamps of the last round

local function Same(a, b) return math.abs(a - b) <= 1e-4 * math.abs(b) end
local function Headlights()
  local out, all = {}, FindAllOf("SpotLightComponent")
  for _, lamp in ipairs(all or {}) do
    -- a lamp without an owner is the pattern for new cars, they would get it twice
    if lamp:IsValid() and lamp:GetFName():ToString():find("Headlight", 1, true) and lamp:GetOwner():IsValid() then out[#out + 1] = lamp end
  end
  return out, all ~= nil
end
local function Put()
  local night = require("night")
  local more, shade = night.More()
  -- the air: a longer beam makes the fog glow, and in front of a dark land the haze hides the road (B-77)
  local times = { reach, shade / reach, (1 - (1 - near) * night.Dark()) / 2 ^ more }
  for _, k in pairs(lamps) do
    if k.lamp and k.lamp:IsValid() then
      for i, f in ipairs(FIELDS) do
        local now = k.lamp[f]
        if not (k.set[f] and Same(now, k.set[f])) then k.own[f], k.set[f] = now, now end -- the game has set it, or this is a new lamp at an old address
        local v = k.own[f] * times[i]
        if not Same(k.set[f], v) then k.set[f] = v; k.lamp["Set" .. f](k.lamp, v) end
      end
    end
  end
end
local function Work()
  if not api.WorldReady() then return end
  local now = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):GetConsoleVariableFloatValue(LIMIT)
  parts.Need(type(now) == "number" and now > 0, LIMIT)
  local list, any = Headlights()
  if #list == 0 and FindAllOf("Vehicle_DemoBase_C") then parts.Need(any, "SpotLightComponent"); parts.Need(false, "Headlight") end
  local seen = {}
  for _, lamp in ipairs(list) do
    for i, f in ipairs(FIELDS) do parts.Number(lamp, f, i == 1 and 1 or 0, HIGH[i]); parts.Object(lamp, "Set" .. f) end
    local a = lamp:GetAddress()
    seen[a] = lamps[a] or { own = {}, set = {} }
    seen[a].lamp = lamp
  end
  lamps = seen
  Put()
  if reach > 1 and now > SMALL * 1.01 then limit = limit or now; api.Console(LIMIT .. " " .. SMALL) end
end
local function Back()
  if limit then api.Console(LIMIT .. " " .. string.format("%.6f", limit)); limit = nil end
  for _, lamp in ipairs((Headlights())) do
    local k = lamps[lamp:GetAddress()]
    if k then for f, v in pairs(k.own) do pcall(function() lamp["Set" .. f](lamp, v) end) end end
  end
  lamps = {}
end
function M.Dim() if part then part.Run(Put) end end -- night.lua calls it whenever it turns the camera

function M.Init(a)
  api, reach = a, a.cfg.HeadlightReach == false and 1 or tonumber(a.cfg.HeadlightReach) or 3
  if reach < 1 or reach > 10 then reach = 3 end
  near = tonumber(a.cfg.HeadlightNear) or 0.5
  if reach == 1 or near < 0.1 or near > 1 then near = reach == 1 and 1 or 0.5 end -- with the reach of the game all is as in the game
  part = parts.New("headlights", Work, Back)
  api.GameLoop(2000, part.Run)
end
function M.Forget() for _, k in pairs(lamps) do k.lamp = nil end end -- a lamp of a closed world must not be read
return M
