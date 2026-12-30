-- contact.lua (v0.12.0): two cars run into each other. Found in the contributed patches r4 and r5, solved another way here: no messages, and the cars stay in the game's collisions.
-- The copy of the other one's car is dragged along the net, always a little late: into the car of this PC, and the engine threw them up to 25 m high (run179).
-- So while two cars touch, or are about to, the copy is left to the physics of this PC. Both PCs work out the same hit. The net gets the copy back when there is room for it where the other PC has it.
local M = {}
local api, Seats
local Near = {} -- the cars of this PC and a copy of the other one's, close enough to look at every 50 ms
local Held = {} -- copies left to the physics: address -> pair, bodies = the copy and its trailer, seen = when they last touched, to and turn = where the other PC has it, far = for how long it is somewhere else there
local Gone = {} -- copies that had to follow one who has long driven off: address -> not held again before
local now = 0 -- counts Tick, 20 a second
local conn = nil -- friend: his connection to the host
local line, looked, quiet = {}, math.huge, 0 -- friend: the time of the last packet and since when it is that; when we looked; till when no word is taken
local His, half = {}, 0 -- the copies of the other one's car and trailer by address; half a ping in seconds

local function Alive(car) return car:IsValid() and not car.bActorIsBeingDestroyed end
local function Copy(car, role)
  role = role or api.NetRole()
  return role ~= "standalone" and (Seats.Driver(car) == "friend") == (role == "server")
end
local function Follow(h, on) -- v0.17.0: its trailer too, the net moves that one as well
  for _, body in ipairs(h.bodies) do if Alive(body) then body.SyncLocation, body.SyncRotation = on, on end end
end
local function Flat(a, b) return math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2) end

local function Gap(a, b, x, y, cm) -- cm from wall to wall, with b x and y further on: to the nearest point, from there back, and so on. Three looks took 15 of 80 slanting pairs for apart, sixteen take 1
  local p, gap, was = b:K2_GetActorLocation(), 0, math.huge
  p = { X = p.X + x, Y = p.Y + y, Z = p.Z }
  for i = 1, 16 do
    local at, back = {}, i % 2 == 0
    local dx, dy = back and x or 0, back and y or 0
    gap = (back and b or a).VehicleMesh:GetClosestPointOnCollision({ X = p.X - dx, Y = p.Y - dy, Z = p.Z }, at, FName("None"))
    if gap <= 0 then return gap == 0 and 0 or math.huge end -- below 0: it has no walls
    if i > 1 and gap < cm or i > 2 and was - gap < 0.1 then return gap end -- it only gets less, and here no more
    was = gap
    p = { X = at.X + dx, Y = at.Y + dy, Z = at.Z }
  end
  return gap
end
local function Closer(pair, cm, x, y)
  for _, a in ipairs(pair.own) do
    for _, b in ipairs(pair.copy) do
      if Alive(a) and Alive(b) and Gap(a, b, x, y, cm) < cm then return true end
    end
  end
  return false
end

