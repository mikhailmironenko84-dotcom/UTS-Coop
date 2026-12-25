-- UTSCoop players (v0.7.0): the players see each other.
-- Every hero has a figure on every PC, but the game hides it and dresses only the own one.
local M = {}
local P, Safe, Send, NetRole, LocalPC, LocalHero, Placed, Driver, OtherSeat, OtherHero

local VEHICLE = "/Game/VehicleSystem/DemoAssets/Vehicle_DemoBase.Vehicle_DemoBase_C"
local BODY = { "skCostume", "skTorso", "skHips", "skLegRight", "skLegLeft", "skArmUpperRight", "skArmUpperLeft", "skArmLowerRight", "skArmLowerLeft", "skHandRight", "skHandLeft" }
local FACE = { "skHair", "skEyebrows", "skBeard" }

local Pose, Dress = {}, {} -- figure -> what it shows now
local Walking = {}         -- figure -> { the hidden body that walks, the bones of the figure }
local theirs = nil         -- the other player's look
local mine = nil           -- client: the own look, not the one of the host's world
local told = nil           -- client: the world in which the host has been told
local gait = nil           -- client: speed, height and seat, as the host knows them
local stood = nil          -- host: where the friend stood before he sat down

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
local function PutOn(fig, look)
  if Dress[fig:GetFullName()] == look then return end
  local sex, head, hair, brow, beard, suit = look:match("^([01])|(%-?%d+)|(%-?%d+)|(%-?%d+)|(%-?%d+)|([^|]+)$")
  if not sex then return end
  Dress[fig:GetFullName()] = look
  fig:ApplyGender(tonumber(sex)); fig:ApplyHead(tonumber(head)); fig:ApplyHairs(tonumber(hair))
  fig:ApplyEyebrows(tonumber(brow)); fig:ApplyBeard(tonumber(beard)); fig:SetCostume(FName(suit))
end

-- ---------- poses ----------
local function Follow(fig, parts, leader) for _, n in ipairs(parts) do fig[n]:SetMasterPoseComponent(leader, true) end end
-- Only the hidden mannequin of the hero can walk, run and jump. Its bones have the names of the figure's, but are turned about
-- their axes: the figure on them looks like a skeleton. So the figure gets bones of its own, turned by { x, y, z, w } from the
-- mannequin's (tools/turns.py computes this from both bodies at rest).
local BONES = {
  { "pelvis", -0.9970, 0.0767, -0.0000, 0.0000 }, { "spine_01", 0.0000, 0.0000, -0.0394, 0.9992 },
  { "spine_02", -0.9999, 0.0148, 0.0000, 0.0000 }, { "spine_03", 0.0000, 0.0000, 0.1205, 0.9927 },
  { "neck_01", 0.0000, -0.0000, -0.0426, 0.9991 }, { "head", -0.5057, 0.4942, 0.5057, 0.4942 },
  { "clavicle_l", -0.7040, -0.0465, -0.0644, 0.7057 }, { "upperarm_l", -0.7040, -0.0031, -0.0002, 0.7102 },
  { "lowerarm_l", -0.8210, -0.0003, 0.0002, 0.5708 }, { "hand_l", 0.9970, 0.0221, 0.0452, 0.0579 },
  { "clavicle_r", -0.7040, -0.0464, -0.0645, 0.7057 }, { "upperarm_r", -0.7040, -0.0035, -0.0001, 0.7101 },
  { "lowerarm_r", -0.8211, -0.0004, 0.0005, 0.5708 }, { "hand_r", 0.9970, 0.0219, 0.0449, 0.0580 },
  { "thigh_l", -0.6524, 0.0410, 0.0247, 0.7563 }, { "calf_l", -0.9914, 0.0583, 0.0288, 0.1137 },
  { "foot_l", 0.0162, 0.0178, -0.4952, 0.8684 }, { "ball_l", -0.0230, -0.0072, 0.9994, 0.0227 },
  { "thigh_r", -0.6525, 0.0410, 0.0247, 0.7563 }, { "calf_r", -0.9914, 0.0583, 0.0288, 0.1136 },
  { "foot_r", 0.0162, 0.0177, -0.4952, 0.8684 }, { "ball_r", -0.0230, -0.0072, 0.9994, 0.0227 },
}
local LEGS = 0.906 -- hip height of the figure / of the mannequin
local WORLD = 0    -- EBoneSpaces::WorldSpace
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
local function Walk(hero, fig)
  fig:SetInCar(false)
  fig:K2_AttachToComponent(hero.Mesh, FName("None"), 2, 2, 2, false)
  hero.Mesh.VisibilityBasedAnimTickOption = 0 -- hidden it would not move its bones
  local body = OwnBones(fig)
  Follow(fig, { "skBase", "skHead" }, body); Follow(fig, FACE, body); Follow(fig, BODY, body) -- a follower cannot lead others
  Walking[fig:GetFullName()] = { hero.Mesh, body }
end
local function Rotator(x, y, z, w) -- quaternion -> degrees, as FQuat::Rotator
  local s, yaw = z * x - w * y, math.atan(2 * (w * z + x * y), 1 - 2 * (y * y + z * z))
  if math.abs(s) > 0.4999995 then
    local up = s > 0 and 1 or -1
    return { Pitch = 90 * up, Yaw = math.deg(yaw), Roll = math.deg(up * yaw - 2 * math.atan(x, w)) }
  end
  return { Pitch = math.deg(math.asin(2 * s)), Yaw = math.deg(yaw), Roll = math.deg(math.atan(-2 * (w * x + y * z), 1 - 2 * (x * x + y * y))) }
