-- UTSCoop seats (v0.5.4, experimental): car sync through the vehicle plugin's own netcode,
-- friend can drive (car ownership handed to the friend), passenger seat on G, one driver at a time.
local M = {}
local P, Safe, Send, NetRole, LocalPC, RemotePCs, LocalHero, FriendHero, Placed, cfg, FixTrailers, HookOnce
local Show, L -- v0.12.1
local After -- v0.9.3: never ExecuteWithDelay, it runs beside the game thread and breaks the Lua state

local Driving = {}      -- carClass -> "host" | "friend"
local myCar = nil       -- the car this player drives now
local swapping = false  -- moving from the driver's seat to the passenger's one
local Seated = nil      -- local passenger state { car = carActor }
local SeatedRemote = {} -- server: friend passenger { hero, car }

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
local function PassengerView()
  local s = Seated; if not s then return end
  local pc, hero = LocalPC(), LocalHero()
  if not (pc and hero and s.car:IsValid() and pc.Pawn:IsValid() and pc.Pawn:GetAddress() == hero:GetAddress()) then return end
  local at = hero:GetAttachParentActor()
  if not (at:IsValid() and at:GetAddress() == s.car:GetAddress()) then return end
  local cab = s.car:K2_GetActorRotation()
  local turn = s.yaw and cab.Yaw - s.yaw -- a full turn more or less looks the same way
  if turn and math.abs(turn) < 0.01 then return end
  local look = turn and pc:GetControlRotation() or { Yaw = cab.Yaw, Pitch = cab.Pitch - 10 }
  pc:SetControlRotation({ Pitch = look.Pitch, Yaw = look.Yaw + (turn or 0), Roll = 0 })
  s.yaw = cab.Yaw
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
  for _, car in ipairs(FindAllOf("Vehicle_DemoBase_C") or {}) do
    if car:IsValid() then
      local key = car:GetAddress()
      local mine = Driving[CarKey(car)] == "friend" or key == inside -- v0.12.0: or his car has no number for a moment
      if not on and mine and not Silent[key] then Silent[key] = true; car:SetShouldSyncWithServer(false)
      elseif on and Silent[key] then
        Silent[key] = nil; car:SetShouldSyncWithServer(true)
        if not mine then car:OnRep_RestState() end -- he has got out meanwhile: back to where it stands at the host
      end
    end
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
  was.me:K2_DetachFromActor(1, 1, 1)
  was.me:K2_SetActorRotation(was.turn, true)
  was.me:K2_SetActorLocation(was.place, false, {}, true)
  P("seats: out already, the host did not know it yet")
end
local function HookHang()
  HookOnce("/Script/Engine.Actor:OnRep_AttachmentReplication", function(self) Safe("seats.out", BeforeHang, self) end, function() Safe("seats.out", AfterHang) end)
end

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
  if not car then P("seats: no car within 4.5 m"); return end
  local lp = PassengerLocal(car, hero)
  AttachHero(hero, car, lp)
  Seated = { car = car }
  Send("PAX_ON|" .. CarKey(car) .. "|" .. fmt(lp))
  P("seats: passenger in " .. CarKey(car))
end

-- v0.12.0 (r2): the friend's PC moves the trailer on the car that he drives. The place of the host's copy, sent to him, would hold him back like a brake.
local function Towed(car) -- not MyTrailer, that may still name one taken off
  local hook = cfg.FriendTrailer ~= false and cfg.CarSync == "plugin" and car.Vehicle_Hitch
  local on = hook and hook:IsValid() and hook.TrailerHitch
  return on and on:IsValid() and on:GetOwner() or nil
end
M.Towed = Towed
function M.FriendTows(trailer)
  for key, who in pairs(Driving) do
    local car = who == "friend" and CarByKey(key)
    local towed = car and Towed(car)
    if towed and towed:GetAddress() == trailer:GetAddress() then return true end
  end
  return false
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
local STATE = "/Script/VehicleSystemPlugin.VehicleSystemBase:Server_Receive"
local statesHooked, putting = false, false
local Said = {} -- host: car -> where the friend's PC has it: to, turn, rest = it stands, new = said since the last look, far = for how many looks it is not there
local function HookStates()
  if statesHooked or cfg.FriendTrailer == false or not StaticFindObject(STATE .. "NetState"):IsValid() then return end
  statesHooked = true
  for _, name in ipairs({ "NetState", "RestState" }) do
    RegisterHook(STATE .. name, function(self, state) Safe("seats.state", function()
      local s = state:get()
      if NetRole() ~= "server" or s.Timestamp == 0 then return end -- 0: empty, "it stands no more"
      local id, p, r = self:get():GetAddress(), s.Position, s.Rotation
      Said[id] = { to = V(p.X, p.Y, p.Z), turn = { Pitch = r.Pitch, Yaw = r.Yaw, Roll = r.Roll }, rest = name == "RestState", new = true, far = Said[id] and Said[id].far or 0 }
    end) end)
  end
