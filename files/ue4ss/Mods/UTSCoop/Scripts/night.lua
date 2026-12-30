-- night.lua: v0.13.0. The night of the game is nearly as light as a dull day. Three levers, all in the game's own data:
-- the light (part "night"): OverallColor multiplies the sun, the light of the sky and the fog in every frame, AdjustBrightness is its brightness;
-- the picture of the sky (part "sky"): no light falls on it, its material has a colour of its own for the night, NightColor. By day the game does not use it;
-- the camera (part "lamps"): it takes in NightLamps times as much light at night, the first two give as much less. The ground and the sky stay as dark, all that shines by itself stands out.
-- The game keeps the first two in memory from world to world, so what it had by itself is remembered and always multiplied from there.
local M = {}
local parts = require("parts")
local api, file, own, host -- own: { light, sky, lamps } of this player; host: those of the host
local night, sky, lamps, glare -- the parts
local gain = 1             -- how much more light the camera takes in at full night
local CLEAR_LIGHT = 0.391  -- how bright a clear night of the game is: SkyLight x OverallColor
local CLEAR_SKY = 0.657    -- its painted sky: NightColor x OverallColor of the material
local world, done = nil, {} -- the weather object of this world; what was set last, nothing is done while it stays the same

local function Lum(c) return 0.2126 * c.R + 0.7152 * c.G + 0.0722 * c.B end
local function Value(v, low, high) v = tonumber((tostring(v or ""):gsub(",", "."))); return v and v >= (low or 0.02) and v <= (high or 1) and v or nil end
local function Lamps(v) return Value(v, 1, 10) end
local function Near(a, b) return math.abs(a - b) <= 1e-4 * math.max(math.abs(a), math.abs(b)) end
local function Now() return api.NetRole() == "client" and host or own end
local function Weather() -- nil: the world is not there yet
  if world and world:IsValid() then return world end
  if not api.WorldReady() then return nil end
  local w = FindFirstOf("BP_StylizedWeather_C")
  parts.Need(w and w:IsValid(), "BP_StylizedWeather_C")
  world = w
  return w
end

-- ---------- the numbers of the game ----------
local kept = { night = {}, sky = {} } -- part -> name of a thing -> { was = its own numbers, factor, find, write }
local function Own(part, object, what, at, fields, find, write)
  local id = object:GetFullName() .. " " .. what
  local k, same = kept[part][id], true
  for _, f in ipairs(fields) do
    if type(at[f]) ~= "number" then parts.Need(false, what) end
    same = same and k ~= nil and Near(at[f], k.was[f] * k.factor)
  end
  if not same then -- seen for the first time, or the game has read it again
    k = { was = {}, factor = 1, find = find, path = object:GetFullName():match(" (.+)$"),
      write = write or function(_, place, v) for f, x in pairs(v) do place[f] = x end end }
    for _, f in ipairs(fields) do k.was[f] = at[f] end
    kept[part][id] = k
  end
  return k
end
local function Put(k, factor, object, at) -- -> how many times it is brighter now
  if k.factor == factor then return 1 end
  local v, times = {}, factor / k.factor
  for f, x in pairs(k.was) do v[f] = x * factor end
  k.write(object, at, v)
  k.factor = factor
  return times
end
local function GiveBack(part) -- a thing may be gone by now: only what the engine still finds is written to
  for id, k in pairs(kept[part]) do
    pcall(function()
      local object = StaticFindObject(k.path)
      if object:IsValid() then Put(k, 1, object, k.find(object)) end
    end)
  end
  kept[part], done[part] = {}, nil
end
local function Same(part, ...) -- the same things and numbers as last time
  local now, old, same = { ... }, done[part], true
  for i, v in ipairs(now) do same = same and old ~= nil and old[i] == v end
  if not same then done[part] = nil end
  return same, now
end

-- ---------- the light ----------
local function Dark(rate) -- 0 by day, 1 by night. The game's own "Darkness", which brings the night to the painted sky, runs just like that
  return math.max(0, math.min(1, rate < 0.5 and (0.27 - rate) / 0.04 or (rate - 0.73) / 0.04))
