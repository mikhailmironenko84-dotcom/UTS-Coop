-- UTSCoop players (v0.7.0): the players see each other.
-- Every hero has a figure on every PC, but the game hides it and dresses only the own one.
local M = {}
local P, Safe, Send, NetRole, LocalPC, LocalHero, Placed, Driver, OtherSeat, OtherHero, cfg

local VEHICLE = "/Game/VehicleSystem/DemoAssets/Vehicle_DemoBase.Vehicle_DemoBase_C"
local BODY = { "skCostume", "skTorso", "skHips", "skLegRight", "skLegLeft", "skArmUpperRight", "skArmUpperLeft", "skArmLowerRight", "skArmLowerLeft", "skHandRight", "skHandLeft" }
local FACE = { "skHair", "skEyebrows", "skBeard" }

local Pose, Dress = {}, {} -- figure -> what it shows now
local Walking = {}         -- figure -> { from = the body that moves, body = the bones of the figure, hero or car, ... }
local theirs = nil         -- the other player's look
local mine = nil           -- client: the own look, not the one of the host's world
local told = nil           -- client: the world in which the host has been told
local gait = nil           -- client: speed, height and seat, as the host knows them
local stood = nil          -- host: where the friend stood before he sat down
local asleep = false       -- the own player sleeps: his clock runs faster. Looked up in Tick, to search for the weather costs time

-- ---------- looks ----------
local FIELDS = { "CharHeadIndex_40_E1FDBCFC49F048D291D025BC1FB7D515", "CharHairIndex_44_8EE56A3844E1650BB131A6884DADF279",
  "CharEyebrowIndex_46_E78D47F54948C20DE8811FBAEBE13BCE", "CharBeardIndex_45_9ED0B0DE49BD973FC0D05C91CF313E5F" }
