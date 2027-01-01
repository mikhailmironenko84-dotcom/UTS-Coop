-- UTSCoop seats (v0.5.4, experimental): car sync through the vehicle plugin's own netcode,
-- friend can drive (car ownership handed to the friend), passenger seat on G, one driver at a time.
local M = {}
local P, Safe, Send, NetRole, LocalPC, RemotePCs, LocalHero, FriendHero, Placed, cfg, FixTrailers, HookOnce
local Show, L, Showing, All -- v0.12.1
local parts = require("parts")
local After -- v0.9.3: never ExecuteWithDelay, it runs beside the game thread and breaks the Lua state

local Driving = {}      -- carClass -> "host" | "friend"
local myCar = nil       -- the car this player drives now
local swapping = false  -- moving from the driver's seat to the passenger's one
local Seated = nil      -- local passenger state { car = carActor }
local SeatedRemote = {} -- server: friend passenger { hero, car }
local Near = {}         -- v0.20.0: car key -> { car, taken, door }, where he stands and has read of the second seat; taken: when the other one was at the wheel; door: the key that he has read of while he looked at the car

local function GameLoop(ms, f) -- v0.5.1: runs on the game thread
  if LoopInGameThreadWithDelay then LoopInGameThreadWithDelay(ms, f); return end
  LoopAsync(ms, function() ExecuteInGameThread(f); return false end)
end

-- ---------- vector helpers ----------
local function V(x, y, z) return { X = x, Y = y, Z = z } end
local function dot(a, b) return a.X * b.X + a.Y * b.Y + a.Z * b.Z end
local function sub(a, b) return V(a.X - b.X, a.Y - b.Y, a.Z - b.Z) end
local function fmt(v) return string.format("%.1f,%.1f,%.1f", v.X, v.Y, v.Z) end
local function parse(s) local x, y, z = s:match("^([^,]+),([^,]+),([^,]+)$"); return V(tonumber(x), tonumber(y), tonumber(z)) end

local function ToLocal(car, world)
  local d = sub(world, car:K2_GetActorLocation())
  return V(dot(d, car:GetActorForwardVector()), dot(d, car:GetActorRightVector()), dot(d, car:GetActorUpVector()))
end
local function ToWorld(car, l)
  local o, f, r, u = car:K2_GetActorLocation(), car:GetActorForwardVector(), car:GetActorRightVector(), car:GetActorUpVector()
  return V(o.X + f.X * l.X + r.X * l.Y + u.X * l.Z, o.Y + f.Y * l.X + r.Y * l.Y + u.Y * l.Z, o.Z + f.Z * l.X + r.Z * l.Y + u.Z * l.Z)
end

-- v0.12.0 (r3): a second car of the same model. The host numbers them, "CAR_Pickup_C" and "CAR_Pickup_C#2", and hands the friend the car itself together with its number
local Keys, Holder, Many = {}, {}, {} -- car -> its key; host: key -> the car that has it; friend: class -> there are several, one without a number is nobody yet
local function CarKey(car)
  local class = car:GetClass():GetFName():ToString()
  if not cfg or cfg.TwoCars == false then return class end
  local id = car:GetFullName()
  if not Keys[id] and NetRole() == "server" then
    local key, n = class, 1
    while Holder[key] and Holder[key]:IsValid() and not Holder[key].bActorIsBeingDestroyed do n = n + 1; key = class .. "#" .. n end
    Keys[id], Holder[key] = key, car
    if n > 1 then P("seats: a second car of this model: " .. key); Send("MANY|" .. class) end
  end
  return Keys[id] or Many[class] and class .. "?" or class
end
-- on the friend's PC only the host's cars count, his local copies are removed after joining
local function Alive(car) return car:IsValid() and not car.bActorIsBeingDestroyed and (NetRole() == "server" or not car:HasAuthority() and CarKey(car):sub(-1) ~= "?") end
local function CarByKey(k) for _, c in ipairs(FindAllOf(k:match("^[^#]+")) or {}) do if Alive(c) and CarKey(c) == k then return c end end; return nil end

local function NearestCar(hero, maxDist)
  local best, bestD = nil, maxDist * maxDist
  local hl = hero:K2_GetActorLocation()
  for _, car in ipairs(FindAllOf("Vehicle_DemoBase_C") or {}) do
    if Alive(car) then
      local d = sub(car:K2_GetActorLocation(), hl)
      local dd = dot(d, d)
      if dd < bestD then best, bestD = car, dd end
    end
  end
  return best
end

-- ---------- seat geometry ----------
-- passenger point = driver camera mirrored across the car's centre line, minus eye height
-- v0.12.0 (r1): he looks through the camera of his hero, and that is 12 cm above the eye height the engine gives
local function PassengerLocal(car, hero)
  local cam = car.camInside
  local l = ToLocal(car, cam:K2_GetComponentLocation())
  local eye = 64.0
  pcall(function() eye = hero.BaseEyeHeight end)
  if cfg.PassengerView ~= false then pcall(function()
    local sunk = 88 - hero.CapsuleComponent:GetUnscaledCapsuleHalfHeight() -- standing 88, crouching 45: the camera is 40 cm lower then and would come up through the roof
    if hero.FollowCamera:IsValid() then eye = hero.FollowCamera.RelativeLocation.Z + sunk * 40 / 43 end
  end) end
  return V(l.X, -l.Y, l.Z - eye)
end

-- v0.12.0 (r1): a hero looks in directions of the world, so the cab turned away under the eyes of the passenger. He sits down
-- looking out of the windscreen, then only the turn of the car is added to where he looks.
local function InSeat() -- his controller and his hero, while he really sits there
  local s, pc, hero = Seated, LocalPC(), LocalHero()
  if not (s and pc and hero and s.car:IsValid() and pc.Pawn:IsValid() and pc.Pawn:GetAddress() == hero:GetAddress()) then return end
  local at = hero:GetAttachParentActor()
  if at:IsValid() and at:GetAddress() == s.car:GetAddress() then return pc, hero end
end
local function PassengerView()
  local s, pc = Seated, InSeat()
  if not pc then return end
  local cab = s.car:K2_GetActorRotation()
  local turn = s.yaw and cab.Yaw - s.yaw -- a full turn more or less looks the same way
  if turn and math.abs(turn) < 0.01 then return end
  local look = turn and pc:GetControlRotation() or { Yaw = cab.Yaw, Pitch = cab.Pitch - 10 }
  pc:SetControlRotation({ Pitch = look.Pitch, Yaw = look.Yaw + (turn or 0), Roll = 0 })
  s.yaw = cab.Yaw
end