end
local function Natural(target, dark) return 1 + (target / gain - 1) * dark end -- so much is left of the light of the game, like in the material of the sky
local function DarkCurve(w, curve, lightName, light, dark)
  parts.Number(curve, "AdjustBrightness", 1e-6, 1000)
  parts.Object(curve, "GetLinearColorValue")
  local k = Own("night", curve, "AdjustBrightness", curve, { "AdjustBrightness" }, function(o) return o end)
  local over, sky = curve:GetLinearColorValue(0), parts.Object(w, lightName):GetLinearColorValue(0)
  local night = Lum({ R = over.R * sky.R, G = over.G * sky.G, B = over.B * sky.B }) / k.factor
  local factor = light < 1 and night > 0 and math.min(1, CLEAR_LIGHT * light / night) or 1
  Put(k, Natural(factor, dark), curve, curve)
end
local RGB = { "R", "G", "B" }
local function NightWork()
  local w = Weather()
  if not w then return end
  local light, dark = Now()[1], Dark(parts.Number(w, "TimeRateFromLocal", 0, 1))
  local now, after = parts.Object(w, "CurrentOverallColor"), parts.Object(w, "NextOverallColor")
  local same, all = Same("night", light, dark, gain, now:GetAddress(), after:GetAddress())
  if same then return end
  DarkCurve(w, now, "CurrentSkyLightColor", light, dark)
  DarkCurve(w, after, "NextSkyLightColor", light, dark)
  local fog = parts.Object(w, "ExponentialHeightFog") -- it glows by itself, a little red, one sees that only in the dark
  parts.Object(fog, "SetVolumetricFogEmissive")
  local k = Own("night", fog, "VolumetricFogEmissive", fog.VolumetricFogEmissive, RGB, function(o) return o.VolumetricFogEmissive end,
    function(o, _, v) o:SetVolumetricFogEmissive({ R = v.R, G = v.G, B = v.B, A = 1 }) end)
  Put(k, Natural(light, dark), fog, fog.VolumetricFogEmissive)
  done.night = all
end

-- ---------- the picture of the sky ----------
local function Colours(m) -- name -> the colours that this material sets by itself
  local list, out = m.VectorParameterValues, {}
  local ok, gone = pcall(function() return list:IsValid() == false end)
  parts.Need(not (ok and gone), "VectorParameterValues")
  for i = 1, #list do out[list[i].ParameterInfo.Name:ToString()] = list[i].ParameterValue end
  return out
end
local function DarkMaterial(m, light, copy, atNight)
  local c = Colours(m)
  if not c.NightColor then -- the materials of the day have none
    if atNight then api.P("no NightColor in " .. m:GetFName():ToString() .. ": this sky stays as light as in the game") end
    return
  end
  local function Mine(name) return Own("sky", m, name, c[name], RGB, function(o) return Colours(o)[name] end) end
  local factor = 1
  if light < 1 then
    -- half way between "every weather the same number of times darker" and what the colours promise: in the pictures rain and thunder are then as dark as a clear night
    local bright = Lum(Mine("NightColor").was) * (c.OverallColor and Lum(c.OverallColor) or 1)
    if bright > 0 then factor = math.min(1, light * math.sqrt(CLEAR_SKY / bright)) end
  end
  for name, colour in pairs(c) do
    local star = name:find("^Star_") -- the stars stay as bright as they are
    if star or name == "NightColor" then
      local times = Put(Mine(name), star and 1 / factor or factor / gain, m, colour)
      if copy and times ~= 1 then -- the game blends from a copy that it has taken before
        local key = FName(name)
        local old = copy:K2_GetVectorParameterValue(key)
        copy:SetVectorParameterValue(key, { R = old.R * times, G = old.G * times, B = old.B * times, A = old.A })
      end
    end
  end
end
local function SkyWork()
  local w = Weather()
  if not w then return end
  local light, copy = Now()[2], parts.Object(w, "CurrentDynamicParam")
  local now, after = parts.Object(w, "CurrentParam"), parts.Object(w, "NextParam")
  local rate = w.TimeRateFromLocal
  local deep = type(rate) == "number" and Dark(rate) == 1
  local same, all = Same("sky", light, gain, now:GetAddress(), after:GetAddress(), deep)
  if same then return end
  parts.Object(copy, "K2_GetVectorParameterValue"); parts.Object(copy, "SetVectorParameterValue")
  parts.Need(Lum(copy:K2_GetVectorParameterValue(FName("NightColor"))) > 0, "NightColor") -- a colour that the material does not know is black
  DarkMaterial(now, light, copy, deep)
  DarkMaterial(after, light)
  done.sky = all
