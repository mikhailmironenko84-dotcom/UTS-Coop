-- gestures.lua: v0.19.0. Waving, calling over, thumb up, three dances, a cigarette. The game has no such animations: pose.lua turns the bones of the
-- figure, on both PCs by itself. The line only carries "he began" and "he stopped". While he dances or smokes on the spot he sees himself from outside.
local parts = require("parts")
local Pos = require("pose")
local M = {}
local api, part
local mine, his = nil, nil -- { n, since, side, yaw }: which one, since when, with which hand; yaw: where the body goes on looking while he sees himself from outside and his mouse turns only the camera
local arm, cam = nil, nil
local Props = {} -- true: the own cigarette, false: the one of the other player
local CIGARETTE = 7
local HERE = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = 0 }, Scale3D = { X = 1, Y = 1, Z = 1 } }

local function New(actor, class) return parts.Need(actor:AddComponentByClass(StaticFindObject("/Script/Engine." .. class), false, HERE, false), class) end
local function Full(me) local i = me.ItemsInHand[me.ItemInHandIndex + 1]; return i and i:IsValid() or false end
local function Drives(me) return me.ImInCar and me.ImInCar:IsValid() or false end
local function Still(me)
  local v = me:GetVelocity()
  return v.X ^ 2 + v.Y ^ 2 + v.Z ^ 2 < 400 and not me.ImSitting and not me:GetAttachParentActor():IsValid() and not require("players").Asleep()
end
local function Outside(me)
  local pc = api.LocalPC()
  arm, cam = New(me, "SpringArmComponent"), New(me, "CameraComponent")
  arm.TargetArmLength, arm.bUsePawnControlRotation = 260, true
  arm:K2_SetRelativeLocation({ X = 0, Y = 0, Z = 35 }, false, {}, true)
  cam:K2_AttachToComponent(arm, FName("SpringEndpoint"), 2, 2, 2, false)
  cam:SetFieldOfView(90)
  me.FollowCamera:SetActive(false, false); cam:SetActive(true, false) -- the engine looks through the one that is on
  require("players").Own(true)
  pc.MyHUD:SetVisibleCrosshair(false)
  me:SetVisibilityCurrentItemInHand(true) -- true hides it
end
local function Inside() -- through his own eyes again
  if not (mine and mine.yaw) then return end
  local me, pc = api.LocalHero(), api.LocalPC()
  mine.yaw = nil
  if not (me and pc) then return end
  for _, c in ipairs({ cam or false, arm or false }) do if c and c:IsValid() then c:K2_DestroyComponent(me) end end
  arm, cam = nil, nil
  me.FollowCamera:SetActive(true, false)
  require("players").Own(nil)
  pc.MyHUD:SetVisibleCrosshair(true)
  me:SetVisibilityCurrentItemInHand(false)
end
local function Tell()
  require("players").Act(true, mine)
  api.Send(mine and string.format("GEST|%d|%s|%s", mine.n, mine.side, mine.yaw and math.floor(mine.yaw) or "") or "GEST|0")
end
local function Stop() if mine then Inside(); mine = nil; Tell() end end
local function Start(n)
  local me = api.LocalHero()
  if not me or api.NetRole() == "client" and not api.Placed() then return end
  if mine and mine.n == n then return Stop() end -- the same once more: enough
  if Drives(me) then api.Show(api.L("За рулём руки заняты."), 4); return end
  local still = Still(me)
  if n > 3 and n < CIGARETTE and not still then api.Show(api.L("Танцевать можно только стоя на месте."), 4); return end
  local yaw, full = mine and mine.yaw or api.LocalPC():GetControlRotation().Yaw, Full(me)
  Stop()
  mine = { n = n, since = os.clock(), side = full and "l" or "r", full = full }
  if n > 3 and still then mine.yaw = yaw; Outside(me) end
  Tell()
end

-- ---------- the cigarette ----------
local function Smoke(body, bone, at, turn, size)
  local effect = StaticFindObject("/VehicleSystemPlugin/VehicleAssets/Particles/Skid/P_WheelSkidAndSmoke.P_WheelSkidAndSmoke") -- the smoke of a tire, very small
  if not effect:IsValid() then return nil end
  return StaticFindObject("/Script/Engine.Default__GameplayStatics"):SpawnEmitterAttached(effect, body, FName(bone), { X = at[1], Y = at[2], Z = at[3] },
    turn, { X = size, Y = size, Z = size }, 0, true, 0, true)