-- v0.18.0: the passenger looks at the car from outside, with the key with which its driver does. On his PC the car has the same camera
-- behind it and turns it by itself as soon as it is on; the driver notices nothing.
local VIEW_KEY = "keyCarChangeCanera" -- spelled so in the game
local outside, tilt = nil, nil -- the car that he looks at from outside; how far up he looked last
local viewKeys, pressed = nil, false
local function Around(degrees) return (degrees + 180) % 360 - 180 end
local function Eyes(car, out)
  local all = {}
  for _, name in ipairs({ "armOutside", "camOutside", "armInside", "camInside" }) do all[#all + 1] = parts.Object(car, name) end -- all are there, or nothing is changed
  for i, it in ipairs(all) do it:SetActive((i <= 2) == out, false) end
end
local function ViewBack() -- through his own eyes again, wherever he is now
  local car, pc, hero = outside, LocalPC(), LocalHero()
  if not car then return end
  outside = nil
  if car:IsValid() then
    car.CameraRot = { Pitch = -10, Yaw = 0, Roll = 0 } -- as the game leaves it when a driver gets out
    pcall(Eyes, car, false)
  end
  if not (pc and hero) then return end
  require("players").Own(nil)
  if not (hero.ImInCar and hero.ImInCar:IsValid()) then pc:SetViewTargetWithBlend(hero, 0, 0, 0, false) end -- at the wheel the game has set it
  pc.MyHUD:SetVisibleCrosshair(true)
  hero:SetVisibilityCurrentItemInHand(false) -- true hides it
end
local function ViewOut(pc, hero, car)
  outside, tilt = car, nil
  Eyes(car, true)
  require("players").Own(car)
  pc:SetViewTargetWithBlend(car, 0, 0, 0, false)
  pc.MyHUD:SetVisibleCrosshair(false)
  hero:SetVisibilityCurrentItemInHand(true)
end
local function ViewTurn(pc, hero, car) -- his mouse turns his look as on foot, the arm goes after it
  local look = pc:GetControlRotation()
  local now = Around(look.Pitch)
  local up = now
  if tilt and (pc.InputPitchScale > 0) ~= car.ThirdPersonMouseInvert then up = 2 * tilt - now end -- the menu can turn up and down round for this view alone
  up = math.max(-85, math.min(50, up)) -- as at the driver
  if math.abs(up - now) > 0.01 then pc:SetControlRotation({ Pitch = up, Yaw = look.Yaw, Roll = 0 }) end
  tilt = up
  car.CameraRot = { Pitch = up, Yaw = look.Yaw - car:K2_GetActorRotation().Yaw, Roll = 0 }
  local wheel = pc:GetInputAxisValue(FName("MouseWheelScroll"))
  if wheel == 0 then return end
  car.DemoCamArmLength = math.max(car.CameraZoomMin, math.min(1500, car.DemoCamArmLength - 20 * wheel)) -- the numbers of the driver
  hero:SetVisibilityCurrentItemInHand(true) -- the wheel has also given him the next thing into his hand
end
local function KeysOf(action) -- the names of the keys that the game has for it
  local all, keys = StaticFindObject("/Script/Engine.Default__InputSettings").ActionMappings, {}
  for i = 1, #all do if all[i].ActionName:ToString() == action then keys[#keys + 1] = all[i].Key.KeyName:ToString() end end
  parts.Need(#keys > 0, action)
  return keys
end
function M.ViewKey(pc) -- is it down
  if not viewKeys then
    local keys = KeysOf(VIEW_KEY)
    for i, name in ipairs(keys) do keys[i] = { KeyName = FName(name) } end
    viewKeys = keys
  end
  local now = false
  for _, key in ipairs(viewKeys) do now = now or pc:IsInputKeyDown(key) end
  return now
end
local viewOutside = parts.New("passenger from outside", function()
  local pc, hero = InSeat()
  if outside and not (pc and outside:IsValid() and outside:GetAddress() == Seated.car:GetAddress()) then ViewBack() end
  if not pc then return end
  local now = M.ViewKey(pc)
  if now and not pressed then if outside then ViewBack() else ViewOut(pc, hero, Seated.car) end end
  pressed = now
  if outside then ViewTurn(pc, hero, outside) end
end, ViewBack)
function M.Outside() return outside ~= nil end
local before = nil -- where he looked, against the car
function M.Look(out) -- v0.19.1: a gesture beside the driver shows him from outside while it lasts, from the side of his window. true: it was this that changed the view
  local pc, hero = InSeat()
  if out and (outside or not pc) then return false end
  viewOutside.Run(function()
    local cab, look = pc and Seated.car:K2_GetActorRotation().Yaw, pc and pc:GetControlRotation()
    if out then
      ViewOut(pc, hero, Seated.car)
      before = { look.Pitch, look.Yaw - cab }
      pc:SetControlRotation({ Pitch = -5, Yaw = cab - 110, Roll = 0 })
    else
      ViewBack()
      if pc then pc:SetControlRotation({ Pitch = before[1], Yaw = cab + before[2], Roll = 0 }) end
    end
  end)
  return outside ~= nil
end

-- v0.9.3: the host would compare the place of the friend in the seat with his own copy of the car, which is always a bit ahead, and move him there for a frame
local function Corrected(hero, on) hero.CharacterMovement.bIgnoreClientMovementErrorChecksAndCorrection = not on end
local function AttachHero(hero, car, localPos)
  hero:SetActorEnableCollision(false)
  Corrected(hero, false)
  pcall(function() hero.CharacterMovement:DisableMovement() end)
  hero:K2_SetActorLocation(ToWorld(car, localPos), false, {}, true)
  hero:K2_AttachToActor(car, FName("None"), 1, 1, 1, false) -- keep world
end

-- v0.12.1: he leans with the car, and on foot the engine turns only the direction in which he looks. A lean that he brought out of the car stayed for
-- ever: he lay on his side, his capsule found no ground and he went on falling (first real game, 26.12.2026)
local function Leans(hero) local r = hero:K2_GetActorRotation(); return math.abs(r.Pitch) > 1 or math.abs(r.Roll) > 1 end
local function Upright(hero) if Leans(hero) then hero:K2_SetActorRotation({ Pitch = 0, Yaw = hero:K2_GetActorRotation().Yaw, Roll = 0 }, true) end end
local function Stands(hero) return not hero:GetAttachParentActor():IsValid() and not hero.CapsuleComponent:IsSimulatingPhysics(FName("None")) end -- while he dies the game itself lets him fall over
local function LeanTick() -- whoever leans without a car, for whatever reason
  if NetRole() == "standalone" then return end
  for _, hero in pairs({ LocalHero(), FriendHero() }) do
    if Leans(hero) and Stands(hero) then
      Upright(hero)
      if hero.CharacterMovement.MovementMode == 3 then hero.CharacterMovement:SetMovementMode(1, 0) end
      P("seats: somebody leaned without a car, straightened up")
    end
  end
end

local function DetachHero(hero, worldPos)
  hero:K2_DetachFromActor(1, 1, 1)
  Upright(hero)
  if worldPos then hero:K2_SetActorLocation(worldPos, false, {}, true) end
  hero:SetActorEnableCollision(true)
  Corrected(hero, true)
  pcall(function() hero.CharacterMovement:SetMovementMode(1, 0) end) -- walking
end

local function ExitPoint(car)
  -- right side of the car, 2.2 m from the centre, at car height + 1 m
  local r, o = car:GetActorRightVector(), car:K2_GetActorLocation()
  if r.X ^ 2 + r.Y ^ 2 < 0.5 then local u = car:GetActorUpVector(); r = V(-u.X, -u.Y, 0) end -- v0.12.1: it lies on its side, the right side is above or below: out at its belly
  local flat = 220 / math.sqrt(r.X ^ 2 + r.Y ^ 2)
  return V(o.X + r.X * flat, o.Y + r.Y * flat, o.Z + 100 + math.max(0, r.Z) * flat) -- the ground on that side may be higher
end

-- ---------- car netcode (vehicle plugin) ----------
-- v0.9.3: the game lets nobody out of a car while a person stands at its door, and says nothing. At the busy wheel the friend stands there himself: the host puts him back to where he got in.
local DOOR, PAWN = "/Game/VehicleSystem/DemoAssets/Blueprints/Vehicle/DummyActor.DummyActor_C:Capsule_GEN_VARIABLE", 2 -- what the game tries the place with
local function PeopleAtTheDoor()
  local place = StaticFindObject(DOOR)
  if place:IsValid() and place:GetCollisionResponseToChannel(PAWN) ~= 0 then place:SetCollisionResponseToChannel(PAWN, 0) end
end

function M.ConfigureCars()
  PeopleAtTheDoor()
  if NetRole() == "client" then for _, trailer in ipairs(FindAllOf("Vehicle_Demo_TrailerBase_C") or {}) do if trailer:IsValid() and not trailer:HasAuthority() then M.TrailerNet(trailer) end end end -- the host: FixTrailers
  for _, car in ipairs(FindAllOf("Vehicle_DemoBase_C") or {}) do
    if car:IsValid() then
      if cfg.CarSync == "plugin" then
        if not car.ReplicateMovement then
          car.ReplicateMovement = true
          if cfg.TwoCars ~= false and car.NetSendRate == 0 then -- v0.12.0: CAR_Bear comes without net settings: the other PC never saw it move. Those of the other seven models
            car.SyncLocation, car.SyncRotation = true, true
            car.NetSendRate, car.NetTimeBehind, car.NetLerpStart, car.NetPositionTolerance, car.NetSmoothing = 0.05, 0.15, 0.35, 0.1, 10.0
          end
          pcall(function() car:SetShouldSyncWithServer(true) end)
          if NetRole() == "server" and car.bReplicateMovement then car:SetReplicateMovement(false) end
          P("seats: plugin car sync on " .. car:GetFName():ToString())
        end
      elseif NetRole() == "server" and not car.bReplicateMovement then
        car:SetReplicateMovement(true)
        P("seats: engine car sync on " .. car:GetFName():ToString())
      end
    end
  end
end

-- v0.10.0: the driver's PC repeats "the car stands" 20 times a second until the host confirms it, each time as a reliable message.
-- When the confirmations do not arrive, 256 of them are there after 13 s and the engine closes the connection.
-- Only the car that the friend drives: a parked one that is switched off and on forgets where it stands at the host.
local Silent = {} -- friend: cars that say nothing now
local muted, askedAt = false, 0 -- friend: no answer can come now; when he asked for the numbers of the cars last
function M.CarsTalk(on)
  muted = not on
  if cfg.CarSync ~= "plugin" then return end
  local me = LocalHero()
  local inside = me and me.ImInCar and me.ImInCar:IsValid() and me.ImInCar:GetAddress()
  local function Talk(car, mine)
    local key = car:GetAddress()
    if not on and mine and not Silent[key] then Silent[key] = true; car:SetShouldSyncWithServer(false)
    elseif on and Silent[key] then
      Silent[key] = nil; car:SetShouldSyncWithServer(true)
      if not mine then car:OnRep_RestState() end -- he has got out meanwhile: back to where it stands at the host
    end
  end
  for _, car in ipairs(FindAllOf("Vehicle_DemoBase_C") or {}) do
    if car:IsValid() then Talk(car, Driving[CarKey(car)] == "friend" or car:GetAddress() == inside) end -- v0.12.0: or his car has no number for a moment
  end
  for _, trailer in ipairs(FindAllOf("Vehicle_Demo_TrailerBase_C") or {}) do -- v0.17.0
    if trailer:IsValid() then Talk(trailer, M.FriendTows(trailer) and M.TrailerNet(trailer)) end
  end
end

-- ---------- passenger (G) ----------
-- For a moment the host still sees the friend in the seat and puts him back there. Solid, he would push his copy of the car from inside.
local VEHICLE = 6 -- collision channel
local solid, passNo = nil, 0
local function PassThroughCars(hero)
  solid = solid or hero.CapsuleComponent:GetCollisionResponseToChannel(VEHICLE)
  hero.CapsuleComponent:SetCollisionResponseToChannel(VEHICLE, 0)
  passNo = passNo + 1
  local no = passNo
  After(3000, function() Safe("seats.solid", function()
    if no ~= passNo then return end
    if hero:IsValid() then hero.CapsuleComponent:SetCollisionResponseToChannel(VEHICLE, solid) end
    solid = nil
  end) end)
end
-- v0.13.0: a friend who gets out is free on his PC at once, the host hears of it later (0.3 to 1 s over a bad line). A word about the seat that the
-- host has sent before that hung him on the car again, which had rolled on, and let him go there: 5 m away for half a second (live: run207, run211)
local out = nil    -- client: { car } from which he got out, until the host knows it, 2 s at most
local free = nil   -- where he stood right before the engine reads the word of the host
local function GotOut(car)
  if NetRole() ~= "client" or not (car and car:IsValid()) then return end
  local now = { car = car:GetAddress() }
  out = now
  After(2000, function() if out == now then out = nil end end)
end
local function BeforeHang(self)
  free = nil
  if not (myCar or out) or Seated then return end -- nearly always
  local from = myCar and myCar:IsValid() and myCar:GetAddress() or out and out.car
  if not from or NetRole() ~= "client" then return end
  local me = LocalHero()
  if not me or self:get():GetAddress() ~= me:GetAddress() or me.ImInCar and me.ImInCar:IsValid() or not Stands(me) then return end
  free = { me = me, from = from, place = me:K2_GetActorLocation(), turn = me:K2_GetActorRotation() }
end
local function AfterHang()
  local was = free
  free = nil
  if not was then return end
  local on = was.me:GetAttachParentActor()
  if not on:IsValid() then out = nil; return end -- the host knows it now
  if on:GetAddress() ~= was.from then return end
  was.me:SetActorEnableCollision(false) -- v0.20.0: hung while solid, his body went back into the seat a moment after this and threw the car as soon as he was solid for cars again (run311)
  was.me:K2_DetachFromActor(1, 1, 1)
  was.me:K2_SetActorRotation(was.turn, true)
  was.me:K2_SetActorLocation(was.place, false, {}, true)
  was.me:SetActorEnableCollision(true)
  P("seats: out already, the host did not know it yet")
end
local function HookHang()
  HookOnce("/Script/Engine.Actor:OnRep_AttachmentReplication", function(self) Safe("seats.out", BeforeHang, self) end, function() Safe("seats.out", AfterHang) end)
end

local sat = false -- has read how to get out, once in this run of the game
local function SitPassenger(car) -- car: this very one, however fast it drives; without it the nearest one
  local hero = LocalHero(); if not hero then return end
  if Seated then -- stand up
    local car = Seated.car
    if NetRole() == "client" then PassThroughCars(hero) end
    DetachHero(hero, (car and car:IsValid()) and ExitPoint(car) or nil)
    Send("PAX_OFF|" .. ((car and car:IsValid()) and fmt(ExitPoint(car)) or ""))
    Seated = nil
    GotOut(car)
    P("seats: left passenger seat")
    return
  end
  local okIn, inCar = pcall(function() return hero.ImInCar end)
  if okIn and inCar and inCar:IsValid() then P("seats: already driving"); Show(L("Вы за рулём. Сначала выйдите из машины, потом нажмите G.")); return end
  local pawn = LocalPC().Pawn -- just out of the driver's seat: the game gives him his hero back a moment later and would let him fall out of this one
  if pawn and pawn:IsValid() and pawn:GetAddress() ~= hero:GetAddress() then return end
  car = car or NearestCar(hero, 450)
  if not car then
    P("seats: no car within 4.5 m")
    if cfg.Hints ~= false then Show(L("Подойдите к машине ближе."), 5) end
    return
  end
  local lp = PassengerLocal(car, hero)
  AttachHero(hero, car, lp)
  Seated = { car = car }
  Send("PAX_ON|" .. CarKey(car) .. "|" .. fmt(lp))
  P("seats: passenger in " .. CarKey(car))
  if sat or cfg.Hints == false then return end
  sat = true
  Show(cfg.PassengerView ~= false and L("G: выйти, C: вид снаружи") or L("G: выйти"))
end

-- v0.12.0 (r2): the friend's PC moves the trailer on the car that he drives. The place of the host's copy, sent to him, would hold him back like a brake.
local function Towed(car) -- not MyTrailer, that may still name one taken off
  local hook = cfg.FriendTrailer ~= false and cfg.CarSync == "plugin" and car.Vehicle_Hitch
  local on = hook and hook:IsValid() and hook.TrailerHitch
  return on and on:IsValid() and on:GetOwner() or nil
end
M.Towed = Towed
local function Tows(by, trailer)
  for key, who in pairs(Driving) do
    local car = who == by and CarByKey(key)
    local towed = car and Towed(car)
    if towed and towed:GetAddress() == trailer:GetAddress() then return true end
  end
  return false
end
function M.FriendTows(trailer) return Tows("friend", trailer) end
-- v0.17.0: the plugin put only the copy of the car where it belongs, the trailer hung on the hook with a place of its own from the engine. The faster, the further apart:
-- at 70 km/h it lay on its side, then the hook threw both into the air (run265). The trailer is a vehicle of the plugin like the car, so now it is told in the same way and just as late.
local pulled = nil -- friend: the trailer on the car in which he sits at the wheel
local Hauler = {} -- host: this very trailer -> true while the friend's PC moves it
local function Give(vehicle, pc) -- server: whose PC moves it
  vehicle.PlayerState = pc and pc.PlayerState or nil
  vehicle:SetOwner(pc or LocalPC())
  pcall(function() vehicle:Multicast_ChangedOwner() end)
end
local function Roll(trailer) -- the engine makes only the body of the friend's copy fall, the wheels stood still and dragged along the ground
  if #trailer.Wheels > 0 and not trailer.Wheels[1].WheelMesh:IsSimulatingPhysics(FName("None")) then trailer:SetPhysics(true) end
end
local function OnBody(trailer) -- it hangs on a car that is a body by now. While the world loads the friend's copy of the car is not: the trailer alone crept half a metre into it, and when he sat down both were thrown about for 8 s (run274c)
  for _, car in pairs(M.CarsByKey()) do
    local towed = Towed(car)
    if towed and towed:GetAddress() == trailer:GetAddress() then return car.VehicleMesh:IsSimulatingPhysics(FName("None")) end
  end
  return false
end
function M.TrailerNet(trailer) -- true: the plugin tells where it is, not the engine
  if cfg.TrailerSync == false or cfg.FriendTrailer == false or cfg.CarSync ~= "plugin" then return false end
  local his = M.FriendTows(trailer)
  if not trailer.ReplicateMovement then
    trailer.ReplicateMovement, trailer.SyncLocation, trailer.SyncRotation = true, true, true
    pcall(function() trailer:SetShouldSyncWithServer(true) end)
    P("seats: plugin sync on " .. trailer:GetFName():ToString())
  end
  if NetRole() == "server" then
    local id = trailer:GetFullName()
    if (Hauler[id] or false) ~= his then Hauler[id] = his; Give(trailer, his and RemotePCs()[1] or nil) end
  else
    if OnBody(trailer) then Roll(trailer) end
    local has = trailer.Controller -- the plugin sends from the PC that controls it
    if (has and has:IsValid() or false) ~= his then trailer.Controller = his and LocalPC() or nil end
  end
  return true
end
-- The game notes the trailer in the car only on the PC that hitched it, and with it fastens the cargo. At the friend the cargo stood in the air and stopped the trailer.
function M.NewTrailer(car) -- client: true when he did not know this one
  if NetRole() ~= "client" or cfg.FriendTrailer == false then return false end
  local towed, known = Towed(car), car.MyTrailer
  if (towed and towed:GetAddress()) == (known and known:IsValid() and known:GetAddress() or nil) then return false end
  car.MyTrailer = towed
  return towed ~= nil
end
-- After a silence the friend's car stands somewhere else at the host. The plugin drags the host's copy there by force, and with a trailer on the hook
-- the two threw each other about for half a minute. So both are put there at once, again if they do not stay.
-- v0.17.0: the same at the friend, his copy of the trailer is moved by the net as well.
local PLUGIN = "/Script/VehicleSystemPlugin.VehicleSystemBase:"
local STATES = { Server_ReceiveNetState = "server", Server_ReceiveRestState = "server", Client_ReceiveNetState = "client", OnRep_RestState = "client" } -- who hears by it of the other one's car
local statesHooked, putting = false, false
local Said = {} -- car -> where the other one's PC has it: to, turn, v = its speed, rest = it stands, new = said since the last look, far = for how many looks it is not there, wait = not again before
local function Push(body, v) -- v0.17.0: put somewhere on the way they stood still, the net tore them on: that was the next flight
  local none = FName("None")
  body.VehicleMesh:SetPhysicsLinearVelocity(v, false, none)
  for i = 1, #body.Wheels do body.Wheels[i].WheelMesh:SetPhysicsLinearVelocity(v, false, none) end
end
function M.Gap(car) -- from the coupling of its trailer to the hook
  local hook = car.Vehicle_Hitch
  if not hook.TrailerHitch:IsValid() then return V(0, 0, 0) end -- the map is being unloaded, it has come off (run274e)
  return sub(hook:K2_GetComponentLocation(), hook.TrailerHitch:K2_GetComponentLocation())
end
function M.OnHook(car, trailer, turn) -- its coupling, not its middle
  trailer:TeleportVehicle(trailer:K2_GetActorLocation(), turn)
  local gap, at = M.Gap(car), trailer:K2_GetActorLocation()
  trailer:TeleportVehicle(V(at.X + gap.X, at.Y + gap.Y, at.Z + gap.Z), turn)
end
local function PutTogether(car, trailer, said)
  putting = true
  After(100, function() -- TeleportVehicle leaves a car without physics. Ordered first: an error below must not leave it so
    putting = false
    local bodies = { car, trailer }
    Safe("seats.apart", function() for _, body in ipairs(bodies) do if Alive(body) then body:SetPhysics(true) end end end)
    if said.v and cfg.TrailerSync ~= false then Safe("seats.push", function() for _, body in ipairs(bodies) do if Alive(body) then Push(body, said.v) end end end) end
  end)
  car:TeleportVehicle(said.to, said.turn)
  if trailer then M.OnHook(car, trailer, said.turn) end
end
M.Put = PutTogether
local function Late(body, said) -- how far from where the other one's PC has it, and how far is usual
  local d = sub(body:K2_GetActorLocation(), said.to)
  return math.sqrt(dot(d, d)) / 100, 6 + (cfg.TrailerSync ~= false and 0.6 * math.sqrt(dot(said.v, said.v)) / 100 or 0) -- on the way the copy is always behind, 8 to 11 m at 100 km/h: with 6 m for every speed they were put anew four times a second (first real game, 29.12.2026)
end
local function Together(car, who)
  local said = Said[car:GetAddress()]
  local trailer = said and not putting and (who == "friend") == (NetRole() == "server") and Towed(car)
  if trailer and car.SyncLocation ~= false then -- false: it touches the car of this PC, contact.lua gives it back where there is room
    local d, late = Late(car, said)
    said.far = (said.rest and d > 1 or said.new and d > late and os.time() >= said.wait) and said.far + 1 or 0
    said.new = false
    if said.far > 3 or said.far > 0 and d > late then
      P(string.format("seats: %s and its trailer were %.0f m away from where the %s has them", CarKey(car), d, who))
      said.far, said.wait = 0, cfg.TrailerSync ~= false and os.time() + 3 or 0 -- on the way: 2 s at least for the plugin to go on from there
      PutTogether(car, trailer, said)
    end
  end
end
local function TowTick()
  for key, who in pairs(Driving) do
    local car = CarByKey(key)
    if car then Together(car, who) end
  end
end
-- v0.21.0: where the host's car has stopped, the net pulls the friend's copy to the very place, but as long as it is a body it does not get there. It stood up to 17 cm off and rolled there
-- on the spot, 7.5 cm/s for each of them, and threw out 6 of 10 things that he let go of over the bed after a ride (run320). Without a body for a moment it gets there. Also while the host waits at the wheel: his word stays until he drives.
local Rolls = {} -- friend: copy -> where it was at the last look (at), the host's word that it stands (word), how often it was helped since that word (tries), not again before (wait)
local settle = parts.New("copies settle", function()
  local me, seen = LocalHero(), {}
  for _, car in ipairs(me and not Seated and not putting and cfg.CarSync == "plugin" and NetRole() == "client" and FindAllOf("Vehicle_DemoBase_C") or {}) do
    local l = Alive(car) and Driving[CarKey(car)] ~= "friend" and car.SyncLocation ~= false and car:K2_GetActorLocation()
    local far = l and sub(l, me:K2_GetActorLocation())
    if l and dot(far, far) < 1500 ^ 2 then -- farther away idle.lua lets it work less often
      local id = car:GetAddress()
      local now = Rolls[id] or { at = V(0, 0, 0), word = 0, tries = 0, wait = 0 }
      local way, v = sub(l, now.at), car:GetVelocity()
      now.at = V(l.X, l.Y, l.Z)
      if dot(way, way) < 1 and v.X ^ 2 + v.Y ^ 2 > 15 ^ 2 then
        local word = parts.Number(car.RestState, "Timestamp", 0, math.huge)
        if word ~= now.word then now.word, now.tries = word, 0 end
        if word ~= 0 and now.tries < 5 and os.time() >= now.wait and parts.Object(car, "VehicleMesh"):IsSimulatingPhysics(FName("None")) then
          local world = LocalPC():GetFullName()
          now.tries, now.wait = now.tries + 1, os.time() + 3
          car:SetPhysics(false)
          After(300, function() Safe("seats.settle", function() -- whatever has happened meanwhile, but not in another world
            local pc = LocalPC()
            if pc and pc:GetFullName() == world and Alive(car) then car:SetPhysics(true) end
          end) end)
        end
      end
      seen[id] = now
    end
  end
  Rolls = seen
end, function() Rolls = {} end)
local function HookStates()
  if statesHooked or cfg.FriendTrailer == false or not StaticFindObject(PLUGIN .. "Server_ReceiveNetState"):IsValid() then return end
  statesHooked = true
  for name, role in pairs(STATES) do
    Safe("seats.states", RegisterHook, PLUGIN .. name, function(self, state) Safe("seats.state", function()
      if NetRole() ~= role or role == "client" and cfg.TrailerSync == false then return end
      local s = state and state:get() or self:get().RestState
      if s.Timestamp == 0 then return end -- 0: empty, "it stands no more"
      local car = self:get()
      local id, p, r, rest = car:GetAddress(), s.Position, s.Rotation, name:find("RestState") ~= nil
      local v, was = not rest and s.Velocity or V(0, 0, 0), Said[id] or { far = 0, wait = 0 }
      Said[id] = { to = V(p.X, p.Y, p.Z), turn = { Pitch = r.Pitch, Yaw = r.Yaw, Roll = r.Roll }, v = V(v.X, v.Y, v.Z), rest = rest, new = true, far = was.far, wait = was.wait }
      local who = Towed(car) and Driving[CarKey(car)] -- a trailer must not get a number
      if who then Together(car, who) -- before the plugin has it: it drags both there within 0.3 s, and the hook tears
      elseif state and Tows(role == "server" and "friend" or "host", car) then -- the trailer's own word, it may come before the one about its car (run273)
        local d, late = Late(car, Said[id])
        if d > late then s.Timestamp = 0 end -- the plugin leaves it out, the car will bring it along
      end
    end) end)
  end
end
-- friend: asks for the numbers until every copy that he has here has one; a car that was far away comes back as a new copy
local function NameTick()
  if NetRole() ~= "client" or cfg.TwoCars == false then return end
  local seen, ask = {}, {}
  for _, car in ipairs(FindAllOf("Vehicle_DemoBase_C") or {}) do
    if car:IsValid() and not car.bActorIsBeingDestroyed and not car:HasAuthority() then
      local class = car:GetClass():GetFName():ToString()
      Many[class] = Many[class] or seen[class]
      seen[class] = true
      if CarKey(car):sub(-1) == "?" then ask[class] = true end
    end
  end
  if muted or askedAt == os.time() then return end
  for class in pairs(ask) do askedAt = os.time(); Send("WHICH|" .. class) end
end
-- A message of the engine that carries an object: the engine finds his copy of the very same car. Without streaming it does nothing else. ClientReceiveLocalizedMessage closes his game (run173).
local NAMES = "/Script/Engine.PlayerController:ClientPrestreamTextures"
local function OnWhich(class, fromPC)
  if NetRole() ~= "server" or not fromPC then return end
  for _, car in ipairs(FindAllOf(class) or {}) do
    if Alive(car) then fromPC:ClientPrestreamTextures(car, tonumber(CarKey(car):match("#(%d+)$") or 1), false, 0) end
  end
end
local function OnName(_, thing, number)
  local car, n = thing:get(), number:get()
  if NetRole() ~= "client" or not (car and car:IsValid()) or not car:IsA("/Game/VehicleSystem/DemoAssets/Vehicle_DemoBase.Vehicle_DemoBase_C") then return end -- none: he has no copy of this one, it is far away
  local class = car:GetClass():GetFName():ToString()
  Many[class], Keys[car:GetFullName()] = true, n > 1 and string.format("%s#%d", class, n) or class
end
function M.HostDrives() return myCar ~= nil and myCar:IsValid() and Driving[CarKey(myCar)] == "host" end

-- server receives friend passenger requests (host's own attach replicates by itself)
local function OnPaxOn(rest, fromPC)
  if NetRole() ~= "server" or not fromPC then return end
  local key, pos = rest:match("^([^|]+)|(.+)$")
  local car, hero = CarByKey(key), fromPC.Pawn
  if not car or not hero or not hero:IsValid() then return end
  AttachHero(hero, car, parse(pos))
  SeatedRemote[hero:GetAddress()] = { hero = hero, car = car }
  P("seats: friend sits in " .. key)
end
local function OnPaxOff(rest, fromPC)
  if NetRole() ~= "server" or not fromPC then return end
  local hero = fromPC.Pawn; if not hero or not hero:IsValid() then return end
  DetachHero(hero, rest ~= "" and parse(rest) or nil)
  SeatedRemote[hero:GetAddress()] = nil
  P("seats: friend left passenger seat")
end

-- ---------- driving ----------
local function MyRole() return NetRole() == "server" and "host" or "friend" end

-- The friend's controller has no right to possess a pawn, this gives him the car or his hero on his own PC.
local function TakeControl(pawn) if NetRole() == "client" then LocalPC():ClientRestart(pawn) end end
-- While the car has the friend's controller, his copy of it does not follow the host's one.
local function LeaveControl(car)
  if NetRole() ~= "client" then return end
  local hero = LocalHero(); if hero then TakeControl(hero) end
  car.Controller = nil
end

-- Server: whose PC simulates the car (nil = the host's one). The plugin asks for the pawn's PlayerState.
-- Not Possess: UE4 destroys the pawn of a player who disconnects, that would be the host's car.
local function GiveCar(car, pc)
  Give(car, pc)
  if cfg.FriendTrailer ~= false then Safe("seats.trailers", FixTrailers) end
end

local function OnLocalEnter(car)
  if Seated then -- v0.6.2: straight from the passenger seat. Not solid any more, he would fall under the world when he gets out
    Seated = nil
    local hero = LocalHero(); if hero then hero:SetActorEnableCollision(true) end
  end
  local key = CarKey(car)
  local other = (MyRole() == "host") and "friend" or "host"
  if Driving[key] == other then
    -- someone already drives: step out of the driver seat and sit as passenger
    if swapping then return end
    swapping = true
    P("seats: " .. other .. " is driving " .. key .. ", taking passenger seat")
    After(300, function()
      Safe("seats.swap", function()
        if not car:IsValid() then swapping = false; return end -- another world meanwhile
        car:ExitFromCar()
        LeaveControl(car)
        After(300, function()
          swapping = false
          -- the game let the host possess the car and leave it, the friend's right to drive went with that
          if MyRole() == "host" and Driving[key] == "friend" and car:IsValid() then GiveCar(car, RemotePCs()[1]) end
          Safe("seats.pax", function() if car:IsValid() then SitPassenger(car) end end)
        end)
      end)
    end)
    return
  end
  Driving[key] = MyRole()
  Send("DRV_ON|" .. MyRole() .. "|" .. key)
  TakeControl(car)
  P("seats: I drive " .. key)
end

local function OnLocalExit(car)
  local key = CarKey(car)
  if Driving[key] ~= MyRole() then return end
  Driving[key] = nil
  LeaveControl(car)
  GotOut(car)
  local hero = LocalHero()
  Send("DRV_OFF|" .. MyRole() .. "|" .. key .. "|" .. (hero and fmt(hero:K2_GetActorLocation()) or ""))
  P("seats: I stopped driving " .. key)
end

local function OnDrvOn(rest, fromPC)
  local who, key = rest:match("^([^|]+)|([^|]+)$")
  if NetRole() == "server" and Driving[key] == "host" then Send("DRV_ON|host|" .. key); return end -- both sat down at once
  Driving[key] = who
  if who == "host" and myCar and myCar:IsValid() and CarKey(myCar) == key then OnLocalEnter(myCar); return end
  P("seats: " .. who .. " drives " .. key)
  if NetRole() == "server" and who == "friend" and fromPC then
    local car, hero = CarByKey(key), fromPC.Pawn
    if car and hero and hero:IsValid() then
      GiveCar(car, fromPC)                       -- friend's PC simulates and sends the car state
      AttachHero(hero, car, V(0, 0, 0))           -- keep friend's body in the car on the host, where the game puts a driver
    end
  end
end

local function OnDrvOff(rest, fromPC)
  local who, key, pos = rest:match("^([^|]+)|([^|]+)|?(.*)$")
  if Driving[key] == who then Driving[key] = nil end
  P("seats: " .. who .. " stopped driving " .. key)
  if NetRole() == "server" and who == "friend" and fromPC then
    local car, hero = CarByKey(key), fromPC.Pawn
    if car then GiveCar(car, nil) end
    if hero and hero:IsValid() then DetachHero(hero, pos ~= "" and parse(pos) or nil) end
  end
end

-- v0.5.4: the hero's state is read instead of hooks: after ExitFromCar the hook could not see the car any more
local world = nil -- v0.5.5: the own PlayerController is new in every world, the role may stay the same
local Poured = {} -- client: car -> the host's last word about the fuel; more than that in the tank is what the friend has poured in
local Word = {} -- client: part -> the host's last word about its condition
local Agreed = {} -- colour and lights of a car both PCs know; another value means that somebody here has changed it
local AskAgain -- set below, with the parts
function M.Forget() outside, Near = nil, {}; Driving, myCar, Seated, SeatedRemote, swapping, Poured, Word, Agreed, Silent, Said, Keys, Holder, Many, Hauler, pulled = {}, nil, nil, {}, false, {}, {}, {}, {}, {}, {}, {}, {}, {}, nil; AskAgain() end
local function CheckWorld()
  local pc = LocalPC()
  if NetRole() == "standalone" or (pc and pc:GetFullName() ~= world) then
    world = pc and pc:GetFullName()
    M.Forget()
  end
end
local function DriveTick()
  CheckWorld()
  local role = NetRole()
  if role == "standalone" then return end
  if role == "server" and #RemotePCs() == 0 then
    for key, who in pairs(Driving) do
      if who == "friend" then
        Driving[key] = nil
        local car = CarByKey(key)
        if car then
          GiveCar(car, nil)
          if cfg.FriendTrailer ~= false then -- nobody else lifts his foot off the pedal, and a car that only rolls does so for a kilometre
            pcall(function() car:SetThrottleInput(0); car:SetSteeringInput(0); car:SetBrakeInput(1) end)
            After(10000, function() Safe("seats.brake", function() if car:IsValid() and not Driving[key] then car:SetBrakeInput(0) end end) end)
          end
        end
        P("seats: friend is gone, " .. key .. " is free")
      end
    end
  end
  TowTick()
  local hero = LocalHero()
  local car = hero and hero.ImInCar
  if not (car and car:IsValid()) then car = nil end
  local before = myCar
  if car and car ~= myCar and role == "client" then NameTick() end
  if car and role == "client" and CarKey(car):sub(-1) == "?" then car = nil end -- the host could not tell which one is meant, a moment later he can
  myCar = car
  if car and not before then OnLocalEnter(car)
  elseif before and not car and before:IsValid() then OnLocalExit(before)
  elseif car and role == "client" and Driving[CarKey(car)] == "friend" and not (car.Controller and car.Controller:IsValid()) then
    TakeControl(car) -- the host sat down on the driver's seat for a moment, the engine took the car away from the friend
  end
  if role ~= "client" then return end
  local trailer = car and Towed(car) or nil
  if pulled and pulled:IsValid() and not (trailer and trailer:GetAddress() == pulled:GetAddress()) then M.TrailerNet(pulled) end -- off the hook, or he has got out
  pulled = trailer
  if trailer and not M.TrailerNet(trailer) then Roll(trailer) end
end

-- ---------- engine and fuel (v0.5.4) ----------
-- The game burns fuel only on the host's PC and does not tell the friend how much is left or whether the engine runs.
-- The host's car is the real one. The friend reports only what his own key has changed.
local Told = {} -- server: car key -> last state sent
local ticks = 0
local Known = {} -- client: car (this very one, a new world has new ones) -> the host's last word about the engine
local AskedAt = {} -- client: car key -> when the friend's key was reported
local function MyKeyTurned(car, key)
  local run, id = car.EngineRunning, car:GetFullName()
  if Known[id] == nil or run == Known[id] then return false end
  Known[id], AskedAt[key] = run, os.time()
  Send("KEY|" .. key .. "|" .. (run and "1" or "0"))
  return true
end
local function EngineTick()
  local server = NetRole() == "server"
  ticks = ticks + 1
  if not server or #RemotePCs() == 0 or ticks % 5 == 0 then Told = {} end -- now and then everything again, in case it differs
  if NetRole() ~= "client" then Known, AskedAt, Poured = {}, {}, {} end
  if NetRole() == "standalone" or (server and #RemotePCs() == 0) then return end
  for _, car in ipairs(FindAllOf("Vehicle_DemoBase_C") or {}) do
    local tank = Alive(car) and car.refGasTank
    if tank and tank:IsValid() then
      local key = CarKey(car)
      if server then
        local state = (car.EngineRunning and "1|" or "0|") .. math.floor(tank.Fuel)
        if Told[key] ~= state then Told[key] = state; Send("ENG|" .. key .. "|" .. state) end
      else MyKeyTurned(car, key) end
    end
  end
end
local function OnEngine(rest)
  if NetRole() ~= "client" then return end
  local key, on, fuel = rest:match("^([^|]+)|([01])|(%d+)$")
  local car = key and CarByKey(key)
  if not car then return end
  local tank = car.refGasTank
  if tank and tank:IsValid() then
    local id = car:GetFullName()
    if Poured[id] and tank.Fuel > Poured[id] then Send("FILL|" .. key .. "|" .. math.floor(tank.Fuel - Poured[id])) end
    tank.Fuel = tonumber(fuel); Poured[id] = tank.Fuel
  end
  if MyKeyTurned(car, key) or os.time() - (AskedAt[key] or 0) < 2 then return end -- sent before the host knew about the key
  local run = on == "1"
  Known[car:GetFullName()] = run
  if car.EngineRunning ~= run then car:SetLocalEngineRunning(run) end
end
local function OnKey(rest)
  if NetRole() ~= "server" then return end
  local key, on = rest:match("^([^|]+)|([01])$")
  local car = key and CarByKey(key)
  if not car then return end
  if car.EngineRunning ~= (on == "1") then car:SetLocalEngineRunning(on == "1") end
end

local function OnFill(rest)
  if NetRole() ~= "server" then return end
  local key, more = rest:match("^([^|]+)|(%d+)$")
  local car = key and CarByKey(key)
  if car then car.refGasTank:ChangeFuel(tonumber(more)) end
end

-- ---------- condition of the car's parts (v0.6.0) ----------
-- Each PC wears and breaks its own copy of a part. The host's one counts; from the friend comes only what he has
-- repaired or poured in, and that is always more than the host's last word.
local CARE = { "Durability", "Oil", "Water" }
local ITEM = "/Game/_ITEMS/__ITEM_Parent.__ITEM_Parent_C"
local function Parts(car) -- place on the car -> part
  local out, attached = {}, {}
  car:GetAttachedActors(attached, true) -- 13 times faster than looking through all things of the world
  for _, a in ipairs(attached) do
    local item = a:get()
    if item:IsValid() and item:IsA(ITEM) then
      local place = item.NowAttachedToSocket:ToString()
      if place ~= "None" then out[place] = item end
    end
  end
  return out
end
local function Condition(item, what)
  local value, zero, max, missing = {}, {}, {}, {}
  item:GetParameterCurrent(what, value, zero, max, missing)
  return (max.MaxValue or 0) > 0 and value.Value or nil
end
local function PartsTick()
  if NetRole() ~= "client" then Word = {} end
  if NetRole() ~= "server" or #RemotePCs() == 0 then return end
  for _, car in ipairs(FindAllOf("Vehicle_DemoBase_C") or {}) do
    if Alive(car) then
      local out = {}
      for place, item in pairs(Parts(car)) do
        for _, what in ipairs(CARE) do
          local now = Condition(item, what)
          if now then out[#out + 1] = place .. ":" .. what .. "=" .. now end
        end
      end
      if #out > 0 then Send("COND|" .. CarKey(car) .. "|" .. table.concat(out, ",")) end
    end
  end
end
local function OnCondition(rest)
  if NetRole() ~= "client" then return end
  local key, list = rest:match("^([^|]+)|(.+)$")
  local car = key and CarByKey(key)
  if not car then return end
  local parts = Parts(car)
  for place, what, said in list:gmatch("([^,:]+):(%a+)=(%d+)") do
    local item = parts[place]
    local now = item and Condition(item, what)
    if now then
      local id = item:GetFullName() .. what
      if Word[id] and now > Word[id] then Send("MEND|" .. key .. "|" .. place .. "|" .. what .. "|" .. (now - Word[id])) end
      said = tonumber(said); Word[id] = said
      if now ~= said then item:SetParameterCurrent(what, said, false, 0) end
    end
  end
end
local function OnMend(rest)
  if NetRole() ~= "server" then return end
  local key, place, what, more = rest:match("^([^|]+)|([^|]+)|(%a+)|(%d+)$")
  local car = key and CarByKey(key)
  local item = car and Parts(car)[place]
  if item then item:ChangeParameterCurrent(what, tonumber(more)) end
end

-- ---------- parts put on or taken off while playing (v0.6.1) ----------
-- One way only, from the host to the friend: the friend's world is a copy that is thrown away, so nothing can double or
-- vanish in the host's one. What the friend takes off or puts on himself stays on his PC.
local Fitted = {}               -- host: car -> { place -> what }, what the friend has been told
local askedParts, calm = false, 0 -- client: has asked for the whole list in this world; seconds since his own cars are gone
AskAgain = function() askedParts, calm = false, 0 end
local function HostHero() -- at the wheel the own hero is not controlled either, the car is
  if NetRole() == "server" then return FriendHero() end -- v0.10.0: not the hero of a dead connection
  local me = LocalHero()
  for _, h in ipairs(All("BP_Hero_C")) do
    if h:IsValid() and not h.bActorIsBeingDestroyed and not h:IsLocallyControlled() and not (me and h:GetAddress() == me:GetAddress()) then return h end
  end
end
-- v0.20.0: two players from the Workshop never found the second seat: the game has a zone to get in only on the left, and says nothing (31.12.2026).
-- E does nothing in the game while his hand is empty. LookToTrace of the game writes 60 times a second into LookToActor what he looks at, up to 3 m away
local function OnFoot() -- and the other one is in this world
  local role, hero = NetRole(), LocalHero()
  if role == "standalone" or role == "client" and not Placed() or not (hero and HostHero()) then return end
  if not (Seated or myCar or hero.ImSitting or hero:GetAttachParentActor():IsValid()) then return hero end
end
local function Full(hero) -- E belongs to the game then
  local i = hero.ItemsInHand[hero.ItemInHandIndex + 1]
  return i and i:IsValid() or hero.GrabbedItem:IsValid()
end
local function TheOther() return MyRole() == "host" and "friend" or "host" end
local listens = false
local byE = parts.New("second seat by E", function() end)
local function LooksInto(hero) -- the car into which E would seat him
  local found
  byE.Run(function()
    local pc = LocalPC()
    parts.Object(pc, "LookToTrace")
    local it = pc.LookToActor
    if not it:IsValid() then return end
    for _, car in ipairs({ it, it.AttachedInCar, it:GetParentActor() }) do -- the car, a door or another part of it, its radio
      if car:IsValid() and car:IsA("/Game/VehicleSystem/DemoAssets/Vehicle_DemoBase.Vehicle_DemoBase_C") and Alive(car)
        and (Driving[CarKey(car)] == TheOther() or ToLocal(car, hero:K2_GetActorLocation()).Y > 0) then found = car end
    end
  end)
  return found
end
local function OnE()
  local hero = OnFoot()
  local car = hero and not Full(hero) and LooksInto(hero)
  if car then SitPassenger(car) end
end
local hint = nil -- the last one
local function SeatTick()
  local on = Seated and Seated.car or myCar
  if on and on:IsValid() then Near[CarKey(on)] = { car = on, taken = Driving[CarKey(on)] == TheOther(), door = "G" } end -- he knows this one, also when he gets out
  local hero = OnFoot()
  if not hero then return end
  if not listens then byE.Run(function() for _, name in ipairs(KeysOf("keyInteract")) do require("keys").On(name, OnE) end; listens = true end) end
  if cfg.Hints == false then return end
  local at, other, drives = hero:K2_GetActorLocation(), TheOther(), false
  for _, who in pairs(Driving) do drives = drives or who == other end
  for key, it in pairs(Near) do
    local d = it.car:IsValid() and sub(it.car:K2_GetActorLocation(), at)
    if not d or dot(d, d) > 600 ^ 2 then Near[key] = nil else it.taken = it.taken and Driving[key] == other end
  end
  local car = LooksInto(hero)
  local key, door = car and CarKey(car), Full(hero) and "G" or "E"
  local was = key and Near[key] and Near[key].door
  if not key or was and (was == door or was == "G") then -- G always works: who has read that needs no other
    car, door = drives and NearestCar(hero, 450), nil -- the one that G takes
    key = car and CarKey(car)
    if not key or Driving[key] ~= other or Near[key] and Near[key].taken then return end
  end
  local shown = Showing()
  if shown and shown ~= hint then return end -- he reads something else, this can wait
  hint = door == "G" and L("[G] сесть пассажиром") or door and L("[E] сесть пассажиром") or L("G: сесть пассажиром")
  Near[key] = { car = car, taken = Driving[key] == other, door = door or Near[key] and Near[key].door }
  Show(hint, 5)
end
-- The game passes a part through the hands of the hero: attaching empties the slot he has open, taking off fills it.
-- While the mod does it, main.lua names the host's hero, whose hands are always empty on this PC.
function M.WithHostHands(f)
  M.Hands = HostHero()
  local ok, e = pcall(f)
  M.Hands = nil
  if not ok then error(e, 0) end
end
local function Class(item) return item:GetClass():GetFullName():match("%S+$") end
local function What(item) -- "class", for a wheel "class+place:class of the tire"
  local on = {}
  for place, thing in pairs(Parts(item)) do on[#on + 1] = "+" .. place .. ":" .. Class(thing) end
  table.sort(on)
  return Class(item) .. table.concat(on)
end
local Caps = {} -- see "doors, hood and trunk"
-- v0.11.0: the radio plays only the cassette it has been told about, and gives out only that one.
local function Radio(car) -- the radio of the car and the cassette in it
  local child = car.childMagnitola
  local radio = child and child:IsValid() and child.ChildActor
  if not (radio and radio:IsValid()) then return end
  local tape = radio.MyCassette
  return radio, tape and tape:IsValid() and tape or nil
end
local function IsTape(item) return item.NowAttachedToSocket:ToString() == "socCassette" end
function M.Mounted(item) -- the mod has put it on a car. After AttachItem, as the game does it when a car is loaded
  local radio = IsTape(item) and Radio(item:GetAttachParentActor())
  if radio then radio:InsertCassette(item, true) end
  Caps[item:GetFullName()] = { fresh = os.time() }
end
function M.TakeOff(item) -- the car forgets its engine or wheel here
  local radio, tape
  if IsTape(item) then radio, tape = Radio(item:GetAttachParentActor()) end
  if tape and tape:GetAddress() == item:GetAddress() then radio:EjectCassette() else item:DetachItemFrom() end
end
local function Track(tape, what) local v = {}; tape:GetParameterCurrent(what, v, {}, {}, {}); return v.Value or 0 end
function M.TellTape(car) -- which song plays and how far it is. Said when somebody chooses one, puts a cassette in or comes in; in between each PC goes on by itself
  local _, tape = Radio(car)
  if tape then Send(string.format("TAPE|%s|%d|%d", CarKey(car), Track(tape, "CurrentTrack"), Track(tape, "CurrentTime"))) end
end
local function OnTape(rest)
  local key, track, time = rest:match("^([^|]+)|(%d+)|(%d+)$")
  local car, radio, tape = key and CarByKey(key), nil, nil
  if car then radio, tape = Radio(car) end
  track, time = tonumber(track), tonumber(time)
  if not tape or Track(tape, "CurrentTrack") == track and math.abs(Track(tape, "CurrentTime") - time) <= 3 then return end -- he hears the same
  local paused = radio.InPause
  tape:SetParameterCurrent("CurrentTrack", track, false, 0); tape:SetParameterCurrent("CurrentTime", time, false, 0)
  radio:PlayTrack(); radio:SetIsPause(paused)
end
local function Remove(item)
  for _, thing in pairs(Parts(item)) do thing:K2_DestroyActor() end
  M.TakeOff(item)
  item:K2_DestroyActor()
end
local function Put(owner, place, class)
  local kind = StaticFindObject(class)
  if not kind:IsValid() then LoadAsset(class:match("^[^.]+")); kind = StaticFindObject(class) end
  if not kind:IsValid() then P("seats: no such part here: " .. class); return end
  local l, game = owner:K2_GetActorLocation(), StaticFindObject("/Script/Engine.Default__GameplayStatics")
  local at = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = V(l.X, l.Y, l.Z + 300), Scale3D = V(1, 1, 1) }
  local item = game:BeginDeferredActorSpawnFromClass(owner, kind, at, 1, nil)
  game:FinishSpawningActor(item, at)
  item:AttachItem(owner, nil, FName(place)); item:Loaded() -- as the game itself does when it loads a save
  M.Mounted(item)
  return item
end
local function Dress(item, what) -- the tire on a wheel
  local want = {}
  for on, kind in what:gmatch("%+([^:]+):([^+]+)") do want[on] = kind end
  for on, thing in pairs(Parts(item)) do if want[on] == Class(thing) then want[on] = nil else Remove(thing) end end
  for on, kind in pairs(want) do Put(item, on, kind) end
end
local function Fit(car, place, what)
  local class, item = what:match("^[^+]+"), Parts(car)[place]
  if item and Class(item) ~= class then Remove(item); item = nil end
  if not class then return end
  item = item or Put(car, place, class)
  if item then Dress(item, what) end
end
local function CarsByKey() -- switched off in config.lua, two cars of one class have the same key and their parts are left alone
  local out, seen = {}, {}
  for _, car in ipairs(FindAllOf("Vehicle_DemoBase_C") or {}) do
    if Alive(car) then
      local key = CarKey(car)
      out[key] = not seen[key] and car or nil
      seen[key] = true
    end
  end
  return out
end
-- ---------- doors, hood and trunk of the car (v0.11.0) ----------
-- Only who stands at the car can have clicked, so each PC watches the cars next to its own player and tells what has changed.
local CAPS = { _ITEM_CarDoor_parent = "IsClosed", _ITEM_CarHood_parent = "IsClosed", _ITEM_CarTrunkDoor_parent = "IsOpened" } -- all three are true when it stands open, whatever the name says
local flags = {} -- class -> its flag, or false
-- Caps: this very door -> { open = as both know it, said = when this PC told of a click, fresh = when the mod has put it on }
local function Flag(item) -- nil for a part that does not open
  local class = Class(item)
  if flags[class] == nil then
    flags[class] = false
    for name, flag in pairs(CAPS) do if item:IsA("/Game/_ITEMS/Doors/" .. name .. "." .. name .. "_C") then flags[class] = flag end end
  end
  return flags[class] and item.AttachedInCar:IsValid() and flags[class] or nil -- without a car DoInteract takes it into the hand
end
local function SayCap(key, place, open) Send(string.format("CAP|%s|%s|%d", key, place, open and 1 or 0)) end
local function CapTick()
  local role, me, near = NetRole(), LocalHero(), {}
  if role == "standalone" or role == "server" and #RemotePCs() == 0 or not me then Caps = {}; return end
  for key, car in pairs(CarsByKey()) do
    local d = sub(car:K2_GetActorLocation(), me:K2_GetActorLocation())
    for place, item in pairs(dot(d, d) < 1000 ^ 2 and Parts(car) or {}) do
      local flag = Flag(item)
      if flag then
        local id, open = item:GetFullName(), item[flag]
        local cap = Caps[id] or { open = open }
        near[id] = cap
        if cap.fresh and os.time() - cap.fresh < 3 then cap.open = open -- a trunk just put on shuts by itself after a second
        elseif cap.open ~= open then cap.open, cap.said = open, os.time(); SayCap(key, place, open) end
      end
    end
  end
  Caps = near
end
local function OnCap(rest)
  local key, place, open = rest:match("^([^|]+)|([^|]+)|([01])$")
  local car = key and CarsByKey()[key]
  local item = car and Parts(car)[place]
  local flag = item and Flag(item)
  if not flag then return end
  local id = item:GetFullName()
  local cap = Caps[id] or {}
  Caps[id], cap.open = cap, open == "1"
  if item[flag] ~= cap.open then item:DoInteract(item.StaticMesh) end
  if NetRole() == "server" and os.time() - (cap.said or 0) < 3 then SayCap(key, place, cap.open) end -- both have clicked: the words have crossed, this is the last one
end
local function TellCaps(key) -- host. Three seconds later, when the friend has put the parts on
  After(3000, function() Safe("seats.caps", function()
    local car = CarsByKey()[key] -- looked up anew: another world may have come
    for place, item in pairs(car and Parts(car) or {}) do local flag = Flag(item); if flag then SayCap(key, place, item[flag]) end end
  end) end)
end
local function FitTick()
  if cfg.LiveParts == false then return end
  if NetRole() == "server" and #RemotePCs() > 0 then
    for key, car in pairs(CarsByKey()) do
      local id, now = car:GetFullName(), {}
      for place, item in pairs(Parts(car)) do now[place] = What(item) end
      local was = Fitted[id] or now
      Fitted[id] = now
      for place in pairs(was) do if not now[place] then Send("PART|" .. key .. "|" .. place .. "|") end end
      for place, what in pairs(now) do if was[place] ~= what then Send("PART|" .. key .. "|" .. place .. "|" .. what) end end
      if now.socCassette and now.socCassette ~= was.socCassette then M.TellTape(car) end
      for place, what in pairs(now) do if was[place] ~= what then TellCaps(key); break end end
    end
  else
    Fitted = {}
    if NetRole() ~= "client" or askedParts then return end
    local own, his = false, false
    for _, car in ipairs(FindAllOf("Vehicle_DemoBase_C") or {}) do
      if Alive(car) then his = true elseif car:IsValid() and not car.bActorIsBeingDestroyed then own = true end
    end
    calm = Placed() and his and not own and HostHero() and calm + 1 or 0 -- his own cars come only at the end of loading
    if calm >= 5 then askedParts = true; Send("PARTS") end -- the host may have changed something while the friend was loading
  end
end
local function Ready() -- while he is loading, or the host is too far away to be known here, the whole list comes later
  if cfg.LiveParts == false or not askedParts then return false end
  if not HostHero() then AskAgain() end
  return askedParts
end
local function OnPart(rest)
  if NetRole() ~= "client" or not Ready() then return end
  local key, place, what = rest:match("^([^|]+)|([^|]+)|(.*)$")
  local car = key and CarByKey(key)
  if car then M.WithHostHands(function() Fit(car, place, what) end) end
end
local function OnParts(rest)
  if NetRole() == "server" then
    if cfg.LiveParts == false then return end
    for key, car in pairs(CarsByKey()) do
      local out = {}
      for place, item in pairs(Parts(car)) do out[#out + 1] = place .. "=" .. What(item) end
      Send("PARTS|" .. key .. "|" .. table.concat(out, ";")); M.TellTape(car); TellCaps(key)
    end
    return
  end
  if not Ready() then return end
  local key, all = rest:match("^([^|]+)|(.*)$")
  local car = key and CarByKey(key)
  if not car then return end
  local want = {}
  for place, what in all:gmatch("([^=;]+)=([^;]+)") do want[place] = what end
  M.WithHostHands(function()
    for place in pairs(Parts(car)) do if not want[place] then Fit(car, place, "") end end
    for place, what in pairs(want) do Fit(car, place, what) end
  end)
end

-- ---------- colour of a single thing (v0.11.0) ----------
-- Each PC rolls the dice for the doors, wheels and mirrors it finds, and a can of paint colours only the copy one looks at.
-- One number: 1, then red, green, blue, rust and gloss in hundredths. Glass has no paint, its tint goes the same way.
local painted = {} -- class -> where its colour is, or false
local function Part(x) return math.max(0, math.min(999, math.floor(x * 100 + 0.5))) end
local function Hue(item, new)
  local class = item:GetClass():GetFName():ToString()
  if painted[class] == nil then
    painted[class] = class:find("Windshield", 1, true) and "tint" or false
    for _, name in ipairs({ "COMP_Painting", "COMP_Painting1" }) do -- the second one: hoods and trunk lids (v0.11.1)
      if item[name] and item[name]:IsValid() then painted[class] = name end
    end
  end
  if not painted[class] then return nil end
  local paint = painted[class] ~= "tint" and item[painted[class]]
  if new then
    local r, g, b, a, metallic = new:match("^1(%d%d%d)(%d%d%d)(%d%d%d)(%d%d%d)(%d%d%d)$")
    if not metallic then return nil end
    local colour = { R = r / 100, G = g / 100, B = b / 100, A = a / 100 }
    if paint then paint:LoadColor(colour, metallic / 100) else item:ApplyTint(colour) end
  end
  local c = paint and paint.MyColor or item.MyTint
  return string.format("1%03d%03d%03d%03d%03d", Part(c.R), Part(c.G), Part(c.B), Part(c.A), paint and Part(paint.MyMetallic) or 0)
end
local function Painted(car) -- everything on it that may have a colour of its own, also the cap on a wheel
  local out = {}
  for place, item in pairs(Parts(car)) do
    out[place] = item
    for on, thing in pairs(Parts(item)) do out[place .. "+" .. on] = thing end
  end
  return out
end

-- ---------- colour and lights of the car (v0.6.0) ----------
local Shared = {}
function Shared.PAINT(car, new)
  local p = car.COMP_Painting
  if not p or not p:IsValid() then return nil end
  if new then
    local r, g, b, a, metallic = new:match("^([^,]+),([^,]+),([^,]+),([^,]+),([^,]+)$")
    if not metallic then return nil end
    p:LoadColor({ R = tonumber(r), G = tonumber(g), B = tonumber(b), A = tonumber(a) }, tonumber(metallic))
    p:ChangeGasTankColor()
  end
  local c = p.MyColor
  return string.format("%.3f,%.3f,%.3f,%.3f,%.3f", c.R, c.G, c.B, c.A, p.MyMetallic)
end
function Shared.LIGHT(car, new)
  if car.HeadlightOn == nil then return nil end
  local function now() return tostring(car.HeadlightOn), tostring(car.AdditionalLightOn), tostring(car.BlinklightsIsOn) end
  if new then
    local head, more, blink = now()
    local head2, more2, blink2 = new:match("^(%a+),(%a+),(%a+)$")
    if not blink2 then return nil end
    if head ~= head2 then car:SetHeadlight(head2 == "true") end
    if more ~= more2 then car:SetAdditionalLight(more2 == "true") end
    if blink ~= blink2 then car:SwitchBlinkLights() end
  end
  return table.concat({ now() }, ",")
end
function Shared.RADIO(car, new) -- v0.11.0
  local radio, tape = Radio(car)
  if not tape then return nil end
  if new then
    local paused, volume = new:match("^(%a+),([%d.]+)$")
    if not volume then return nil end
    if paused ~= tostring(radio.InPause) then radio:SetIsPause(paused == "true") end
    radio:SetVolume(tonumber(volume))
  end
  return string.format("%s,%.3f", tostring(radio.InPause), radio.NowVolume)
end
local sharedTicks = 0
local SaidAt = {} -- when this PC has sent its own change
local HeardAt = {} -- host: when the friend has. For 3 seconds from then on the friend takes no word from here, so the host waits with his
local function SharedTick()
  CheckWorld()
  local server = NetRole() == "server"
  if NetRole() == "standalone" or (server and #RemotePCs() == 0) then Agreed = {}; return end
  sharedTicks = sharedTicks + 1
  local again = server and sharedTicks % 15 == 0 -- the host's word is repeated for a car that came late or had a flat battery
  local function News(what, thing, now)
    local id = now and what .. thing:GetFullName()
    if id and os.time() - (HeardAt[id] or 0) <= 3 then return end
    if now and (again or Agreed[id] ~= now) and (server or Agreed[id]) then Agreed[id], SaidAt[id] = now, os.time(); return true end
  end
  for _, car in ipairs(FindAllOf("Vehicle_DemoBase_C") or {}) do
    if Alive(car) then
      for what, state in pairs(Shared) do
        local now = state(car)
        if News(what, car, now) then Send(what .. "|" .. CarKey(car) .. "|" .. now) end
      end
      local hues, told = {}, Fitted[car:GetFullName()]
      for place, item in pairs(Painted(car)) do
        local now = (not told or told[place:match("^[^+]+")]) and Hue(item) -- first the part, then its colour
        if News("HUE", item, now) then hues[#hues + 1] = place .. "=" .. now end
      end
      if #hues > 0 then Send("HUE|" .. CarKey(car) .. "|" .. table.concat(hues, ";")) end
    end
  end
end
local function Agree(what, thing, state, new)
  local now = state(thing)
  if not now then return end
  local id = what .. thing:GetFullName()
  -- the friend has just changed it himself: his word is about to go out, or the host said this before he heard it
  if NetRole() == "client" and Agreed[id] and (Agreed[id] ~= now or os.time() - (SaidAt[id] or 0) < 3) then return end
  if now ~= new then now = state(thing, new) end
  Agreed[id], HeardAt[id] = now, NetRole() == "server" and os.time() or nil
end
local function OnShared(what, rest)
  local key, new = rest:match("^([^|]+)|(.+)$")
  local car = key and CarByKey(key)
  if car then Agree(what, car, Shared[what], new) end
end
local function OnHue(rest)
  local key, all = rest:match("^([^|]+)|(.+)$")
  local car = key and CarByKey(key)
  local parts = car and Painted(car) or {}
  for place, new in (all or ""):gmatch("([^=;]+)=(%d+)") do if parts[place] then Agree("HUE", parts[place], Hue, new) end end
end

-- ---------- "restore the car" in the pause menu (v0.6.0) ----------
-- On the friend's PC the button turns over only his own copy, so the host's car does the same.
-- The button, not StartFixVehicle: the game itself calls that one at the friend after the host's car, without an end.
local FIX = "/Game/_HUD/PauseMenu/WBP_PauseMenu.WBP_PauseMenu_C:BndEvt__WBP_PauseMenu_cbtnEvacuator_K2Node_ComponentBoundEvent_0_Clicked__DelegateSignature"
local fixHooked = false
local function HookFix() -- the menu's class is there only after a world is loaded
  if fixHooked or not StaticFindObject(FIX):IsValid() then return end
  fixHooked = true
  RegisterHook(FIX, function()
    if NetRole() ~= "client" then return end
    After(300, function() Safe("seats.fix", function() -- the game may first move the car to a free place
      local hero = LocalHero()
      local car = hero and hero.LastCar
      if not car or not car:IsValid() then return end
      local key = CarKey(car)
      if Driving[key] == "friend" then return end -- behind the wheel his copy is the real one
      Send("FIX|" .. key .. "|" .. fmt(car:K2_GetActorLocation()) .. "|" .. string.format("%.0f", car:K2_GetActorRotation().Yaw))
    end) end)
  end)
end
local function OnFix(rest)
  if NetRole() ~= "server" then return end
  local key, pos, yaw = rest:match("^([^|]+)|([^|]+)|(%-?%d+)$")
  local car = key and CarByKey(key)
  if not car or Driving[key] == "host" then return end
  local to = parse(pos)
  local d = sub(car:K2_GetActorLocation(), to)
  if dot(d, d) > 1000 ^ 2 then car:TeleportVehicle(to, { Pitch = 0, Yaw = tonumber(yaw), Roll = 0 }) end -- the game chose a free place near the tunnel
  P("seats: the friend restores " .. key)
  car:StartFixVehicle()
  if car.MyTrailer and car.MyTrailer:IsValid() then car.Vehicle_Hitch:Unhitch() end -- the game's button does it too, but the friend's copy knows no trailer
end

-- v0.11.0: when the host's car jumps far, the engine moves only the body of the friend's copy. The wheels are pulled after it through the
-- ground, and one that stays under it stays there: the car leans on it, or lies on its belly and does not drive. The game's own check for that is off.
local sunk = {} -- car -> for how many seconds a wheel has been too low
local function WheelTick()
  if NetRole() == "standalone" then return end
  for _, car in ipairs(FindAllOf("Vehicle_DemoBase_C") or {}) do
    if Alive(car) then
      local id, low = car:GetFullName(), nil
      for i = 1, #car.Wheels do
        local wheel = car.Wheels[i]
        if wheel.IsConstrained and wheel.WheelMesh:IsSimulatingPhysics(FName("None")) then
          low = low or dot(sub(wheel.WheelMesh:K2_GetComponentLocation(), wheel:K2_GetComponentLocation()), wheel:GetUpVector()) < -wheel.WheelTravel - 10 -- in the air it hangs at -13 with a travel of 10
        end
      end
      sunk[id] = low and (sunk[id] or 0) + 1 or nil
      if low and sunk[id] % 10 == 2 then car:ResetAllWheels(); P("seats: a wheel of " .. car:GetFName():ToString() .. " was under the ground") end
    end
  end
end

function M.Driver(car) return Driving[CarKey(car)] end
function M.OtherSeat(car) return -2 * ToLocal(car, car.camInside:K2_GetComponentLocation()).Y end -- from the driver's seat to the passenger's one, to the right

function M.Settled() -- client: are his own cars gone, does he know one of the host's cars?
  local his = false
  for _, car in ipairs(FindAllOf("Vehicle_DemoBase_C") or {}) do
    if Alive(car) then his = true elseif car:IsValid() and not car.bActorIsBeingDestroyed then return false, false end
  end
  return true, his
end
M.OtherHero, M.Parts, M.CarsByKey, M.CarByKey, M.CarKey, M.What, M.Dress, M.Hue = HostHero, Parts, CarsByKey, CarByKey, CarKey, What, Dress, Hue
function M.TellParts() OnParts("") end -- host: the whole list once more
function M.Tell() -- server: a friend who has just come in does not know who drives
  Told = {}
  for key in pairs(Holder) do if key:find("#", 1, true) then Send("MANY|" .. key:match("^[^#]+")) end end
  for key, who in pairs(Driving) do if who == "host" then Send("DRV_ON|host|" .. key) end end
end

function M.Leave() -- true when the player was sitting in a car or on a chair
  local me = LocalHero()
  if me and me.ImSitting then me.NowRestPlace:Stand(); return true end
  if Seated then SitPassenger(); return true end
  if myCar and myCar:IsValid() then myCar:ExitFromCar(); return true end
  return false
end

function M.Init(api)
  After, Show, L, Showing, All = api.After, api.Show, api.L, api.Showing, api.All
  P, Safe, Send, NetRole, LocalPC, RemotePCs, LocalHero, FriendHero, Placed, cfg, FixTrailers, HookOnce = api.P, api.Safe, api.Send, api.NetRole, api.LocalPC, api.RemotePCs, api.LocalHero, api.FriendHero, api.Placed, api.cfg, api.FixTrailers, api.HookOnce
  api.On("PAX_ON", OnPaxOn); api.On("PAX_OFF", OnPaxOff)
  api.On("ENG", OnEngine); api.On("KEY", OnKey); api.On("FILL", OnFill)
  api.On("COND", OnCondition); api.On("MEND", OnMend); api.On("FIX", OnFix); api.On("PART", OnPart); api.On("PARTS", OnParts); api.On("TAPE", OnTape); api.On("CAP", OnCap); api.On("HUE", OnHue)
  for what in pairs(Shared) do api.On(what, function(rest) OnShared(what, rest) end) end
  api.On("WHICH", OnWhich) -- also when it is off here: the friend waits for the answer
  if cfg.TwoCars ~= false then
    api.On("MANY", function(class) Many[class] = true end)
    RegisterHook(NAMES, function(...) Safe("seats.name", OnName, ...) end)
  end
  api.On("DRV_ON", OnDrvOn); api.On("DRV_OFF", OnDrvOff)
  GameLoop(3000, function()
    if NetRole() ~= "standalone" then Safe("seats.cars", M.ConfigureCars) end
  end)
  if cfg.PassengerView ~= false then GameLoop(16, function()
    if Seated then Safe("seats.view", PassengerView) end
    if Seated or outside then viewOutside.Run() end
  end) end
  GameLoop(250, function() Safe("seats.drive", DriveTick) end)
  GameLoop(500, function() Safe("seats.caps", CapTick); Safe("seats.lean", LeanTick) end)
  GameLoop(500, function() Safe("seats.second", SeatTick) end)
  local second = false
  GameLoop(500, function() -- each of them once a second, but in two halves: 5 ms at once are too many for one picture
    second = not second
    if second then Safe("seats.names", NameTick); Safe("seats.shared", SharedTick); Safe("seats.wheels", WheelTick)
    else Safe("seats.engine", EngineTick); Safe("seats.fit", FitTick); settle.Run() end
  end)
  GameLoop(3000, function() Safe("seats.parts", PartsTick); Safe("seats.hookfix", HookFix); Safe("seats.hookstates", HookStates); Safe("seats.hookhang", HookHang) end)
  RegisterKeyBind(Key.G, function()
    ExecuteInGameThread(function() if NetRole() ~= "standalone" then Safe("seats.G", SitPassenger) end end)
  end)
end

return M