end
local function PutTogether(car, trailer, said)
  putting = true
  After(100, function() -- TeleportVehicle leaves a car without physics. Ordered first: an error below must not leave it so
    putting = false
    Safe("seats.apart", function() for _, body in ipairs({ car, trailer }) do if Alive(body) then body:SetPhysics(true) end end end)
  end)
  car:TeleportVehicle(said.to, said.turn)
  if not trailer then return end
  trailer:TeleportVehicle(trailer:K2_GetActorLocation(), said.turn)
  local hook, at = car.Vehicle_Hitch, trailer:K2_GetActorLocation()
  local gap = sub(hook:K2_GetComponentLocation(), hook.TrailerHitch:K2_GetComponentLocation())
  trailer:TeleportVehicle(V(at.X + gap.X, at.Y + gap.Y, at.Z + gap.Z), said.turn)
end
M.Put = PutTogether
local function TowTick()
  for key, who in pairs(Driving) do
    local car = who == "friend" and not putting and CarByKey(key)
    local said = car and Said[car:GetAddress()]
    local trailer = said and Towed(car)
    if trailer and car.SyncLocation ~= false then -- false: it touches the host's car, contact.lua gives it back where there is room
      local d = sub(car:K2_GetActorLocation(), said.to); d = math.sqrt(dot(d, d)) / 100
      said.far = (said.rest and d > 1 or said.new and d > 6) and said.far + 1 or 0 -- on the way the copy is always some metres behind
      said.new = false
      if said.far > 3 or said.far > 0 and d > 6 then
        P(string.format("seats: %s and its trailer were %.0f m away from where the friend has them", key, d))
        said.far = 0
        PutTogether(car, trailer, said)
      end
    end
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
  car.PlayerState = pc and pc.PlayerState or nil
  car:SetOwner(pc or LocalPC())
  pcall(function() car:Multicast_ChangedOwner() end)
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
function M.Forget() Driving, myCar, Seated, SeatedRemote, swapping, Poured, Word, Agreed, Silent, Said, Keys, Holder, Many = {}, nil, nil, {}, false, {}, {}, {}, {}, {}, {}, {}, {}; AskAgain() end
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
  if role == "server" then TowTick() end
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
  local trailer = car and role == "client" and Towed(car)
  if trailer and #trailer.Wheels > 0 and not trailer.Wheels[1].WheelMesh:IsSimulatingPhysics(FName("None")) then
    trailer:SetPhysics(true) -- the engine makes only the body of his copy fall, the wheels stood still and dragged along the ground
  end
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
  for _, h in ipairs(FindAllOf("BP_Hero_C") or {}) do
    if h:IsValid() and not h.bActorIsBeingDestroyed and not h:IsLocallyControlled() and not (me and h:GetAddress() == me:GetAddress()) then return h end
  end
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
  After, Show, L = api.After, api.Show, api.L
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
  if cfg.PassengerView ~= false then GameLoop(16, function() if Seated then Safe("seats.view", PassengerView) end end) end
  GameLoop(250, function() Safe("seats.drive", DriveTick) end)
  GameLoop(500, function() Safe("seats.caps", CapTick); Safe("seats.lean", LeanTick) end)
  local second = false
  GameLoop(500, function() -- each of them once a second, but in two halves: 5 ms at once are too many for one picture
    second = not second
    if second then Safe("seats.names", NameTick); Safe("seats.shared", SharedTick); Safe("seats.wheels", WheelTick)
    else Safe("seats.engine", EngineTick); Safe("seats.fit", FitTick) end
  end)
  GameLoop(3000, function() Safe("seats.parts", PartsTick); Safe("seats.hookfix", HookFix); Safe("seats.hookstates", HookStates); Safe("seats.hookhang", HookHang) end)
  RegisterKeyBind(Key.G, function()
    ExecuteInGameThread(function() if NetRole() ~= "standalone" then Safe("seats.G", SitPassenger) end end)
  end)
end

return M