end
local function Bones()
  for id, two in pairs(Walking) do
    local from, body = two[1], two[2]
    if not (from:IsValid() and body:IsValid()) then Walking[id] = nil
    else
      for i, b in ipairs(BONES) do
        b.name = b.name or FName(b[1])
        -- v0.10.1: every turn makes the engine compute the place of the bone anew from the last one. Far from the middle of the map (the house
        -- is 7 km away) each time costs a little, 30 times a second: after 10 minutes on foot the shoulder stood 40 cm beside the body.
        body:ResetBoneTransformByName(b.name)
        local q, X, Y, Z, W = from:GetSocketQuaternion(b.name), b[2], b[3], b[4], b[5]
        local x, y, z, w = q.X, q.Y, q.Z, q.W
        body:SetBoneRotationByName(b.name, Rotator(w * X + x * W + y * Z - z * Y, w * Y - x * Z + y * W + z * X, w * Z + x * Y - y * X + z * W, w * W - x * X - y * Y - z * Z), WORLD)
        if i == 1 then
          local hip, foot = from:GetSocketLocation(b.name), from:K2_GetComponentLocation()
          body:SetBoneLocationByName(b.name, { X = foot.X + (hip.X - foot.X) * LEGS, Y = foot.Y + (hip.Y - foot.Y) * LEGS, Z = foot.Z + (hip.Z - foot.Z) * LEGS }, WORLD)
        end
      end
    end
  end
end
local function Sit(fig, car, aside)
  Walking[fig:GetFullName()] = nil
  Follow(fig, { "skBase", "skHead" }, nil); Follow(fig, FACE, fig.skHead); Follow(fig, BODY, fig.skBase)
  fig:K2_AttachToComponent(car.VehicleMesh, FName("socDriver"), 2, 2, 2, false)
  if aside ~= 0 then
    local l, r = fig:K2_GetActorLocation(), car:GetActorRightVector()
    fig:K2_SetActorLocation({ X = l.X + r.X * aside, Y = l.Y + r.Y * aside, Z = l.Z + r.Z * aside }, false, {}, true)
  end
  fig:SetInCar(true)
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
local function Gait()
  local role = NetRole()
  if role ~= "server" and not (role == "client" and Placed()) then return end
  local me = LocalHero(); if not me then return end
  local now = string.format("%.1f|%.1f", me.CharacterMovement.MaxWalkSpeed, me.CapsuleComponent:GetUnscaledCapsuleHalfHeight())
  if me.ImSitting then local l = me.NowRestPlace.Arrow:K2_GetComponentLocation(); now = now .. string.format("|%.1f|%.1f|%.1f", l.X, l.Y, l.Z) end
  if now ~= gait then gait = now; Send("GAIT|" .. now) end
end
local function OnGait(rest)
  local speed, half, seat = rest:match("^(%d+%.%d)|(%d+%.%d)(.*)$")
  local friend = OtherHero() -- on the friend's PC: the host
  if not (speed and friend) then return end
  if NetRole() == "client" then
    if math.abs(friend.CapsuleComponent:GetUnscaledCapsuleHalfHeight() - tonumber(half)) < 0.1 then return end
    friend.CapsuleComponent:SetCapsuleHalfHeight(tonumber(half), true)
    if not friend:GetAttachParentActor():IsValid() then friend:K2_SetActorLocation(friend.ReplicatedMovement.Location, false, {}, true) end
    return
  end
  local move = friend.CharacterMovement
  move.MaxWalkSpeed = tonumber(speed)
  friend.CapsuleComponent:SetCapsuleHalfHeight(tonumber(half), true)
  local x, y, z = seat:match("^|(%-?%d+%.%d)|(%-?%d+%.%d)|(%-?%d+%.%d)$")
  if x then
    stood = stood or friend:K2_GetActorLocation()
    move:SetMovementMode(0, 0)
    friend:K2_SetActorLocation({ X = tonumber(x), Y = tonumber(y), Z = tonumber(z) }, false, {}, true)
  elseif stood then
    if move.MovementMode == 0 then friend:K2_SetActorLocation(stood, false, {}, true); move:SetMovementMode(1, 0) end -- otherwise he "died" and stands next to the host
    stood = nil
  end
end

function M.Forget() Pose, Dress, Walking, told, gait, stood = {}, {}, {}, nil, nil, nil end -- in the next world the figures may have the same names
function M.Init(api)
  P, Safe, Send, NetRole, LocalPC, LocalHero, Placed, Driver, OtherSeat, OtherHero = api.P, api.Safe, api.Send, api.NetRole, api.LocalPC, api.LocalHero, api.Placed, api.Driver, api.OtherSeat, api.OtherHero
  api.On("LOOK", function(look)
    theirs = look
    if NetRole() == "server" then gait = nil; local my = WorldLook(); if my then Send("LOOK|" .. my) end end
  end)
  api.On("GAIT", OnGait)
  api.GameLoop(500, function() Safe("players.tick", Tick) end)
  api.GameLoop(50, function() Safe("players.gait", Gait) end)
  api.GameLoop(33, function() if not Safe("players.bones", Bones) then Walking = {} end end)
end

return M
