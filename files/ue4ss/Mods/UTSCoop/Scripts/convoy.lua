-- convoy.lua (v0.12.0): two cars go to the next biome. The game takes along only the car that the host drives; the friend's one stood in the garage afterwards.
-- Based on the contributed patch r3, rewritten for this version: the tunnel never closes, the friend's car comes along from wherever it is.
local M = {}
local api, Seats
local trip = nil -- host: the friend's car was put into the new tunnel: its class, the place, the save slot, the time
local seat = nil -- friend: the car in which he was, and until when he may still sit down in it

local function Class(car) return car:GetClass():GetFName():ToString() end

-- The game has just put the host's car into the new tunnel and the others into the garage, the next thing it does is to save the world.
local function Transfer()
  if api.NetRole() ~= "server" then return end
  local mine, his = nil, nil
  for _, car in pairs(Seats.CarsByKey()) do
    local who = Seats.Driver(car)
    if who == "host" then mine = car elseif who == "friend" then his = car end
  end
  local start = FindFirstOf("BPChangeBiomStart_C")
  if not (mine and his and start:IsValid()) then return end
  local p, turn = start:K2_GetActorLocation(), { Pitch = 0, Yaw = 90, Roll = 0 } -- as the host's car stands there
  local to, trailer = { X = p.X, Y = p.Y + 1350, Z = p.Z + 15 }, Seats.Towed(his) -- cm: before the host's one, with room for a trailer between them
  his:SetPhysics(false); his:TeleportVehicle(to, turn)
  if trailer then trailer:SetPhysics(false); trailer:TeleportVehicle(his.Vehicle_Hitch:K2_GetComponentLocation(), turn) end
  trip = { class = Class(his), to = to, slot = api.Slot(), at = os.time() }
  api.P("convoy: " .. trip.class .. " of the friend comes along")
end

function M.Placed() -- host: the friend is there again
  local t = trip
  trip = nil
  if not t or t.slot ~= api.Slot() or os.time() - t.at > 600 then return end
  local best, far = nil, 30000 ^ 2 -- the host may have pushed it along while the friend was loading (run172), the garage is a kilometre away. Of two cars of one model the host may have woken up in the friend's one: then the other one is his
  for key, car in pairs(Seats.CarsByKey()) do
    local l = car:K2_GetActorLocation()
    local d = (l.X - t.to.X) ^ 2 + (l.Y - t.to.Y) ^ 2 + (l.Z - t.to.Z) ^ 2
    if Class(car) == t.class and not Seats.Driver(car) and d < far then best, far = key, d end
  end
  if best then api.Send("SEAT|" .. best) else api.P("convoy: the friend's car is not there") end
end

local function Tick()
  if api.NetRole() == "server" then
    -- the game removes every car in the tunnel that it does not count as found, also one with somebody in it. A second one of a model that it knows is never found by itself
    for _, car in pairs(Seats.CarsByKey()) do if Seats.Driver(car) and not car.Founded then car.Founded = true end end
    api.HookOnce("/Game/_MAPS/CONT_Level.CONT_Level_C:AddWorldLoopNumber", function() api.Safe("convoy.transfer", Transfer) end)
  end
  if not seat or api.NetRole() ~= "client" then return end
  local pc, hero, car = api.LocalPC(), api.LocalHero(), Seats.CarByKey(seat.key)
  if os.time() > seat.till or car and Seats.Driver(car) then seat = nil; return end
  if not (car and hero and api.Placed() and Seats.Settled()) or pc.Pawn:GetAddress() ~= hero:GetAddress() then return end
  seat = nil
  local on = hero:GetAttachParentActor()
  if on and on:IsValid() then return end -- he has sat down somewhere himself
  api.P("convoy: back at the wheel"); car:EnterToCar()
end

function M.Forget() seat = nil end
function M.Init(a)
  api, Seats = a, a.Seats
  api.On("SEAT", function(key) if api.NetRole() == "client" then seat = { key = key, till = os.time() + 60 } end end)
  api.GameLoop(1000, function() api.Safe("convoy.tick", Tick) end)
end

return M
