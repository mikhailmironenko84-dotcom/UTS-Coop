-- gestures.lua: v0.19.0. Waving, calling over, thumb up, three dances, a cigarette. The game has no such animations: pose.lua turns the bones of the
-- figure, on both PCs by itself. The line only carries "he began" and "he stopped". While he waves or dances he sees himself from outside.
-- v0.19.1: he smokes on foot, at the wheel and beside the driver, and sees his hand with the cigarette through his own eyes.
local parts = require("parts")
local Pos = require("pose")
local M = {}
local api, part
local mine, his = nil, nil -- { n, since, side, yaw }: which one, since when, with which hand; yaw: where the body goes on looking while he sees himself from outside and his mouse turns only the camera
local arm, cam = nil, nil -- he looks from outside, on foot
local shown = nil -- what of the own figure is seen, see Figure
local held = false -- the key for the view is down
local tied, rode, lit, tint, day = false, nil, nil, 1, nil -- see the smoke
local Props = {} -- true: the own cigarette, false: the one of the other player
local CIGARETTE = 7
local HERE = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = 0 }, Scale3D = { X = 1, Y = 1, Z = 1 } }

local function New(actor, class) return parts.Need(actor:AddComponentByClass(StaticFindObject("/Script/Engine." .. class), false, HERE, false), class) end
local function Full(me) local i = me.ItemsInHand[me.ItemInHandIndex + 1]; return i and i:IsValid() or false end
local function Free(me) return not me.ImSitting and not me:GetAttachParentActor():IsValid() and not require("players").Asleep() end -- on his feet
local function Still(me)
  local v = me:GetVelocity()
  return v.X ^ 2 + v.Y ^ 2 + v.Z ^ 2 < 400 and Free(me)
end
local function Side(me, drives) return (drives or Full(me)) and "l" or "r" end -- the other hand is on the wheel or has something in it
local function Outside(me, side) -- side: from before him, where that arm is: from behind his own back hides it. Without it his mouse goes around him
  local pc = api.LocalPC()
  arm, cam = New(me, "SpringArmComponent"), New(me, "CameraComponent")
  arm.TargetArmLength, arm.bUsePawnControlRotation = 260, not side
  arm:K2_SetRelativeLocationAndRotation({ X = 0, Y = 0, Z = 35 }, { Pitch = -8, Yaw = side == "l" and 150 or -150, Roll = 0 }, false, {}, true)
  cam:K2_AttachToComponent(arm, FName("SpringEndpoint"), 2, 2, 2, false)
  cam:SetFieldOfView(90)
  me.FollowCamera:SetActive(false, false); cam:SetActive(true, false) -- the engine looks through the one that is on
  pc.MyHUD:SetVisibleCrosshair(false)
  me:SetVisibilityCurrentItemInHand(true) -- true hides it
end
local function Inside() -- through his own eyes again
  if not (cam or arm) then return end
  local me, pc = api.LocalHero(), api.LocalPC()
  local old = { cam or false, arm or false }
  arm, cam = nil, nil
  if not (me and pc) then return end
  for _, c in ipairs(old) do if c and c:IsValid() then c:K2_DestroyComponent(me) end end
  me.FollowCamera:SetActive(true, false)
  pc.MyHUD:SetVisibleCrosshair(true)
  me:SetVisibilityCurrentItemInHand(false)
end
local function Room() -- a wall before him pushes that camera into his chest: from behind then
  if not (cam and arm) or arm.bUsePawnControlRotation then return end
  local a, c = arm:K2_GetComponentLocation(), cam:K2_GetComponentLocation()
  if (a.X - c.X) ^ 2 + (a.Y - c.Y) ^ 2 < 120 ^ 2 then arm.bUsePawnControlRotation = true end
end
local function Tell()
  require("players").Act(true, mine)
  api.Send(mine and string.format("GEST|%d|%s|%s", mine.n, mine.side, mine.yaw and math.floor(mine.yaw) or "") or "GEST|0")
end
local function Stop()
  if not mine then return end
  Inside()
  if mine.look then require("seats").Look(false) end
  mine = nil; Tell()
end
local function Figure(me) -- through his own eyes he sees only the arm that smokes, from outside all of himself. What the passenger sees from outside is the work of seats.lua
  local want, at, eyes = nil, nil, false
  if mine then
    local car, drives = require("players").Car(me)
    local out = cam ~= nil
    if car then out = drives and car.camOutside:IsActive() or not drives and require("seats").Outside() end
    if out and car and not drives then want = "seats"
    elseif out or mine.n == CIGARETTE then
      at, eyes = car or true, not out
      want = (eyes and "eyes " or "whole ") .. (car and tostring(drives) .. car:GetFullName() or "")
    end
  end
  if want == shown then return end
  local was = shown
  shown = want
  if want ~= "seats" and (want or was ~= "seats") then require("players").Own(at, eyes) end
