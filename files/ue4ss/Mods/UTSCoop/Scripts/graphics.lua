-- graphics.lua: v0.13.0. The highest level of the menu (4, "Cinematic") as it should be: shadows and fog at their best, but things up to the usual
-- distance: the level itself says 10 times as far, that is 36 000 draw calls and 15 pictures a second.
-- v0.20.0: the shadows of the sun reach as far as in the game. Twice as far was the only thing here that made a picture dearer; who wants it sets ShadowReach.
-- Below 4 nothing is changed. A console command counts more than the menu, so what was set once follows the level from then on.
local M = {}
local parts = require("parts")
local TOP = 4
local VALUES = { -- for the levels 0 to 4: BaseScalability.ini of the engine, the last one is ours
  { quality = "GetViewDistanceQuality", name = "r.ViewDistanceScale", 0.4, 0.6, 0.8, 1, 1 },
  { quality = "GetShadowQuality", name = "r.Shadow.MaxResolution", 512, 1024, 1024, 2048, 4096 },
  { quality = "GetShadowQuality", name = "r.Shadow.MaxCSMResolution", 512, 1024, 2048, 2048, 4096 },
  { quality = "GetShadowQuality", name = "r.Shadow.RadiusThreshold", 0.06, 0.05, 0.04, 0.01, 0 }, -- one that the engine does not know reads 0 too
  { quality = "GetShadowQuality", name = "r.VolumetricFog.GridPixelSize", 8, 8, 16, 8, 8 }, -- at 0 and 1 there is no such fog. v0.15.0: 4 took a third of the frame in a house and looks the same
  { quality = "GetShadowQuality", name = "r.VolumetricFog.HistoryMissSupersampleCount", 4, 4, 4, 4, 16 },
}
local api, reach
local set = {}  -- name -> { was, now }
local suns = {} -- address -> { distance, cascades }: its own values

local function Read(name) return StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):GetConsoleVariableFloatValue(name) end
local function Write(name, v) api.Console(string.format("%s %g", name, v)) end
local function Suns()
  local out = {}
  for _, sun in ipairs(FindAllOf("DirectionalLightComponent") or {}) do if sun:IsValid() and sun:GetOwner():IsValid() then out[#out + 1] = sun end end
  return out
end
local function Work()
  if not api.WorldReady() then return end
  local settings = StaticFindObject("/Script/Engine.Default__GameUserSettings")
  parts.Need(settings:IsValid(), "Default__GameUserSettings")
  parts.Object(settings, "GetGameUserSettings")
  local user, level = settings:GetGameUserSettings(), {}
  parts.Need(user:IsValid(), "GetGameUserSettings")
  for _, q in ipairs({ "GetViewDistanceQuality", "GetShadowQuality" }) do
    parts.Object(user, q)
    level[q] = user[q](user)
    parts.Need(math.type(level[q]) == "integer" and level[q] >= 0 and level[q] <= TOP, q)
  end
  local list = Suns()
  parts.Need(#list > 0, "DirectionalLightComponent")
  for _, sun in ipairs(list) do
    parts.Number(sun, "DynamicShadowDistanceMovableLight", 0, 1e7); parts.Number(sun, "DynamicShadowCascades", 0, 10)
    parts.Object(sun, "SetDynamicShadowDistanceMovableLight"); parts.Object(sun, "SetDynamicShadowCascades")
  end
  for _, v in ipairs(VALUES) do
    local want, now, k = v[level[v.quality] + 1], Read(v.name), set[v.name]
    parts.Need(type(now) == "number" and (now ~= 0 or v[TOP + 1] == 0), v.name)
    if (k or level[v.quality] == TOP) and not (k and k.now == want) and math.abs(now - want) > 1e-4 then
      Write(v.name, want)
      set[v.name] = { was = k and k.was or now, now = want }
    end
  end
  for _, sun in ipairs(list) do
    local a, top, far = sun:GetAddress(), level.GetShadowQuality == TOP, sun.DynamicShadowDistanceMovableLight
    local own = suns[a]
    if own and math.abs(far - own[1] * reach) > 1 then own = nil end -- a new sun at an old address
    if top and reach > 1 and not own then
      own = { far, sun.DynamicShadowCascades }
      sun:SetDynamicShadowDistanceMovableLight(own[1] * reach); sun:SetDynamicShadowCascades(math.max(4, own[2]))
    elseif own and not top then
      sun:SetDynamicShadowDistanceMovableLight(own[1]); sun:SetDynamicShadowCascades(own[2])
      own = nil
    end
    suns[a] = own
  end
end
local function Back()
  for name, k in pairs(set) do pcall(Write, name, k.was) end
  for _, sun in ipairs(Suns()) do
    local own = suns[sun:GetAddress()]
    if own then pcall(function() sun:SetDynamicShadowDistanceMovableLight(own[1]) end); pcall(function() sun:SetDynamicShadowCascades(own[2]) end) end
  end
  set, suns = {}, {}
end

function M.Init(a)
  api, reach = a, tonumber(a.cfg.ShadowReach) or 1
  if reach < 1 or reach > 12 then reach = 1 end
  -- The host's own mod does the same, twice would be 4 times as far. It lies beside this one, or in the game when this one lies in the Workshop (v0.21.0)
  local beside, game = debug.getinfo(1, "S").source:match("^@(.*)[/\\]UTSCoop[/\\]"), require("build").Folder()
  for _, mods in pairs({ beside, game and game .. "\\UnderTheSandREDUX\\Binaries\\Win64\\ue4ss\\Mods" }) do
    local other = io.open(mods .. "\\UTSGraphics\\enabled.txt", "rb")
    if other then other:close(); api.P("graphics: left to the mod UTSGraphics"); return end
  end
  api.GameLoop(2000, parts.New("graphics", Work, Back).Run)
end
return M