end

-- ---------- the camera ----------
local lights = require("lights")
local cameras, round, added, shade = {}, 0, 0, 1 -- full name -> its own { bias, override }; places on the road bring some of their own
local function Camera(thing, all)
  local s = parts.Object(thing, "Settings")
  parts.Number(s, "AutoExposureBias", -20, 20)
  parts.Need(type(s.bOverride_AutoExposureBias) == "boolean", "bOverride_AutoExposureBias")
  if not all and not s.bOverride_AutoExposureBias then return end -- it takes the one of the sky
  local id = thing:GetFullName()
  local k = cameras[id]
  if not (k and Near(s.AutoExposureBias, k.set)) then k = { bias = s.AutoExposureBias, override = s.bOverride_AutoExposureBias, set = s.AutoExposureBias }; cameras[id] = k end
  return k, s
end
local function Expose(thing, all, more)
  local k, s = Camera(thing, all)
  if not k or k.set == k.bias + more then return end
  s.bOverride_AutoExposureBias = more ~= 0 or k.override
  s.AutoExposureBias = k.bias + more
  k.set = k.bias + more
end
-- v0.17.0: the halo of the moon and of a lamp, and the reflections inside the lens, grow with the light that the camera takes in: three times as strong they blinded both (first real game, B-89).
-- They stay as strong as in the game; what a lamp lights is as bright as NightLamps says.
local GLARE = { BloomIntensity = "r.DefaultFeature.Bloom", LensFlareIntensity = "r.DefaultFeature.LensFlare" }
local glares = {} -- full name of the thing and the field -> its own { value, override }, set = what it has now
local function Dim(thing, all, times)
  local s = parts.Object(thing, "Settings")
  for field, variable in pairs(GLARE) do
    local flag, id = "bOverride_" .. field, thing:GetFullName() .. " " .. field
    parts.Number(s, field, 0, 1000)
    parts.Need(type(s[flag]) == "boolean", flag)
    local k = glares[id]
    if not (k and Near(s[field], k.set)) then k = { value = s[field], override = s[flag], set = s[field] }; glares[id] = k end
    if all or k.override then
      local own = k.value
      if times ~= 1 and not k.override and StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):GetConsoleVariableIntValue(variable) == 0 then own = 0 end -- the game does without it
      local v = own * times
      if not Near(k.set, v) or s[flag] ~= (times ~= 1 or k.override) then s[flag] = times ~= 1 or k.override; s[field] = v; k.set = v end
    end
  end
end
local function GlareWork()
  local w = Weather()
  if not w then return end
  local times = 2 ^ -added
  Dim(parts.Object(w, "PostProcess"), true, times)
  for _, v in ipairs(FindAllOf("PostProcessVolume") or {}) do if v:IsValid() then Dim(v, false, times) end end