end
local function Start(n)
  local me = api.LocalHero()
  if not me or api.NetRole() == "client" and not api.Placed() then return end
  if mine and mine.n == n then return Stop() end -- the same once more: enough
  local car, drives = require("players").Car(me)
  if drives and n < CIGARETTE then api.Show(api.L("За рулём руки заняты."), 4); return end
  local still = Still(me)
  if n > 3 and n < CIGARETTE and not still then api.Show(api.L("Танцевать можно только стоя на месте."), 4); return end
  local yaw = mine and mine.yaw or api.LocalPC():GetControlRotation().Yaw
  Stop()
  mine = { n = n, since = os.clock(), side = Side(me, drives), full = Full(me) }
  if n < CIGARETTE then
    if Free(me) then Outside(me, n < 4 and mine.side); mine.yaw = still and n > 3 and yaw or nil
    elseif car then mine.look = require("seats").Look(true) end
  end
  Tell()
end

-- ---------- the cigarette ----------
local TIRE = "/VehicleSystemPlugin/VehicleAssets/Particles/Skid/P_WheelSkidAndSmoke.P_WheelSkidAndSmoke" -- the smoke of a tire, very small
local PAINT = "/Game/Fire_Spells_Traps_VFXpack/MAP/MAP_Materials/MI_Emissive.MI_Emissive"
local function Smoke(body, bone, at, turn, size, world)
  local effect = StaticFindObject(TIRE)
  if not effect:IsValid() then return nil end
  return StaticFindObject("/Script/Engine.Default__GameplayStatics"):SpawnEmitterAttached(effect, body, FName(bone), { X = at[1], Y = at[2], Z = at[3] },
    turn, { X = size, Y = size, Z = size }, world and 1 or 0, true, 0, true)
end
local function Breath(me) -- before his own eyes. The place is where he looks now; then it goes with the cab, not with his look
  local eyes, car = api.LocalPC().PlayerCameraManager, require("players").Car(me)
  local turn, at = Pos.Turn(eyes:GetCameraRotation()), eyes:GetCameraLocation()
  local d = Pos.rot(turn, { 20, 0, -12 })
  return Smoke(car and car.VehicleMesh or me.FollowCamera, "None", { at.X + d[1], at.Y + d[2], at.Z + d[3] }, Pos.Rotator(Pos.mul(turn, Pos.BLOW)), car and 0.04 or 0.1, true) -- in a cab it stays: at 0.1 it hid the road for 2 s
end
local function Out(smoke) if smoke and smoke:IsValid() then smoke:Deactivate() end end -- what is in the air fades, then the game takes it away
local function Paint(c, colour, glow)
  local paint = StaticFindObject(PAINT)
  if not paint:IsValid() then LoadAsset(PAINT:match("^[^.]+")); paint = StaticFindObject(PAINT) end
  if not paint:IsValid() then return end -- then it is grey
  local own = c:CreateDynamicMaterialInstance(0, paint, FName("None"))
  own:SetVectorParameterValue(FName("Color"), { R = colour[1], G = colour[2], B = colour[3], A = 1 })
  own:SetScalarParameterValue(FName("Emissive"), glow)