local function LookOf(save)
  local s = save.SavedHero
  local t = { s.IsFemale_38_4C08BEAD4C8F7DA7B4696AAC88983DCF and 1 or 0 }
  for _, f in ipairs(FIELDS) do t[#t + 1] = math.floor(s[f]) end
  t[#t + 1] = s.CharCostumeName_49_78C6255C46BDF8AED761C6A4BBCD6C58:ToString()
  return table.concat(t, "|")
end
local function WorldLook()
  local sc = FindFirstOf("BP_SaveController_C")
  local save = sc and sc:IsValid() and sc.SaveGameObject
  return save and save:IsValid() and LookOf(save) or nil
end
-- shortcut: the first of the friend's own worlds counts, not the one he played last; matters only when he looks different in them
local function OwnLook()
  local game = StaticFindObject("/Script/Engine.Default__GameplayStatics")
  for _, slot in ipairs({ "UTSR_SaveSlot_1", "UTSR_SaveSlot_2" }) do
    if game:IsValid() and game:DoesSaveGameExist(slot, 0) then
      local save = game:LoadGameFromSlot(slot, 0) -- only read
      if save and save:IsValid() then return LookOf(save) end
    end
  end
  local host = WorldLook()
  return host and (host:gsub("[^|]+$", function(suit) return suit == "Biker" and "Mechanic" or "Biker" end))
end
local function Wear(fig, look)
  local sex, head, hair, brow, beard, suit = look:match("^([01])|(%-?%d+)|(%-?%d+)|(%-?%d+)|(%-?%d+)|([^|]+)$")
  if not sex then return end
  fig:ApplyGender(tonumber(sex)); fig:ApplyHead(tonumber(head)); fig:ApplyHairs(tonumber(hair))
  fig:ApplyEyebrows(tonumber(brow)); fig:ApplyBeard(tonumber(beard)); fig:SetCostume(FName(suit))
end
local function PutOn(fig, look)
  local name = fig:GetFullName()
  if Dress[name] ~= look then Dress[name] = look; Wear(fig, look) end
end

-- ---------- the traders (v0.11.2) ----------
-- Each PC rolls the dice for the sex, the head and the clothes of a trader whenever his shop is loaded. The one who saw him first counts, at once: the host.
local Shops, Traders = {}, {} -- places with the look of the trader there; trader -> the look he wears on this PC
local function Shop(l) -- a level stands in the same place on both PCs
  for _, s in ipairs(Shops) do if (s.X - l.X) ^ 2 + (s.Y - l.Y) ^ 2 + (s.Z - l.Z) ^ 2 < 100 ^ 2 then return s end end
  Shops[#Shops + 1] = { X = l.X, Y = l.Y, Z = l.Z }
  return Shops[#Shops]
end
local function Index(list, mesh) -- as the game counts, from 0. Bald and without a beard are entries too
  local want = mesh:IsValid() and mesh:GetAddress()
  for i = 1, #list do if (list[i]:IsValid() and list[i]:GetAddress()) == want then return i - 1 end end
  return -1
end
local function Face(a)
  local paint = a.skCostume:GetMaterial(0)
  return table.concat({ a.IsFemale and 1 or 0, Index(a.IsFemale and a.HeadsFemaleArray or a.HeadsMaleArray, a.skHead.SkeletalMesh), Index(a.HairsArray, a.skHair.SkeletalMesh),
    Index(a.IsFemale and a.EyebrowsFemaleArray or a.EyebrowsMaleArray, a.skEyebrows.SkeletalMesh), Index(a.BeardsArray, a.skBeard.SkeletalMesh), a.MyCostume:ToString(),
    paint:IsValid() and paint:GetFullName():match("%S+$") or "" }, "|")
end
local function TraderTick()
  local role, here = NetRole(), {}
  if role == "standalone" or role == "client" and not Placed() then return end
  for _, a in ipairs(FindAllOf("CHAR_Npc_Trader_C") or {}) do
    if a:IsValid() and not a.bActorIsBeingDestroyed and a.MyCostume:ToString() ~= "None" then -- the game names his clothes last. MyAnimBp will not do: one in a shop on the road only plays an animation and has none
      local name, shop = a:GetFullName(), Shop(a:K2_GetActorLocation())
      if not shop.look then shop.look = Face(a)
      elseif Traders[name] ~= shop.look then
        local look, paint = shop.look:match("^(.*)|([^|]*)$")
        Wear(a, look) -- the game takes a new colour of the clothes by chance here
        local colour = paint:find("^/Game/") and StaticFindObject(paint)
        if colour and colour:IsValid() and colour:IsA("/Script/Engine.MaterialInterface") then a.skCostume:SetMaterial(0, colour) end
      end
      here[name] = shop.look
      if role == "client" and not Traders[name] then Send(string.format("TRADER|%.0f,%.0f,%.0f|%s", shop.X, shop.Y, shop.Z, shop.look)) end
    end
  end
  Traders = here -- one whose shop is unloaded comes back with another face and maybe under the same name
end
local function OnTrader(rest)
  local x, y, z, look = rest:match("^(%-?%d+),(%-?%d+),(%-?%d+)|([01]|.+|[^|]*)$")
  if not x then return end
  local shop = Shop({ X = tonumber(x), Y = tonumber(y), Z = tonumber(z) })
  if NetRole() == "client" or not shop.look then shop.look = look; TraderTick()
  elseif shop.look ~= look then Send("TRADER|" .. x .. "," .. y .. "," .. z .. "|" .. shop.look) end
end

-- ---------- poses ----------
-- Only the hidden mannequin of the hero can walk, run and jump. Its bones have the names of the figure's, but are turned about
-- their axes: the figure on them looks like a skeleton. So the figure gets bones of its own. v0.11.0: pose.lua says how they are
-- turned; crouching, sitting, lying and looking about are made there, the game has no such animations.
local Pos = require("pose")
local SPACE = 1            -- EBoneSpaces::ComponentSpace
local seat = nil           -- where the other player sits or lies: { kind, x, y, z, yaw, floor }. S = seat, B = bed, L = sleeps on the ground
local view = nil           -- where he looks while he sits: { pitch, yaw against the car or the seat }
local Acts = {}            -- the gestures, see M.Act
local looked, wait = nil, 0 -- what the other one knows of the own view; ticks until the next word about it
local BED_FORWARD, BED_UP = 75, 61 -- from the arrow of a bed to the hip of the one who lies there
local function Follow(fig, parts, leader) for _, n in ipairs(parts) do fig[n]:SetMasterPoseComponent(leader, true) end end
local function OwnBones(fig)
  local class = StaticFindObject("/Script/Engine.PoseableMeshComponent")
  local body = fig:GetComponentByClass(class)
  if body:IsValid() then return body end
  body = fig:AddComponentByClass(class, false, { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = 0 }, Scale3D = { X = 1, Y = 1, Z = 1 } }, false)
  body:SetSkeletalMesh(fig.skBase.SkeletalMesh, true)
  body:SetVisibility(false, false)
  body.VisibilityBasedAnimTickOption = 0
  return body
end
local function Lead(fig) -- all that is seen of him hangs on his own bones
  local body = OwnBones(fig)
  Follow(fig, { "skHead" }, body); Follow(fig, FACE, body); Follow(fig, BODY, body) -- a follower cannot lead others
  return body
end
local function Walk(hero, fig)
  fig:SetInCar(false)
  fig:K2_AttachToComponent(hero.Mesh, FName("None"), 2, 2, 2, false)
  hero.Mesh.VisibilityBasedAnimTickOption = 0 -- hidden it would not move its bones
  local body = Lead(fig)
  Follow(fig, { "skBase" }, body)
  Walking[fig:GetFullName()] = { from = hero.Mesh, body = body, hero = hero, crouch = 0 }
end
local function Sit(fig, car, aside)
  Follow(fig, { "skBase" }, nil) -- it cannot be seen, only the driving animation of the game plays on it
  fig.skBase.VisibilityBasedAnimTickOption = 0
  local body = Lead(fig)
  fig:K2_AttachToComponent(car.VehicleMesh, FName("socDriver"), 2, 2, 2, false)
  -- v0.12.0 (r1): straight from one seat to the other he is attached to the same place, then the engine leaves him where he is, 90 cm aside
  local exact = cfg.PassengerView ~= false
  if aside ~= 0 or exact then
    local l, r = exact and car.VehicleMesh:GetSocketLocation(FName("socDriver")) or fig:K2_GetActorLocation(), car:GetActorRightVector()
    fig:K2_SetActorLocation({ X = l.X + r.X * aside, Y = l.Y + r.Y * aside, Z = l.Z + r.Z * aside }, false, {}, true)
  end
  fig:SetInCar(true)
  Walking[fig:GetFullName()] = { from = fig.skBase, body = body, car = car, lap = aside ~= 0 }
end
local function Car(hero) -- the car he is in; does the own player drive it
  local car = hero.ImInCar
  if car and car:IsValid() then return car, true end
  car = hero:GetAttachParentActor()
  return car and car:IsValid() and car:IsA(VEHICLE) and car or nil, false
end
M.Car = Car
local function Arm(me, fig, car, drives) -- v0.19.1: only his arm, as he sees it himself, see Raise. In a car it goes with the cab, on foot with his look
  local body = Lead(fig)
  fig:K2_AttachToComponent(car and car.VehicleMesh or me.FollowCamera, FName("None"), 2, 2, 2, false)
  fig:K2_SetActorRelativeRotation({ Pitch = 0, Yaw = -90, Roll = 0 }, false, {}, true) -- a figure looks along +Y
  fig:K2_SetActorRelativeLocation({ X = 0, Y = 0, Z = 0 }, false, {}, true)
  Walking[fig:GetFullName()] = { from = body, body = body, arm = true, car = car, eyes = car and (drives and car.camInside or me.FollowCamera) }
end
function M.Act(own, act) Acts[own] = act end -- gestures.lua: what the own figure (true) or the other one (false) does with its arms or all of itself
function M.Asleep() return asleep end
local function Around(degrees) return (degrees + 180) % 360 - 180 end
local function Pitch(hero) return Around(hero.RemoteViewPitch * 360 / 255) end -- the engine sends it to everybody
local function Seated(it, back, at) -- his seat -> what pose.lua wants to know. back: turn into the space of the figure, at: where that is
  local s, turn = seat, math.rad(seat[5])
  local forward, up = s[1] == "S" and 0 or s[1] == "B" and BED_FORWARD or 20, s[1] == "S" and -3 or s[1] == "B" and BED_UP or s[6] + 11 - s[4]
  local x, y, z = s[2] + math.cos(turn) * forward - at.X, s[3] + math.sin(turn) * forward - at.Y, s[4] + up - at.Z
  if x * x + y * y + z * z > 400 ^ 2 then return end -- the news of the seat and his place do not come together
  local facing = it.from:K2_GetComponentRotation().Yaw + 90 -- the figure looks along +Y
  return Pos.rot(back, { x, y, z }), { kind = s[1] == "S" and "sit" or "lie", turn = Around(s[5] - facing), floor = s[6] - at.Z, time = os.clock(),
    pitch = view and view[1], yaw = view and view[2] }
end
local function Raise(it) -- the whole body is a grain in the shoulder, which is below the picture; only the arm comes back out of it
  local act, body = Acts[true], it.body
  if not act then return end
  if it.eyes then it.fig:K2_SetActorLocation(it.eyes:K2_GetComponentLocation(), false, {}, true) end -- he leans and crouches in the cab
  local shoulder, turns = Pos.Eyes(os.clock() - act.since, act.side)
  local function Place(name, q, size)
    body:SetBoneTransformByName(FName(name), { Rotation = { X = q[1], Y = q[2], Z = q[3], W = q[4] }, Translation = { X = shoulder[1], Y = shoulder[2], Z = shoulder[3] }, Scale3D = { X = size, Y = size, Z = size } }, SPACE)
  end
  Place("pelvis", { 0, 0, 0, 1 }, 0.001)
  for i, t in ipairs(turns) do
    if i == 1 then Place(t[1], t[2], 1)
    else body:ResetBoneTransformByName(FName(t[1])); body:SetBoneRotationByName(FName(t[1]), Pos.Rotator(t[2]), SPACE) end
  end
end
local function Bones()
  for id, it in pairs(Walking) do
    local from, body = it.from, it.body
    if not (from:IsValid() and body:IsValid()) or it.car and not it.car:IsValid() then Walking[id] = nil
    elseif it.arm then Raise(it)
    else
      local back, at, src = Pos.inv(Pos.Turn(from:K2_GetComponentRotation())), from:K2_GetComponentLocation(), {}
      -- v0.11.5: a road or another biome is made on the way, under another name on each PC. While the host stands on such ground the engine here does not
      -- count his steps and never puts on the mode from the line: he got out of the car or landed and went on falling. So it is put on here.
      local move = it.hero and it.hero.CharacterMovement
      if move and not it.own and NetRole() == "client" and it.hero.ReplicatedMovementMode == 1 and move.MovementMode ~= 1 then move:SetMovementMode(1, 0) end
      local hip, o
      if it.hero and seat and not it.own then hip, o = Seated(it, back, at) end
      if not o then
        for i, b in ipairs(Pos.BONES) do
          local q = from:GetSocketQuaternion(FName(b[1]))
          src[i] = Pos.mul(back, { q.X, q.Y, q.Z, q.W })
        end
        local l = from:GetSocketLocation(FName(Pos.BONES[1][1]))
        hip = Pos.rot(back, { l.X - at.X, l.Y - at.Y, l.Z - at.Z })
        if it.car then
          local at = view
          if it.own then at = looked end
          o = { kind = "car", lap = it.lap, pitch = at and at[1], yaw = at and at[2] }
        else
          local sunk = math.max(0, 88 - it.hero.CapsuleComponent:GetUnscaledCapsuleHalfHeight()) -- standing 88, crouching 45
          it.crouch = it.crouch + math.max(-0.15, math.min(0.15, sunk / 43 - it.crouch))
          o = { kind = "walk", crouch = it.crouch, lift = sunk, pitch = Pitch(it.hero) }
        end
      end
      local act, kind = Acts[it.own or false], o.kind
      if act and kind ~= "lie" then
        o.act = { act.n, os.clock() - act.since, act.side }
        kind = kind .. act.n .. (act.yaw and " outside" or "")
        if act.yaw and it.hero then o.turn, o.pitch = Around(act.yaw - 90 - from:K2_GetComponentRotation().Yaw), 0 end -- his mouse only goes around him
      end
      local q, place, fingers = Pos.Make(src, hip, o)
      if it.kind ~= kind then it.was, it.since, it.kind = it.kind and { it.q, it.place }, 0, kind end -- from one pose into the other in a third of a second
      if it.was then
        it.since = it.since + 0.1
        if it.since >= 1 then it.was = nil else q, place = Pos.Between(q, place, it.was[1], it.was[2], it.since) end
      end
      it.q, it.place = q, place
      for i, b in ipairs(Pos.BONES) do
        local name = FName(b[1])
        -- v0.10.1: every turn makes the engine compute the place of the bone anew from the last one, and each time costs a little: after
        -- 10 minutes on foot the shoulder stood 40 cm beside the body. So its place in the joint is restored first.
        body:ResetBoneTransformByName(name)
        body:SetBoneRotationByName(name, Pos.Rotator(q[i]), SPACE)
        if i == 1 then body:SetBoneLocationByName(name, { X = place[1], Y = place[2], Z = place[3] }, SPACE) end
      end
      for _, f in ipairs(it.fingers or {}) do body:ResetBoneTransformByName(FName(f[1])) end
      for _, f in ipairs(fingers or {}) do body:SetBoneRotationByName(FName(f[1]), Pos.Rotator(f[2]), SPACE) end
      it.fingers = fingers
    end
  end
end
function M.Own(at, eyes) -- v0.18.0: the own figure, for a player who looks from outside. at: the car in which it sits, true: on its feet (v0.19.0), nil: as the game had it. eyes (v0.19.1): he looks through his own eyes and sees his arm
  local me = LocalHero()
  local fig = me and me.refHeroChar
  if not (fig and fig:IsValid()) then return end
  local car, drives = Car(me)
  if at then
    if eyes then Arm(me, fig, at ~= true and at or nil, drives) elseif at == true then Walk(me, fig) else Sit(fig, at, drives and 0 or OtherSeat(at)) end
    local it = Walking[fig:GetFullName()]
    it.own, it.fig = true, fig
    for _, b in ipairs(Pos.BONES) do it.body:ResetBoneTransformByName(FName(b[1])) end -- nothing is left of the pose before
    for _, f in ipairs(Pos.FINGERS) do for _, s in ipairs({ "_l", "_r" }) do it.body:ResetBoneTransformByName(FName(f[1] .. s)) end end
    Bones()
  else
    Walking[fig:GetFullName()] = nil
    Follow(fig, { "skBase", "skHead" }, nil); Follow(fig, BODY, fig.skBase); Follow(fig, FACE, fig.skHead)
    fig:K2_AttachToComponent(drives and car.VehicleMesh or me.childCharacter, FName(drives and "socDriver" or "None"), 2, 2, 2, false) -- at the wheel the game needs the figure there
    fig:K2_SetActorRelativeLocation({ X = 0, Y = 0, Z = 0 }, false, {}, true) -- attached to the same place again, the engine leaves it aside
    fig:SetInCar(drives)
  end
  fig:SetActorHiddenInGame(not (at or drives and car.camOutside:IsActive()))
end
function M.Body(hero) -- the bones of his figure, to hang something on "hand_r"
  local fig = hero and hero.refHeroChar
  local it = fig and fig:IsValid() and Walking[fig:GetFullName()]
  return it and it.body:IsValid() and it.body or nil
end
local function Show(hero, other)
  local fig = hero.refHeroChar
  if not (fig and fig:IsValid()) then return end
  local car = hero:GetAttachParentActor()
  if not (car and car:IsValid() and car:IsA(VEHICLE)) then car = nil end
  local drives = car and Driver(car) == other
  local pose = car and (drives and "drives " or "sits in ") .. car:GetFullName() or "walks"
  local id = fig:GetFullName()
  if Pose[id] ~= pose then
    Pose[id] = pose
    if car then Sit(fig, car, drives and 0 or OtherSeat(car)) else Walk(hero, fig) end
    P("players: the " .. other .. " " .. pose:match("^%a+"))
  end
  if theirs then PutOn(fig, theirs) end
  if fig.bHidden then fig:SetActorHiddenInGame(false) end -- the game hides it again now and then
end

local function Tick()
  local role = NetRole()
  local sky = role ~= "standalone" and FindFirstOf("BP_StylizedWeather_C")
  asleep = sky and sky:IsValid() and sky.TimePlayRate ~= 1 or false
  if role == "standalone" then M.Forget(); theirs = nil; return end
  local me = LocalHero(); if not me then return end
  for _, h in ipairs(FindAllOf("BP_Hero_C") or {}) do
    if h:IsValid() and not h.bActorIsBeingDestroyed and h:GetAddress() ~= me:GetAddress() then
      Safe("players.show", Show, h, role == "server" and "friend" or "host")
    end
  end
  if role ~= "client" or not Placed() then return end
  mine = mine or OwnLook(); if not mine then return end
  if me.refHeroChar and me.refHeroChar:IsValid() then PutOn(me.refHeroChar, mine) end
  local world = LocalPC():GetFullName()
  if told ~= world then told = world; Send("LOOK|" .. mine) end
end

-- v0.9.2: running, crouching and sitting down change the hero only on the PC of the player. The host would go on with his own numbers and pull the friend back.
-- v0.10.1: the friend is told the height of the host: his game pushed a crouching host out of the ground, and he hung in the air.
-- v0.11.0: with the kind of the seat, how it is turned and how high the ground is; a player who sleeps where he stands lies on the ground.
local function Look(me) -- where the own player looks while he sits. On foot the engine tells it by itself
  local car = me.ImInCar
  if not (car and car:IsValid()) then car = me:GetAttachParentActor() end
  local base = car and car:IsValid() and car:IsA(VEHICLE) and car:K2_GetActorRotation() or me.ImSitting and { Pitch = 0, Yaw = me.NowRestPlace.Arrow:K2_GetComponentRotation().Yaw }
  wait = wait - 1
  if not base then looked, wait = nil, 0; return end
  local camera = LocalPC().PlayerCameraManager
  if wait > 0 or not (camera and camera:IsValid()) then return end
  local eyes = camera:GetCameraRotation()
  local pitch, yaw = Around(eyes.Pitch - base.Pitch), Around(eyes.Yaw - base.Yaw)
  if asleep then pitch, yaw = -40, 0 end
  if looked and math.abs(looked[1] - pitch) < 6 and math.abs(Around(looked[2] - yaw)) < 6 then return end
  looked, wait = { pitch, yaw }, 4 -- five times a second at the most
  Send(string.format("VIEW|%.0f|%.0f", pitch, yaw))
end
local function Gait()
  local role = NetRole()
  if role ~= "server" and not (role == "client" and Placed()) then return end
  local me = LocalHero(); if not me then return end
  local now = string.format("%.1f|%.1f", me.CharacterMovement.MaxWalkSpeed, me.CapsuleComponent:GetUnscaledCapsuleHalfHeight())
  if me.ImSitting then
    local l, turn = me.NowRestPlace.Arrow:K2_GetComponentLocation(), me.NowRestPlace.Arrow:K2_GetComponentRotation()
    local kind = me.NowRestPlace:GetClass():GetFName():ToString():find("Bed", 1, true) and "B" or "S"
    now = now .. string.format("|%s|%.1f|%.1f|%.1f|%.0f|%.1f", kind, l.X, l.Y, l.Z, turn.Yaw, me.SeatUpPosition.Z - 88)
  elseif gait and asleep and not me:GetAttachParentActor():IsValid() and not (me.ImInCar and me.ImInCar:IsValid()) then
    if gait:find("|L|", 1, true) then return end -- he does not move
    local l, turn = me:K2_GetActorLocation(), me:K2_GetActorRotation()
    now = now .. string.format("|L|%.1f|%.1f|%.1f|%.0f|%.1f", l.X, l.Y, l.Z, turn.Yaw, l.Z - me.CapsuleComponent:GetUnscaledCapsuleHalfHeight())
  end
  if now ~= gait then gait = now; Send("GAIT|" .. now) end
  Look(me)
end
local function OnGait(rest)
  local speed, half, more = rest:match("^(%d+%.%d)|(%d+%.%d)(.*)$")
  local friend = OtherHero() -- on the friend's PC: the host
  if not (speed and friend) then return end
  local kind, x, y, z, yaw, floor = more:match("^|([SBL])|(%-?%d+%.%d)|(%-?%d+%.%d)|(%-?%d+%.%d)|(%-?%d+)|(%-?%d+%.%d)$")
  seat = kind and { kind, tonumber(x), tonumber(y), tonumber(z), tonumber(yaw), tonumber(floor) } or nil
  if not seat then view = nil end
  local move = friend.CharacterMovement
  if NetRole() == "client" then
    if math.abs(friend.CapsuleComponent:GetUnscaledCapsuleHalfHeight() - tonumber(half)) < 0.1 then return end
    friend.CapsuleComponent:SetCapsuleHalfHeight(tonumber(half), true)
    if not friend:GetAttachParentActor():IsValid() then friend:K2_SetActorLocation(friend.ReplicatedMovement.Location, false, {}, true) end
    return
  end
  move.MaxWalkSpeed = tonumber(speed)
  friend.CapsuleComponent:SetCapsuleHalfHeight(tonumber(half), true)
  if kind == "S" or kind == "B" then
    stood = stood or friend:K2_GetActorLocation()
    move:SetMovementMode(0, 0)
    friend:K2_SetActorLocation({ X = tonumber(x), Y = tonumber(y), Z = tonumber(z) }, false, {}, true)
  elseif stood then
    if move.MovementMode == 0 then friend:K2_SetActorLocation(stood, false, {}, true); move:SetMovementMode(1, 0) end -- otherwise he "died" and stands next to the host
    stood = nil
  end
end
local function OnView(rest)
  local pitch, yaw = rest:match("^(%-?%d+)|(%-?%d+)$")
  if pitch then view = { tonumber(pitch), tonumber(yaw) } end
end

function M.Forget() Acts = {}; Pose, Dress, Walking, told, gait, stood, seat, view, looked, Shops, Traders = {}, {}, {}, nil, nil, nil, nil, nil, nil, {}, {} end -- in the next world the figures may have the same names
function M.Init(api)
  P, Safe, Send, NetRole, LocalPC, LocalHero, Placed, Driver, OtherSeat, OtherHero, cfg = api.P, api.Safe, api.Send, api.NetRole, api.LocalPC, api.LocalHero, api.Placed, api.Driver, api.OtherSeat, api.OtherHero, api.cfg
  api.On("LOOK", function(look)
    theirs = look
    if NetRole() == "server" then gait, looked = nil, nil; local my = WorldLook(); if my then Send("LOOK|" .. my) end end
  end)
  api.On("GAIT", OnGait); api.On("VIEW", OnView); api.On("TRADER", OnTrader)
  api.GameLoop(500, function() Safe("players.tick", Tick) end)
  api.GameLoop(2000, function() Safe("players.traders", TraderTick) end)
  api.GameLoop(50, function() Safe("players.gait", Gait) end)
  api.GameLoop(33, function() if not Safe("players.bones", Bones) then Walking = {} end end)
end

return M