local function Look()
  Near, His = {}, {}
  local role, cars, copies = api.NetRole(), {}, {}
  if role == "standalone" then return end
  for _, car in pairs(Seats.CarsByKey()) do table.insert(Copy(car, role) and copies or cars, car) end
  local pc = role == "client" and api.LocalPC() or api.RemotePCs()[1]
  conn = role == "client" and pc and pc.NetConnection or nil
  local his = pc and pc.PlayerState
  half = his and his:IsValid() and math.min(0.35, (his.Ping or 0) * 0.002) or 0 -- the game counts it in steps of 4 ms
  for _, copy in ipairs(copies) do
    local trailer = Seats.Towed(copy)
    His[copy:GetAddress()] = true
    if trailer then His[trailer:GetAddress()] = true end
  end
  for _, own in ipairs(cars) do
    for _, copy in ipairs(copies) do
      if Flat(own:K2_GetActorLocation(), copy:K2_GetActorLocation()) < 4000 then
        Near[#Near + 1] = { own = { own, Seats.Towed(own) }, copy = { copy, Seats.Towed(copy) } }
      end
    end
  end
end

local function Touching(pair)
  local own, copy = pair.own[1], pair.copy[1]
  local p, q, v, w = own:K2_GetActorLocation(), copy:K2_GetActorLocation(), own:GetVelocity(), copy:GetVelocity()
  local d = math.max(1, Flat(p, q))
  local soon = 30 + 0.25 * math.max(0, ((v.X - w.X) * (q.X - p.X) + (v.Y - w.Y) * (q.Y - p.Y)) / d) -- what they cover in the next quarter of a second
  return d < 1500 + soon and Closer(pair, soon, 0, 0)
end

local function InTheWay(own, from, to) -- would the net drag it through the car of this PC?
  local x, y, p = to.X - from.X, to.Y - from.Y, own:K2_GetActorLocation()
  local part = math.max(0, math.min(1, ((p.X - from.X) * x + (p.Y - from.Y) * y) / math.max(1, x * x + y * y)))
  return Flat(p, { X = from.X + x * part, Y = from.Y + y * part }) < 300
end

-- v0.17.0: the net shows the other one's car half a ping and NetTimeBehind late, 0.3 s: 8 to 11 m at 100 km/h, and each saw himself in front (first real game, 29.12.2026).
-- So the plugin is told the place where the car will be by then. Standing still nothing changes; when braking hard it is 0.4 m off for a moment
local function Ahead(car, s)
  if not His[car:GetAddress()] then return end -- the host's own cars pass here too
  local t, p, r, v = car.NetTimeBehind + half, s.Position, s.Rotation, s.Velocity
  local yaw, pitch = math.rad(r.Yaw), (r.Pitch + 180) % 360 - 180
  local road = (v.X * math.cos(yaw) + v.Y * math.sin(yaw)) * t * math.tan(math.rad(math.max(-30, math.min(30, pitch)))) -- how much the road goes up till then
  p.X, p.Y, p.Z = p.X + v.X * t, p.Y + v.Y * t, p.Z + math.max(road - 50, math.min(road + 50, v.Z * t)) -- in a fall it would be told a place under the ground
  r.Yaw = r.Yaw + s.AngularVelocity.Z * t
end

-- v0.17.0: words that the host's engine held back during a silence come first when the line is back, up to 1.5 s old. The plugin counts the time from the first one: the copy stayed
-- that late for good, or only its trailer did, and the hook threw both into the air (run270). The new ones come at the same moment, so what comes in the first 0.15 s is not taken.
-- Only the line itself can tell: about a car that stands nothing is said, and one that drove off with words left out went without the net from then on (B-94).
local function Listen()
  local now = os.clock()
  local last = conn and conn:IsValid() and conn.LastReceiveTime
  looked = now
  if not last or last ~= line.last then line = { last = last, at = now }
  elseif now - line.at > 0.4 then quiet = now + 0.25 end -- 0.1 s until the next look
end
local function Old()
  local now = os.clock()
  if now - looked > 0.5 then quiet = now + 0.15 end -- this PC itself stood still, what it missed comes at once
  return now < quiet
end

local function Told(h, state)
  local p, r = state.Position, state.Rotation
  h.to, h.turn = { X = p.X, Y = p.Y, Z = p.Z }, { Pitch = r.Pitch, Yaw = r.Yaw, Roll = r.Roll }
end

local function GiveBack(id, h)
  local car, rest = h.pair.copy[1], h.pair.copy[1].RestState
  if rest.Timestamp ~= 0 then Told(h, rest) end -- it stands there
  if Copy(car) then
    if not h.to then return end -- no news of it: nowhere to go
    local from, v = car:K2_GetActorLocation(), car:GetVelocity()
    h.far = Flat(from, h.to) > 500 + 0.4 * math.sqrt(v.X ^ 2 + v.Y ^ 2) and h.far + 1 or 0
    if now - h.seen <= 10 and h.far <= 20 or Alive(h.pair.own[1]) and Closer(h.pair, 50, h.to.X - from.X, h.to.Y - from.Y) then return end
    if h.far > 20 then Gone[id] = now + 20 end
    if Alive(h.pair.own[1]) and InTheWay(h.pair.own[1], from, h.to) then Seats.Put(car, h.pair.copy[2], h) end
  end
  Follow(h, true)
  Held[id] = nil
end

local function Calm(h) -- a full pedal jams one car into the other, and after some seconds the engine may shoot both off, up to 250 m high (run185s). No car leaves a hit faster than the faster one came
  if h.own ~= h.pair.own[1] then h.own, h.fast = h.pair.own[1], nil end -- it touches another car now
  local fast, none, cars = 0, FName("None"), { table.unpack(h.pair.own) }
  for _, car in ipairs(h.pair.copy) do cars[#cars + 1] = car end
  for _, car in ipairs(cars) do
    if Alive(car) then
      local v = car:GetVelocity()
      local speed = math.sqrt(v.X ^ 2 + v.Y ^ 2 + v.Z ^ 2)
      local k = math.min(1, ((h.fast or math.huge) + 150) / speed) -- a pedal or a fall adds 50 cm/s in a tick
      local up = 500 + 0.3 * k * math.sqrt(v.X ^ 2 + v.Y ^ 2) -- as much as a steep hill needs
      if k < 1 or v.Z > up then
        local parts = { car.VehicleMesh }
        for i = 1, #car.Wheels do parts[i + 1] = car.Wheels[i].WheelMesh end
        for _, part in ipairs(parts) do
          if part:IsSimulatingPhysics(none) then
            local w = part:GetPhysicsLinearVelocity(none)
            part:SetPhysicsLinearVelocity({ X = w.X * k, Y = w.Y * k, Z = math.min(w.Z * k, up) }, false, none)
          end
        end
      end
      fast = math.max(fast, k * speed)
    end
  end
  h.fast = fast
end

local function Tick()
  now = now + 1
  for _, pair in ipairs(Near) do
    local car = pair.copy[1]
    local id = car:GetAddress()
    if Alive(pair.own[1]) and Alive(car) and now > (Gone[id] or 0) and Touching(pair) then
      if not Held[id] then
        Held[id] = { far = 0, bodies = { car, pair.copy[2] } }
        Follow(Held[id], false)
      end
      Held[id].pair, Held[id].seen = pair, now
    end
  end
  for id, h in pairs(Held) do
    api.Safe("contact.calm", Calm, h)
    if Alive(h.pair.copy[1]) then GiveBack(id, h) else Follow(h, true); Held[id] = nil end
  end
end

function M.Forget() Near, Held, Gone, His, conn, line = {}, {}, {}, {}, nil, {} end -- the cars of the old world must not be touched after it is gone
function M.Init(a)
  api, Seats = a, require("seats")
  local NET, order = "/Script/VehicleSystemPlugin.VehicleSystemBase:", api.cfg.SameOrder ~= false
  api.Safe("contact.hook", RegisterHook, NET .. "Client_ReceiveNetState", function(self, state)
    local old = false
    api.Safe("contact.old", function()
      old = api.NetRole() == "client" and Old()
      if old then state:get().Timestamp = 0 end -- 0: empty
    end)
    if old then return end
    if order and api.NetRole() == "client" then api.Safe("contact.ahead", function() Ahead(self:get(), state:get()) end) end
    if next(Held) then
      api.Safe("contact.told", function()
        local h, s = Held[self:get():GetAddress()], state:get()
        if h then Told(h, s) end
      end)
    end
  end)
  if order then
    api.Safe("contact.hook", RegisterHook, NET .. "Server_ReceiveNetState", function(self, state)
      if api.NetRole() == "server" then api.Safe("contact.ahead", function() Ahead(self:get(), state:get()) end) end
    end)
  end
  api.GameLoop(500, function() api.Safe("contact.look", Look) end)
  api.GameLoop(100, function() api.Safe("contact.listen", Listen) end)
  api.GameLoop(50, function() if #Near > 0 or next(Held) then api.Safe("contact.tick", Tick) end end)
end
return M