end
local function Rod(p, fig, body, bone, at, size, colour, glow) -- a piece of the cigarette
  local c = New(fig, "StaticMeshComponent")
  p.rods[#p.rods + 1] = c
  c:SetCollisionEnabled(0)
  c:SetStaticMesh(parts.Need(StaticFindObject("/Engine/BasicShapes/Cylinder.Cylinder"), "Cylinder"))
  c:K2_AttachToComponent(body, FName(bone), 2, 2, 2, false)
  c:K2_SetRelativeLocationAndRotation({ X = at[1], Y = at[2], Z = at[3] }, { Pitch = 0, Yaw = 0, Roll = 90 }, false, {}, true)
  c:SetRelativeScale3D({ X = size[1], Y = size[1], Z = size[2] })
  Paint(c, colour, glow)
end
local function Cigarette(who, act, hero)
  local p = Props[who]
  local body = act and act.n == CIGARETTE and hero and require("players").Body(hero) or nil
  local eyes = who and shown and shown:find("^eyes") and true or false
  local id = body and body:GetFullName() .. act.side .. tostring(eyes)
  if p and p.id ~= id then
    Out(p.thin); Out(p.breath)
    for _, c in ipairs(p.rods) do if c:IsValid() then c:K2_DestroyComponent(c) end end
    Props[who], p = nil, nil
  end
  if not body then return end
  local bone, k = "hand_" .. act.side, act.side == "l" and 1 or -1
  if not p then
    p = { id = id, rods = {} }
    Props[who] = p
    local x, y, z = 13, -1.2, 0
    if eyes then x, y, z = 17, -2.2, -1 end -- between the tips of his fingers: deeper in the hand he would not see it
    Rod(p, hero.refHeroChar, body, bone, { x * k, y * k, z }, { 0.009, 0.085 }, { 0.85, 0.83, 0.78 }, 0)
    if eyes then Rod(p, hero.refHeroChar, body, bone, { x * k, (y - 4.6) * k, z }, { 0.0095, 0.007 }, { 1, 0.25, 0.03 }, 1.5) end -- its end glows
    p.thin = Smoke(body, bone, { x * k, (y - 4.3) * k, z }, Pos.UP, 0.02)
    if p.thin then p.thin:SetAbsolute(false, true, false) end -- up, however he holds it
  end
  local t, s = (os.clock() - act.since) % Pos.SMOKE.round, Pos.SMOKE
  local breath = t > s.out and t < s.done
  if breath and not p.breath then p.breath = (eyes and Breath(hero) or not eyes and Smoke(body, "head", Pos.MOUTH_AT, Pos.BREATH, 0.06)) or false
  elseif not breath and p.breath ~= nil then Out(p.breath); p.breath = nil end
end

-- the smoke of a tire stays in the world where it was made: at 60 km/h it was gone before he saw it. So while somebody smokes in a car it goes with him
-- shortcut: every smoke of this effect does so meanwhile, that of the tires too; an own effect would need a pak
local function Smokers()
  for _, x in ipairs({ { mine, api.LocalHero() }, { his, api.OtherHero() } }) do
    if x[1] and x[1].n == CIGARETTE then
      lit = os.clock()
      if x[2] and require("players").Car(x[2]) then rode = lit end
    end
  end
end
local function Lately(t) return t and os.clock() - t < 5 or false end -- the last breath has gone by then
local tie = parts.New("smoke in a car", function()
  local now = Lately(rode)
  if now == tied then return end
  tied = now
  local effect = StaticFindObject(TIRE)
  if effect:IsValid() then effect.Emitters[2].LODLevels[1].RequiredModule.bUseLocalSpace = now end
end)
-- it shines by itself, at night as bright as by day: in a dark cab one saw nothing else. So at night it has a quarter of its colour, as long as somebody smokes
local dim = parts.New("smoke at night", function()
  local now = Lately(lit) and 1 - 0.75 * math.floor(require("night").Dark() * 20) / 20 or 1
  if now == tint then return end
  local effect, colour = StaticFindObject(TIRE), nil
  if not effect:IsValid() then return end
  local all = effect.Emitters[2].LODLevels[1].Modules
  for i = 1, #all do if all[i]:GetClass():GetFName():ToString() == "ParticleModuleColorOverLife" then colour = all[i].ColorOverLife.Table.Values end end
  parts.Need(colour and #colour > 0, "ColorOverLife")
  if not day then day = {}; for i = 1, #colour do day[i] = colour[i] end end
  for i = 1, #colour do colour[i] = day[i] * now end
  tint = now
end)
local look = parts.New("cigarette from outside", function() -- on foot too, with the key with which a driver does
  local down = require("seats").ViewKey(api.LocalPC())
  if down and not held then if cam then Inside() else Outside(api.LocalHero()) end end
  held = down
end)

local function Work()
  if api.NetRole() == "standalone" then return end
  local me, players = api.LocalHero(), require("players")
  if mine and me then
    local _, drives = players.Car(me)
    local still, short = Still(me), mine.n < CIGARETTE
    if api.LocalPC().PlayerState.StatHealth <= 0 or players.Asleep() or drives and short or Full(me) ~= mine.full
      or Pos.LAST[mine.n] and os.clock() - mine.since > Pos.LAST[mine.n] or short and mine.n > 3 and not still then Stop()
    else
      if not Free(me) then Inside() elseif not short then look.Run() end
      Room()
      local yaw, side = cam and still and mine.n > 3 and (mine.yaw or api.LocalPC():GetControlRotation().Yaw) or nil, Side(me, drives)
      if yaw ~= mine.yaw or side ~= mine.side then mine.yaw, mine.side = yaw, side; Tell() end
    end
  end
  if me then Figure(me) end
  Smokers()
  tie.Run()
  dim.Run()
  Cigarette(true, mine, me)
  Cigarette(false, his, api.OtherHero())
end
local function OnGesture(rest)
  local n, side, yaw = rest:match("^([1-7])|([lr])|(%-?%d*)$")
  if not n and rest ~= "0" then return end
  his = n and { n = tonumber(n), side = side, yaw = tonumber(yaw), since = his and his.n == tonumber(n) and his.since or os.clock() } or nil
  require("players").Act(false, his)
end

function M.Forget() mine, his, arm, cam, shown, rode, lit, Props = nil, nil, nil, nil, nil, nil, nil, {} end
function M.Init(a)
  api = a
  local function Now(n) -- by a key
    Start(n)
    local me = api.LocalHero()
    if me then Figure(me) end -- at once: no picture with his head before his eyes
  end
  part = parts.New("gestures", Work, function()
    Stop()
    local me = api.LocalHero()
    if me then Figure(me); Cigarette(true, nil, me) end
  end)
  api.On("GEST", OnGesture)
  local keys = require("keys")
  local picks = {}
  for n = 1, 6 do picks[n] = function() part.Run(function() Now(n) end) end end
  if api.cfg.Gestures ~= false then
    keys.On(api.cfg.Gestures or "B", function() keys.Choose(api.L("Жесты: 1 помахать, 2 подозвать, 3 палец вверх, 4 диско, 5 твист, 6 вприсядку"), picks) end)
  end
  if api.cfg.Smoke ~= false then keys.On(api.cfg.Smoke or "K", function() part.Run(function() Now(CIGARETTE) end) end) end
  api.GameLoop(33, function() part.Run() end)
end
return M