end
local function GlareBack()
  local list = FindAllOf("PostProcessVolume") or {}
  local w = FindFirstOf("BP_StylizedWeather_C")
  if w and w:IsValid() then list[#list + 1] = w.PostProcess end
  for _, thing in ipairs(list) do pcall(function()
    for field in pairs(GLARE) do
      local k = glares[thing:GetFullName() .. " " .. field]
      if k then thing.Settings[field], thing.Settings["bOverride_" .. field] = k.value, k.override end
    end
  end) end
  glares = {}
end
local function LampsWork()
  local w = Weather()
  if not w then return end
  local now = Now()
  -- "1 1" is the night of the game, with its lamps; without the two others the whole night would be lighter
  gain = (night.off or sky.off or now[1] == 1 and now[2] == 1) and 1 or now[3]
  local dark = Dark(parts.Number(w, "TimeRateFromLocal", 0, 1))
  round = (round + 1) % 20
  local land = night.off and 1 or 1 + (now[1] - 1) * dark -- so much is left of the light on the ground
  local same, all = Same("lamps", gain, dark, land)
  if same and round ~= 1 then return end
  local more = -math.log(1 - (1 - 1 / gain) * dark, 2) -- the ground and the sky get darker all the way, never lighter in between
  if dark == 1 then more = math.log(gain, 2) end
  Expose(parts.Object(w, "PostProcess"), true, more)
  for _, v in ipairs(FindAllOf("PostProcessVolume") or {}) do if v:IsValid() then Expose(v, false, more) end end
  done.lamps = all
  if more ~= added or land ~= shade then added, shade = more, land; lights.Dim() end
  glare.Run()
end
function M.Dark() -- v0.15.1: 0 by day, 1 at night; 0 as well when the hour is not known, the parts above say so in the log
  local rate = world and world:IsValid() and world.TimeRateFromLocal
  return type(rate) == "number" and rate >= 0 and rate <= 1 and Dark(rate) or 0
end
function M.More() return added, shade end -- so much brighter does the camera make everything now, 1 = twice; so dark is the ground
local function LampsBack()
  gain = 1
  local list = FindAllOf("PostProcessVolume") or {}
  local w = FindFirstOf("BP_StylizedWeather_C")
  if w and w:IsValid() then list[#list + 1] = w.PostProcess end
  for _, thing in ipairs(list) do pcall(function()
    local k, s = cameras[thing:GetFullName()], thing.Settings
    if k then s.AutoExposureBias, s.bOverride_AutoExposureBias = k.bias, k.override end
  end) end
  cameras, added, shade = {}, 0, 1
  lights.Dim(); GlareBack()
end

-- ---------- what the players say ----------
function M.Tell() if api.NetRole() == "server" then api.Send(string.format("NIGHT|%g|%g|%g", own[1], own[2], own[3])) end end
function M.Command(words) -- "coop night 0.1": the ground, "coop night 0.1 0.1": the ground and the sky
  if api.NetRole() == "client" then api.Show(api.L("Ночь задаёт хост: команду вводит он.")); return end
  local light, sky = Value(words[1]), Value(words[2])
  if not light or #words > 2 or words[2] and not sky then
    api.Show(api.L("Пример: coop night 0.1 (земля) или coop night 0.1 0.1 (земля и небо).\nОт 0.02 до 1, где 1 = как в игре. Сейчас: ") .. string.format("%g %g", own[1], own[2]))
    return
  end
  own = { light, sky or own[2], own[3] }
  local text = string.format("%g %g", own[1], own[2])
  if not api.ReplaceFile(file, text) then api.P("cannot save the night") end
  api.P("night: " .. text)
  api.Show(api.L("Свет ночью, земля и небо: ") .. text)
  M.Tell()
end

function M.Init(a)
  api = a
  file = api.Dir() .. "utscoop_night.txt" -- written by the command, it counts more than config.lua
  own = { Value(api.cfg.NightLight) or 0.1, Value(api.cfg.NightSky) or 0.1, Lamps(api.cfg.NightLamps) or 3 }
  local l, s = (api.ReadFile(file) or ""):match("^%s*(%S+)%s+(%S+)%s*$")
  if Value(l) and Value(s) then own[1], own[2] = Value(l), Value(s) end
  api.On("NIGHT", function(rest)
    local light, picture, lamp = rest:match("^([^|]+)|([^|]+)|([^|]+)$")
    if Value(light) and Value(picture) and Lamps(lamp) then host = { Value(light), Value(picture), Lamps(lamp) } end
  end)
  night = parts.New("night", NightWork, function() GiveBack("night") end)
  sky = parts.New("sky", SkyWork, function() GiveBack("sky") end)
  lamps = parts.New("lamps", LampsWork, LampsBack)
  glare = parts.New("glare", GlareWork, GlareBack)
  local function Once() lamps.Run(); night.Run(); sky.Run() end -- 0.4 ms
  function M.Look()
    Once()
    if gain ~= 1 and (night.off or sky.off) then Once() end -- one has just failed: the camera of the night goes at once, else there is a bright picture (B-77)
  end
  api.GameLoop(100, M.Look)
  local rate
  api.GameLoop(16, function() -- only reads the hour: when it jumps, a camera of the night would make the day white for some pictures
    if not (world and world:IsValid()) then return end
    local now, old = world.TimeRateFromLocal, rate
    rate = type(now) == "number" and now or nil
    if rate and old and math.abs(rate - old) > 0.005 then M.Look() end
  end)
end
function M.Forget() world, done = nil, {} end -- what is ours is known by its value, not by the world
return M