end
local function Out(smoke) if smoke and smoke:IsValid() then smoke:Deactivate() end end -- what is in the air fades, then the game takes it away
local function Cigarette(who, act, hero)
  local p = Props[who]
  local body = act and act.n == CIGARETTE and hero and require("players").Body(hero) or nil
  if p and not (body and p.id == body:GetFullName() .. act.side) then
    Out(p.thin); Out(p.breath)
    if p.stick:IsValid() then p.stick:K2_DestroyComponent(p.stick) end
    Props[who], p = nil, nil
  end
  if not body then return end
  local bone, k = "hand_" .. act.side, act.side == "l" and 1 or -1
  if not p then
    p = { id = body:GetFullName() .. act.side, stick = New(hero.refHeroChar, "StaticMeshComponent") }
    Props[who] = p
    p.stick:SetCollisionEnabled(0)
    p.stick:SetStaticMesh(parts.Need(StaticFindObject("/Engine/BasicShapes/Cylinder.Cylinder"), "Cylinder"))
    p.stick:K2_AttachToComponent(body, FName(bone), 2, 2, 2, false)
    p.stick:K2_SetRelativeLocationAndRotation({ X = 13 * k, Y = -1.2 * k, Z = 0 }, { Pitch = 0, Yaw = 0, Roll = 90 }, false, {}, true)
    p.stick:SetRelativeScale3D({ X = 0.009, Y = 0.009, Z = 0.085 })
    p.thin = Smoke(body, bone, { 13 * k, -5.5 * k, 0 }, Pos.UP, 0.02)
    if p.thin then p.thin:SetAbsolute(false, true, false) end -- up, however he holds it
  end
  local t, s = (os.clock() - act.since) % Pos.SMOKE.round, Pos.SMOKE
  local breath = t > s.out and t < s.done
  if breath and not p.breath then p.breath = Smoke(body, "head", Pos.MOUTH_AT, Pos.BREATH, 0.06) or false
  elseif not breath and p.breath ~= nil then Out(p.breath); p.breath = nil end
end

local function Work()
  if api.NetRole() == "standalone" then return end
  local me = api.LocalHero()
  if mine and me then
    local still = Still(me)
    if api.LocalPC().PlayerState.StatHealth <= 0 or Drives(me) or Full(me) ~= mine.full
      or Pos.LAST[mine.n] and os.clock() - mine.since > Pos.LAST[mine.n] or mine.n < CIGARETTE and mine.n > 3 and not still then Stop()
    elseif mine.yaw and not still then Inside(); Tell() end -- he goes on smoking on the way
  end
  Cigarette(true, mine, me)
  Cigarette(false, his, api.OtherHero())
end
local function OnGesture(rest)
  local n, side, yaw = rest:match("^([1-7])|([lr])|(%-?%d*)$")
  if not n and rest ~= "0" then return end
  his = n and { n = tonumber(n), side = side, yaw = tonumber(yaw), since = his and his.n == tonumber(n) and his.since or os.clock() } or nil
  require("players").Act(false, his)
end

function M.Forget() mine, his, arm, cam, Props = nil, nil, nil, nil, {} end
function M.Init(a)
  api = a
  part = parts.New("gestures", Work, function() Stop() end)
  api.On("GEST", OnGesture)
  local keys = require("keys")
  local picks = {}
  for n = 1, 6 do picks[n] = function() part.Run(function() Start(n) end) end end
  if api.cfg.Gestures ~= false then
    keys.On(api.cfg.Gestures or "B", function() keys.Choose(api.L("Жесты: 1 помахать, 2 подозвать, 3 палец вверх, 4 диско, 5 твист, 6 вприсядку"), picks) end)
  end
  if api.cfg.Smoke ~= false then keys.On(api.cfg.Smoke or "K", function() part.Run(function() Start(CIGARETTE) end) end) end
  api.GameLoop(33, function() part.Run() end)
end
return M
