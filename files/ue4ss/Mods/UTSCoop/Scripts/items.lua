-- UTSCoop items (v0.8.0): both players have the same things around them.
-- The game creates all things with the world and keeps them in the save, and the friend gets the host's save. So both start
-- with the same ones, and only changes travel: taken, put down, moved, used up, new. The host's world is the real one:
-- nothing vanishes there unless the friend had it in his hands, and what he had stays there when he leaves.
local M = {}
local P, Safe, Send, NetRole, LocalPC, RemotePCs, LocalHero, Placed, Seats, cfg, HookOnce

local CLASS = "__ITEM_Parent_C"
local Items = {}    -- number -> thing. The number is kept in the thing itself, the game does not use that field
local Away = {}     -- number -> the other player has it, here it is hidden
local With = {}     -- host: { thing, slot, back }, what the friend has. Hidden, it goes with the host's hero
local Held = {}     -- number -> thing in the own hands
local Selling = {}  -- number -> price, lies on a shelf
local Bought = {}   -- number -> price, taken from a shelf by the own player
local Hot = {}      -- number -> the time until which every move is told at once
local Told = {}     -- number -> { place, condition }, what both PCs know
local Queue = {}    -- things still to be looked at in this round
local Gone = {}     -- number -> not found once
local Said = {}     -- number -> how often the host has told the friend who has it: "TAKE", "PUT", "NO"
local Wheel = {}    -- number -> it is a wheel. To ask every thing for its class each round takes too long
-- v0.20.0: things near a player are looked at in every pass, and what moves goes smoothly to its new place
local parts = require("parts")
local Near = {}     -- number -> it is near one of the two or has just moved; false: not any more, it still stands in Line
local Line = {}     -- their numbers, in the order in which they are looked at
local Glides = {}   -- number -> { from, to, n, body }, on its way to where the other PC has it
local Pinned = {}   -- friend: number -> { collision, physics } from before it was held in its place
local Ours = {}     -- host: number -> the turn until which he is the one who moves it
local own, me, him = nil, nil, nil -- the own hero, where he and the other one are
local put = nil     -- { number, time }: what he has put down or drags
local lifted, drags = "", nil -- v0.21.0: number of what the other one drags, here it hangs where he holds it; what he has been told of the own one
local LetGoAt = {} -- v0.21.0: number -> the turn in which the other one has let go of it
local turn, round, role = 0, 0, nil
local his, mine = "", nil -- number of what the other one holds in his hand (v0.11.0); what he has been told of the own hand
local count, ready, asked, world, calm = 0, false, false, nil, 0

-- ---------- helpers ----------
local function V(x, y, z) return { X = x, Y = y, Z = z } end
local function Alive(i) return i and i:IsValid() and not i.bActorIsBeingDestroyed end
local function No(i) return i.ObjectId:ToString():match("^[hf]%d+$") end
local function Class(i) return i:GetClass():GetFullName():match("%S+$") end
local function Parent(i) local p = i:GetAttachParentActor(); return p and p:IsValid() and p or nil end
local function IsPart(i) return Parent(i) and not i.InHand and i.NowAttachedToSocket:ToString() ~= "None" end -- not just riding in the bed
local function Same(a, b) return a:GetAddress() == b:GetAddress() end
local function Place(i, l)
  local l, r = l or i:K2_GetActorLocation(), i:K2_GetActorRotation()
  return string.format("%.0f,%.0f,%.0f,%.0f,%.0f,%.0f", l.X, l.Y, l.Z, r.Pitch, r.Yaw, r.Roll)
end
local function Numbers(s) local t = {}; for n in s:gmatch("[^,]+") do t[#t + 1] = tonumber(n) end; return t end
local function Far(a, b) -- squared, cm
  a, b = Numbers(a), Numbers(b)
  return (a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2
end
local function IsWheel(i) return Class(i):find("WheelBody", 1, true) ~= nil end -- the only kind of thing that carries another one
local function At(place) local x, y, z = place:match("^([^,]+),([^,]+),([^,]+)"); return V(tonumber(x), tonumber(y), tonumber(z)) end
local function Spot(a) local l = a:K2_GetActorLocation(); return V(l.X, l.Y, l.Z) end
local function Apart(a, b) return (a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2 end -- squared, cm
local function Condition(i, wheel)
  if wheel == nil then wheel = IsWheel(i) end
  local t = {}
  i.Parameters_Current:ForEach(function(k, v)
    local name, value = k:get():ToString(), math.floor(v:get())
    if name == "FireTime" then -- a flare, 20 steps a second, 2000 is an unused one. Told in hundreds, rounded up: rounded down, both would drive each other to the end
      if value < 2000 then value = math.min(math.ceil(value / 100) * 100, 1999) end
      if i.IsProcess then
        t[#t + 1] = "Burns=1"
        if not i.PAR_FlareSmokeSmall.bIsActive then i.PAR_FlareSmokeSmall:Activate(true) end -- lit far away the engine leaves the smoke out for ever
      end
    end
    t[#t + 1] = name .. "=" .. value
  end)
  local hue = Seats.Hue(i) -- v0.11.0
  if hue then t[#t + 1] = "Hue=" .. hue end
  table.sort(t)
  return table.concat(t, "/") .. (wheel and Seats.What(i):match("%+.*") or "")
end
local function SetHue(i, want)
  local hue = want:match("Hue=(%d+)")
  if hue and hue ~= Seats.Hue(i) then Seats.Hue(i, hue) end
end
local function SetCondition(i, want)
  if want == Condition(i) then return end
  SetHue(i, want)
  if want:find("Burns=1", 1, true) and not i.IsProcess and not want:find("FireTime=0", 1, true) then -- v0.11.0
    i:SetParameterCurrent("FireTime", 2000, false, 0); i:DoUseFromHandToHero() -- the game lights only an unused one
    i.PostProcess:SetVisibility(false, false) -- the glare on the screen is for the one who holds it
  end
  for k, v in want:gmatch("([^=/]+)=(%-?%d+)") do if k ~= "Burns" and k ~= "Hue" then i:SetParameterCurrent(k, tonumber(v), false, 0) end end
  if NetRole() == "client" and IsWheel(i) then Seats.WithHostHands(function() Seats.Dress(i, want) end) end
end
-- News is on its way for a while. The friend says with every "TAKE" how much he has heard about the thing. If the host has said
-- more since, he reached for something that was not there any more: the host says "NO" and where it really is.
local function Heard(no, count) if NetRole() == "client" then Said[no] = tonumber(count) or (Said[no] or 0) + 1 end end
local function Tell(head, no, rest)
  if NetRole() == "server" then Said[no] = (Said[no] or 0) + 1 end
  Send(head .. "|" .. no .. (rest and "|" .. rest or ""))
end
local function TellPut(no, speed)
  Told[no] = { Place(Items[no]), Condition(Items[no]) }
  Hot[no], put = os.time() + 3, { no, os.time() + 3 }
  Pinned[no] = nil
  Tell("PUT", no, Told[no][1] .. "|" .. (speed or "0,0,0") .. "|" .. Told[no][2])
end
local function SendAll(head, all) -- as many in one message as the line carries
  local some, size = {}, 0
  for _, one in ipairs(all) do
    if size + #one > 700 then Send(head .. table.concat(some, ";")); some, size = {}, 0 end
    some[#some + 1] = one; size = size + #one + 1
  end
  if #some > 0 then Send(head .. table.concat(some, ";")) end
end

-- ---------- one thing ----------
local function Solid(i, on)
  i:SetActorHiddenInGame(not on)
  i.StaticMesh:SetCollisionEnabled(on and 3 or 0)
  i.StaticMesh:SetSimulatePhysics(on)
  for _, part in pairs(Seats.Parts(i)) do -- the tire on a wheel
    part:SetActorHiddenInGame(not on)
    part.StaticMesh:SetCollisionEnabled(on and 1 or 0)
  end
end
local function Move(i, place)
  local t = type(place) == "table" and place or Numbers(place)
  i:K2_SetActorLocationAndRotation(V(t[1], t[2], t[3]), { Pitch = t[4], Yaw = t[5], Roll = t[6] }, false, {}, true)
end
local function Hold(i) i.StaticMesh:SetSimulatePhysics(false); i.StaticMesh:SetCollisionEnabled(1) end -- where it is, as the game holds things in the bed of a car
local cars = {} -- where they stood in that turn
local function ByCar(at, reach) -- also by a trailer
  if cars.turn ~= turn then
    cars = { turn = turn }
    for _, class in ipairs({ "Vehicle_DemoBase_C", "Vehicle_Demo_TrailerBase_C" }) do
      for _, car in ipairs(FindAllOf(class) or {}) do if car:IsValid() then cars[#cars + 1] = Spot(car) end end
    end
  end
  for _, l in ipairs(cars) do if Apart(l, at) < reach ^ 2 then return true end end
  return false
end
local function Dragged(i) local g = Alive(own) and own.GrabbedItem; return Alive(g) and Same(g, i) end -- he drags it at this moment
-- v0.21.0: when somebody sits down at the wheel, the game fastens all that is over the bed, also what one of the two holds there: it drove off out of his hand
local function OutOfBed(i)
  if not Parent(i) or i.InHand or Away[No(i)] or i.NowAttachedToSocket:ToString() ~= "None" then return false end
  i:K2_DetachFromActor(1, 1, 1)
  return true
end
local function Free(no, body) -- on its place: as it was before, what came with the world has no physics
  local mesh = Items[no].StaticMesh
  if Pinned[no] then Hold(Items[no]) else mesh:SetCollisionEnabled(body[1]); mesh:SetSimulatePhysics(body[2]) end
end
local function GlideTick()
  for no, g in pairs(Glides) do
    local i = Items[no]
    if not Alive(i) or i.IsSelling or Parent(i) or Dragged(i) then Glides[no] = nil -- somebody has it now, or a car
    else
      g.n = g.n + 1
      local now = {}
      for k = 1, 6 do
        local way = g.to[k] - g.from[k]
        if k > 3 then way = (way + 180) % 360 - 180 end -- turns the shorter way
        now[k] = g.from[k] + way * g.n / 8
      end
      Move(i, g.n == 8 and g.to or now)
      if g.n == 8 then Glides[no] = nil; Free(no, g.body) end
    end
  end
end
local glide = parts.New("things glide", GlideTick, function()
  local all = Glides
  Glides = {}
  for no, g in pairs(all) do if Alive(Items[no]) then Move(Items[no], g.to); Free(no, g.body) end end
end)
local function Glide(no, place, hold) -- up to 3 m in 8 passes, 0.4 to 0.5 s in the game, further at once. hold: it must not come off again
  local i, g = Items[no], Glides[no]
  if Dragged(i) then return end -- without physics it would no longer follow his hand
  Glides[no] = nil
  glide.Run(function()
    local l, mesh = i:K2_GetActorLocation(), i.StaticMesh
    local body = g and g.body or Pinned[no] or { mesh:GetCollisionEnabled(), mesh:IsSimulatingPhysics(FName("None")) }
    Pinned[no] = (hold or no == lifted or Pinned[no] and ByCar(At(place), 600)) and body or nil
    local far = Apart(l, At(place))
    if far > 5 ^ 2 and far <= 300 ^ 2 then
      Hold(i)
      Glides[no] = { from = Numbers(Place(i, l)), to = Numbers(place), n = 0, body = body }
    else Move(i, place); Free(no, body) end
  end)
  if glide.off then Move(i, place); if hold then Hold(i) end end
end
local function OnDrag(no) -- he has taken hold of it; "": he has let go
  local was, body = lifted, Pinned[lifted]
  lifted = no
  if no == was then return end
  LetGoAt[was] = turn
  if not body then return end
  Pinned[was] = nil
  if Alive(Items[was]) and not Parent(Items[was]) then Free(was, body) end
end
local function OutOfHand(i, hero) -- lets it go without throwing
  hero = hero or LocalHero()
  for slot = 1, hero and #hero.ItemsInHand or 0 do
    local x, chosen = hero.ItemsInHand[slot], hero.ItemInHandIndex
    if x and x:IsValid() and Same(x, i) then
      hero.ItemInHandIndex = slot - 1 -- the game empties the chosen slot
      i:DetachFromHand(false)
      hero.ItemInHandIndex = chosen; hero:SwitchItemInHand() -- it shows another one meanwhile
      return
    end
  end
end
local function OffShelf(i)
  if not i.IsSelling then return end
  i.IsSelling = false
  local shelf = i.MyShopper
  if shelf and shelf:IsValid() then shelf:PriceTagVisibility() end
end
local function OnShelf(i) -- when the game loads a save, a shelf may miss its thing: the friend would get it for nothing
  if i.IsSelling then return end
  local at, shelf, near = i:K2_GetActorLocation(), nil, 150 ^ 2
  for _, s in ipairs(FindAllOf("BP_ItemShopper_C") or {}) do
    if s:IsValid() and not (Alive(s.MyItem) and s.MyItem.IsSelling) then
      local l = s:K2_GetActorLocation()
      local far = (l.X - at.X) ^ 2 + (l.Y - at.Y) ^ 2 + (l.Z - at.Z) ^ 2
      if far < near then shelf, near = s, far end
    end
  end
  i.StaticMesh:SetSimulatePhysics(false)
  i.IsSelling = true
  if not shelf then return end
  i.MyShopper = shelf; shelf.MyItem = i
  shelf:SetPrice()
  shelf.meshPrice:SetVisibility(true, true); shelf.Plane:SetVisibility(false, false) -- the sign "sold out"
end
-- The game throws away what lies around when the host dies or drives into a new biome, and saves the rest. Only what hangs on
-- somebody or something stays. So what the friend has hangs on the host's hero, and comes home with him.
local function Riding() -- the car the host sits in
  local hero = LocalHero()
  if not hero then return end
  local car = hero.ImInCar
  return car and car:IsValid() and car or Parent(hero)
end
local function Hang(it)
  local hero, car = LocalHero(), Riding()
  if not hero then return end
  local at
  if car and car.ItemsLocker and car.ItemsLocker:IsValid() then
    local l = car.ItemsLocker:K2_GetComponentLocation()
    at = V(l.X, l.Y, l.Z + 40 + 40 * it.slot) -- over the bed: loaded from a save it must not be in the cabin
  else
    local l, turn = hero:K2_GetActorLocation(), it.slot * math.pi * 2 / 5
    at = V(l.X + 70 * math.cos(turn), l.Y + 70 * math.sin(turn), l.Z) -- five hands, five places around him
  end
  it.thing:K2_DetachFromActor(1, 1, 1)
  it.thing:K2_SetActorLocation(at, false, {}, true)
  it.thing:K2_AttachToActor(hero, FName("None"), 1, 1, 1, false)
end
local function TakeOver(i) -- host: the friend has it now
  local used = {}
  for _, it in ipairs(With) do used[it.slot] = true end
  local slot = 0
  while used[slot] do slot = slot + 1 end
  With[#With + 1] = { thing = i, slot = slot }
  Hang(With[#With])
end
local function LetGo(i)
  if NetRole() ~= "server" then return end
  for k, it in ipairs(With) do if Same(it.thing, i) then table.remove(With, k); break end end
  i:K2_DetachFromActor(1, 1, 1)
end
local function GiveAway(no) -- the other player has it now
  local i = Items[no]
  OffShelf(i)
  if i.InHand then OutOfHand(i) end
  Solid(i, false)
  if NetRole() == "server" and not Away[no] then TakeOver(i) end
  Away[no], Held[no], Hot[no], Selling[no], Glides[no], Pinned[no] = true, nil, nil, nil, nil, nil
end
local function Create(class, place, condition)
  local kind = StaticFindObject(class)
  if not kind:IsValid() then LoadAsset(class:match("^[^.]+")); kind = StaticFindObject(class) end
  if not kind:IsValid() then P("items: no such thing here: " .. class); return end
  local t, game = Numbers(place), StaticFindObject("/Script/Engine.Default__GameplayStatics")
  local at = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = V(t[1], t[2], t[3]), Scale3D = V(1, 1, 1) }
  local i = game:BeginDeferredActorSpawnFromClass(LocalPC(), kind, at, 1, nil)
  game:FinishSpawningActor(i, at)
  Move(i, place); SetCondition(i, condition)
  return i
end
local function ShelfPrice(i) -- only as long as it lies there: afterwards the game names what a trader would pay
  if not i.IsSelling then return end
  local out = {}
  i:CalculateSellPrice(out)
  return out.Price
end
local function Register(i, no) i.ObjectId = no; Wheel[no] = IsWheel(i); Items[no] = i; Told[no] = { Place(i), Condition(i) }; Selling[no] = ShelfPrice(i) end
local function NewNo() count = count + 1; return (NetRole() == "server" and "h" or "f") .. count end
local function Forget()
  Items, Away, Held, Selling, Bought, Hot, Told, Queue, Gone, Said, Wheel = {}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {}
  Pinned = {}
  count, ready, asked, calm = 0, false, false, 0
  his, mine, drags = "", nil, nil -- the numbers will be new ones
end
local function Drop(no) Items[no], Away[no], Held[no], Selling[no], Bought[no], Hot[no], Told[no], Gone[no], Said[no], Wheel[no] = nil, nil, nil, nil, nil, nil, nil, nil, nil, nil end

-- ---------- parts of a car ----------
-- A part on a car or a tire on a wheel has no number, seats.lua takes care of it. The friend takes one off: the host takes
-- off the same one. A place is "socEngine", "WheelFL" or, for the tire on that wheel, "WheelFL>socTire".
local OnCar = {} -- client: car or wheel -> { place -> class }, as it was a moment ago
local function AllParts(on)
  local out = Seats.Parts(on)
  local wheels = {}
  for place, part in pairs(out) do if IsWheel(part) then wheels[place] = part end end
  for place, wheel in pairs(wheels) do for sub, tire in pairs(Seats.Parts(wheel)) do out[place .. ">" .. sub] = tire end end
  return out
end
local function Carriers() -- key of a car or number of a wheel that lies somewhere -> it
  local out = Seats.CarsByKey()
  for no, i in pairs(Items) do if Alive(i) and IsWheel(i) then out[no] = i end end
  return out
end
local function RememberParts()
  OnCar = {}
  local hero = LocalHero()
  if not hero then return end
  local me = hero:K2_GetActorLocation()
  for key, on in pairs(Carriers()) do
    local l = on:K2_GetActorLocation()
    if (l.X - me.X) ^ 2 + (l.Y - me.Y) ^ 2 < 1500 ^ 2 then -- he takes nothing off a car far away, and a look at all of them costs a frame
      OnCar[key] = {}
      for place, part in pairs(AllParts(on)) do OnCar[key][place] = Class(part) end
    end
  end
end
local function TakenOff(i) -- a thing without a number in the friend's hands: where was it?
  if NetRole() ~= "client" then return end
  local on, class = Carriers(), Class(i)
  for key, places in pairs(OnCar) do
    local now = on[key] and AllParts(on[key]) or {}
    for place, was in pairs(places) do
      if was == class and not now[place] then places[place] = nil; return key .. "|" .. place end
    end
  end
end
local function PutOn(i) -- the friend has put it on a car or a wheel
  for key, on in pairs(Carriers()) do
    for place, part in pairs(AllParts(on)) do if Same(part, i) then return key .. "|" .. place end end
  end
end

local function Introduce(i, inHand)
  local no = NewNo()
  Register(i, no)
  Send("NEW|" .. no .. "|" .. Class(i) .. "|" .. Told[no][1] .. "|" .. (inHand and 1 or 0) .. "|" .. Told[no][2])
  if not inHand then Hot[no] = os.time() + 3 end -- a drink drops out of the machine
  return no
end

-- ---------- vending machines ----------
-- The machine gives a random thing on the PC where the button was pressed, the other one gets a copy of it.
local Stock = {} -- place of the machine -> how many are left, as both PCs know
local function Machines()
  local out = {}
  for _, m in ipairs(FindAllOf("BP_Vending_C") or {}) do
    if m:IsValid() then local l = m:K2_GetActorLocation(); out[string.format("%.0f,%.0f", l.X, l.Y)] = m end
  end
  return out
end
local function FromMachine(i) -- the friend's own copy of a thing that falls off a car must not become a new one at the host's
  for _, m in pairs(Machines()) do if Alive(m.SpawnedItem) and Same(m.SpawnedItem, i) then return true end end
end
local function Left(m)
  local n
  m.ParametersCurrent:ForEach(function(k, v) if k:get():ToString() == "Count" then n = v:get() end end)
  return n
end
local function StockTick()
  for at, m in pairs(Machines()) do
    local n, i = Left(m), m.SpawnedItem
    if n and Stock[at] and n < Stock[at] then Send("STOCK|" .. at .. "|" .. Stock[at] - n) end
    Stock[at] = n
    if Alive(i) and not No(i) and not i.InHand and not Parent(i) then Introduce(i, false) end -- at once: he may press again
  end
end
local function OnStock(rest)
  local at, sold = rest:match("^([^|]+)|(%d+)$")
  local m = at and Machines()[at]
  local n = m and Left(m)
  if not n then return end
  n = math.max(0, n - tonumber(sold))
  Stock[at] = Stock[at] and math.max(0, Stock[at] - tonumber(sold))
  m.ParametersCurrent:ForEach(function(k, v) if k:get():ToString() == "Count" then v:set(n) end end)
end

-- ---------- what the own player does ----------
local function InHands()
  local now, hero = {}, LocalHero()
  for slot = 1, hero and #hero.ItemsInHand or 0 do
    local i = hero.ItemsInHand[slot]
    if Alive(i) then now[#now + 1] = i end
  end
  return now, hero
end
local function HandsTick()
  local now, hero = InHands()
  local held = {}
  own, me = hero, hero and Spot(hero)
  for _, i in ipairs(now) do
    local no = No(i)
    if not no then
      local from = TakenOff(i)
      if from then no = NewNo(); Register(i, no); Send("OFF|" .. no .. "|" .. from .. "|" .. Class(i))
      elseif NetRole() == "server" or FromMachine(i) then no = Introduce(i, true) end -- of unknown origin: the host may have it still
    elseif not Held[no] then
      Bought[no], Selling[no] = Selling[no], nil
      Tell("TAKE", no, NetRole() == "client" and tostring(Said[no] or 0))
    end
    if no then
      held[no] = i
      local condition = Held[no] and Condition(i)
      if condition and condition ~= Told[no][2] then Told[no][2] = condition; Send("STATE|" .. no .. "|" .. condition) end
    end
  end
  for no, i in pairs(Held) do
    if not held[no] and Items[no] then
      if not Alive(i) then Drop(no); Send("GONE|" .. no)
      elseif Parent(i) and i.NowAttachedToSocket:ToString() ~= "None" and (NetRole() == "server" or PutOn(i)) then -- a part now
        Send(NetRole() == "server" and "GONE|" .. no or "FITS|" .. no .. "|" .. PutOn(i))
        i.ObjectId = ""; Drop(no)
      else
        local v = i:GetVelocity()
        TellPut(no, string.format("%.0f,%.0f,%.0f", v.X, v.Y, v.Z))
      end
    end
  end
  Held = held
  local grabbed = hero and hero.GrabbedItem
  if Alive(grabbed) and No(grabbed) then
    local no = No(grabbed)
    Hot[no], put, Pinned[no] = os.time() + 3, { no, os.time() + 3 }, nil
    if grabbed.StaticMesh:GetCollisionEnabled() == 1 and grabbed.NowAttachedToSocket:ToString() == "None" then -- it was held, see Look, or a car has just fastened it
      OutOfBed(grabbed)
      grabbed.StaticMesh:SetCollisionEnabled(3); grabbed.StaticMesh:SetSimulatePhysics(true)
      -- v0.21.0: with that the engine makes its body anew, and the hand of the game goes on holding the old one: it fell and did not follow. So the hand takes it once more, as the game does it
      local hand = hero.PhysicsHandleGrab
      if hand and hand:IsValid() then hand:GrabComponentAtLocationWithRotation(grabbed.StaticMesh, FName("None"), grabbed:K2_GetActorLocation(), { Pitch = 0, Yaw = hero:K2_GetActorRotation().Yaw, Roll = 0 }) end
    end
  end
  local no = Alive(grabbed) and No(grabbed) or ""
  if no ~= drags then drags = no; Send("DRAG|" .. no) end
end

-- ---------- things in the bed ----------
-- The game fastens them when somebody sits down at the wheel, but only on his PC. The same has to happen on the other one.
local Fastened = {} -- cars where that was done here for the other player
-- v0.12.0: the game fastens the things in the bed once, when somebody sits down at the wheel. What was laid in afterwards hung in the air at the friend, fell off a trailer
-- on the way, and held it (run168). The host fastens it too, and tells the friend where in the bed each one lies
local InBed = {} -- host: number -> told that it is fastened
local function Loose(car) -- what lies in the bed or on the trailer and is not fastened
  local out, class = {}, StaticFindObject("/Game/_ITEMS/__ITEM_Parent.__ITEM_Parent_C")
  local trailer = car.MyTrailer and car.MyTrailer:IsValid() and car.MyTrailer
  for _, box in ipairs({ car.ItemsLocker or false, trailer and trailer.boxItemsLocker }) do
    local there = {}
    if box and box:IsValid() then box:GetOverlappingActors(there, class) end
    for _, e in ipairs(there) do
      local i = e:get()
      if Alive(i) and No(i) and not Away[No(i)] and not Parent(i) and not i.InHand and not i.IsSelling and not Dragged(i) and No(i) ~= lifted then out[#out + 1] = i end
    end
  end
  return out
end
local function Late(car) -- one of them lies still
  local speed = car:GetVelocity()
  for _, i in ipairs(Loose(car)) do
    local v = i:GetVelocity()
    local since = turn - (LetGoAt[No(i)] or turn) -- v0.21.0: what the friend has just laid in stayed Hot for 10 s, a host who drove off before that lost it on the road
    if (not Hot[No(i)] or since > 6 and since < 40) and (v.X - speed.X) ^ 2 + (v.Y - speed.Y) ^ 2 + (v.Z - speed.Z) ^ 2 < 30 ^ 2 then return true end
  end
  return false
end
-- v0.17.0: with every wheel or tire that is changed, also one that bursts on the way, the game fastens the load and lets it go 0.2 s later, unless the player of this PC sits in that car.
-- The copy of a car that stands is pinned to its place by the net but its body never rests: what is let go rides along the bed as on a belt, the upper things jump out (first real game, 29.12.2026)
local UNLOCK = "/Game/VehicleSystem/DemoAssets/Vehicle_DemoBase.Vehicle_DemoBase_C:UnlockTrunkItems"
local function OnUnlock(self) -- the game has just let go, nothing has moved yet
  local car, role = self:get(), NetRole()
  local his = Items[lifted]
  if Pinned[lifted] and Alive(his) and not Parent(his) then Hold(his) end -- v0.21.0: the car still has it in its list and has just made it solid, it fell here out of the other one's hand
  local who = role ~= "standalone" and Seats.Driver(car)
  if who and who ~= (role == "server" and "host" or "friend") then car:LockTrunkItems() -- the other one is on the way with it
  elseif role == "client" and not who then
    local v = car:GetVelocity()
    if v.X ^ 2 + v.Y ^ 2 < 100 ^ 2 then for _, i in ipairs(Loose(car)) do Hold(i); Pinned[No(i)] = { 3, true } end end
  end
end
local function BedTick()
  local server, on = NetRole() == "server", cfg.FriendTrailer ~= false
  HookOnce(UNLOCK, function(self) Safe("items.unlock", OnUnlock, self) end)
  local other, told, news = server and "friend" or "host", {}, {}
  for key, car in pairs(Seats.CarsByKey()) do
    local who, new = Seats.Driver(car), Seats.NewTrailer(car)
    if server and on and who and Late(car) then new = true end
    if who == other then
      -- v0.21.0: also if something is fastened already, as after loading. What had been laid in since then waited for Late, and he drove off without it (run325)
      if new or not Fastened[key] or #car.LockedItems == 0 then car:LockTrunkItems(); Fastened[key] = true end
      Fastened[key] = Fastened[key] or on
    else
      if new and who then car:LockTrunkItems() end
      local v = on and Fastened[key] and not who and car:GetVelocity()
      if not (v and v.X ^ 2 + v.Y ^ 2 > 100 ^ 2) then -- the driver's game is gone, but the car still rolls: when it braked, everything flew out of the bed (run169)
        if Fastened[key] and not who then car:UnlockTrunkItems() end
        Fastened[key] = nil
      end
    end
    for n = 1, server and on and who and #car.LockedItems or 0 do
      local i = car.LockedItems[n]
      local no, to = Alive(i) and No(i), Alive(i) and Parent(i)
      if no and to and not i.InHand then
        told[no] = true
        local l, r = i.RootComponent.RelativeLocation, i.RootComponent.RelativeRotation
        if not InBed[no] then news[#news + 1] = string.format("%s|%s|%s|%.1f,%.1f,%.1f,%.1f,%.1f,%.1f", no, key, Same(to, car) and "car" or "trailer", l.X, l.Y, l.Z, r.Pitch, r.Yaw, r.Roll) end
      end
    end
  end
  InBed = told
  SendAll("BED|", news)
end
local function OnBed(rest)
  local cars = {}
  for no, key, on, place in rest:gmatch("([^|;]+)|([^|;]+)|([^|;]+)|([^|;]+)") do
    local i, car = Items[no], Seats.CarByKey(key)
    if car and Seats.NewTrailer(car) then cars[key] = car end -- he has just come in: this can be here before the first look at the car
    local to = car and (on == "car" and car or car.MyTrailer)
    if NetRole() == "client" and ready and Alive(i) and not Held[no] and not Away[no] and not i.InHand and to and to:IsValid() then
      local t = Numbers(place)
      i.StaticMesh:SetSimulatePhysics(false)
      i:K2_AttachToActor(to, FName("None"), 1, 1, 1, false)
      i:K2_SetActorRelativeLocation(V(t[1], t[2], t[3]), false, {}, true)
      i:K2_SetActorRelativeRotation({ Pitch = t[4], Yaw = t[5], Roll = t[6] }, false, {}, true)
      cars[key] = car
    end
  end
  for key, car in pairs(cars) do car:LockTrunkItems(); Fastened[key] = true end
end

-- ---------- the round ----------
local moves, ours = {}, {} -- ours: moved by the host himself, his word counts whatever the friend does with it
local function Word(no) return no .. "|" .. Told[no][1] .. "|" .. Told[no][2] end
local function Watch(no)
  if Near[no] == nil then Line[#Line + 1] = no end
  Near[no] = true
end
local function ByMe(l, from) -- a hero walks through things (measured in the game): only what he has just put down or drags pushes another one
  local i = put and os.time() <= put[2] and Items[put[1]]
  local at = Alive(i) and i:K2_GetActorLocation()
  return at and math.min(Apart(l, at), Apart(At(from), at)) < 100 ^ 2
end
-- The friend moves things for both too, but not by a car: his copy of it stands an inch lower and pushes them about by itself
local function Pushed(l, from) return ByMe(l, from) and not ByCar(l, 400) and not ByCar(At(from), 400) end
local function Look(i, soon, at) -- at: where it is, NearTick has asked already. Has it moved or changed since both PCs knew it?
  local no = No(i)
  if not no or Held[no] or Glides[no] or i.InHand or i.IsSelling or not Told[no] then return end
  if Away[no] then -- it was in the bed when he took it: after the ride the game makes it solid again
    if i.StaticMesh:GetCollisionEnabled() ~= 0 then Solid(i, false) end
    return
  end
  if Near[no] then Near[no] = false end -- until it proves to be near
  local client = role == "client"
  if Parent(i) then -- rides in the bed; the host says afterwards where it is
    Told[no] = client and { nil, Condition(i, Wheel[no]) } or { "0,0,0,0,0,0", "" }
    return
  end
  -- the game shows only the chosen thing in the hands, and dropped in the middle of a change it stays invisible for ever
  if i.bHidden then Solid(i, true); P("items: " .. no .. " lay there invisible, shown") end
  local l, was = at or i:K2_GetActorLocation(), Told[no]
  if me and Apart(l, me) < 2500 ^ 2 or him and Apart(l, him) < 2500 ^ 2 then Watch(no) end
  if not was[1] then was[1] = Place(i); return end -- it has just come off the bed, the host will say where it is
  local far = Apart(l, At(was[1]))
  if far > (client and 30 or 5) ^ 2 then Watch(no) end
  local condition = (soon or not at and (Near[no] or round % 4 == 0)) and Condition(i, Wheel[no]) or was[2] -- the dearest part of a look, and far from both nobody pours from it
  if client and not soon and far > 30 ^ 2 and Pushed(l, was[1]) then Hot[no] = os.time() + 3 end
  if client and not Hot[no] then
    if far <= 30 ^ 2 then was.since = nil
    else -- moved here only: back to where the host has it, unless his word about it comes within a second
      was.since = was.since or turn
      if turn - was.since >= 4 then
        was.since, was.back = nil, (was.back or 0) + 1
        local to = At(was[1])
        local fell = Apart(V(l.X, l.Y, to.Z), to) < 30 ^ 2 -- straight down: the host holds it still in the air
        Glide(no, was[1], fell or was.back > 1 or ByCar(l, 600) or ByCar(At(was[1]), 600)) -- a car that stands an inch lower here would throw it out again and again
      end
    end
    if condition ~= was[2] then was[2] = condition; Send("STATE|" .. no .. "|" .. condition) end -- he has poured from it
    return
  end
  if far > 5 ^ 2 or condition ~= was[2] then
    Told[no] = { Place(i, l), condition }
    if not client and far > 5 ^ 2 and ByMe(l, was[1]) then Ours[no] = turn + 4 end
    local out = not client and turn < (Ours[no] or 0) and ours or moves
    out[#out + 1] = Word(no)
  end
end
local function NearTick() -- only where they are, that is cheap. Not more than 16: so all this costs no more than before v0.20.0
  local moving = {}
  for _ = 1, math.min(#Line, 16) do
    local no = table.remove(Line, 1)
    local i, told = Items[no], Told[no]
    if not Near[no] or not Alive(i) then Near[no] = nil
    else
      local at = not (Hot[no] or Glides[no] or Held[no] or Away[no]) and told and told[1] and i:K2_GetActorLocation()
      if at and Apart(at, At(told[1])) > (role == "client" and 30 or 5) ^ 2 then Look(i, false, at); moving[#moving + 1] = no else Line[#Line + 1] = no end
    end
  end
  for _, no in ipairs(moving) do table.insert(Line, 1, no) end -- first again in the next pass
end
local function RoundTick()
  for no, till in pairs(Hot) do
    local i = Items[no]
    if os.time() > till or not Alive(i) then
      Hot[no] = nil
      if Alive(i) and not Away[no] and not Held[no] and not Parent(i) then -- the last word, whatever was said meanwhile. To the friend's the host answers with his own
        Told[no] = { Place(i), Condition(i) }
        moves[#moves + 1] = no .. "|" .. Told[no][1] .. "|" .. Told[no][2]
      end
    else Look(i, true) end
  end
  NearTick()
  if #Queue == 0 then
    round = round + 1
    for no, i in pairs(Items) do -- used up or taken apart without going through the hands
      if Alive(i) then Gone[no] = nil
      elseif Gone[no] then Drop(no); Send("GONE|" .. no)
      else Gone[no] = true end
    end
    for _, i in ipairs(FindAllOf(CLASS) or {}) do Queue[#Queue + 1] = i end
  else for _ = 1, 15 do -- a few at a time, a look at all of them would cost a frame
    local i = table.remove(Queue)
    if not i then break end
    if Alive(i) then
      if No(i) then Look(i)
      elseif not Parent(i) and not i.InHand and (NetRole() == "server" or FromMachine(i)) then Introduce(i, false) end
    end
  end end
  SendAll("MOVE|", moves); SendAll("MINE|", ours); moves, ours = {}, {}
end
local rode = false
local function WithTick() -- host: the friend's things sit on him; the friend is gone: they are laid down as soon as he stands on his feet
  if #With == 0 then return end
  local car, gone = Riding() ~= nil, #RemotePCs() == 0
  for k = #With, 1, -1 do
    local it = With[k]
    local i = it.thing
    if not Alive(i) then table.remove(With, k)
    elseif (gone or it.back) and not car then
      Hang(it); LetGo(i); Solid(i, true)
      local no = No(i)
      P("items: " .. (no or "?") .. " was the friend's, it lies by the host now")
      if no and Away[no] then
        Away[no] = nil
        TellPut(no)
      end
    elseif car ~= rode or not Parent(i) then Solid(i, false); Hang(it) end -- the game may have torn it off: getting out, it sets free what was in the bed
  end
  rode = car
end

-- ---------- what the other player holds (v0.11.0) ----------
-- The thing itself stays hidden and hangs on the host's hero, see Hang. In the hand of the figure is only its picture, so the
-- lists of things know nothing of it and no save can get it.
local Pos = require("pose")
local HAND = { 0.3270, -0.6381, 0.1463, 0.6815 } -- how the bone "hand_r" of the figure is turned while the arm hangs, 82 cm above the ground (measured in the game)
local Pictures = {}       -- the first one is the thing, the next one the tire on a wheel
local shown = ""          -- what they show, and on which bones
local lit                 -- a burning flare is no picture: the flare itself is in the hand, with its light, smoke and sound
local function PutAway()
  if not Alive(lit) then lit = nil; return end
  lit:K2_DetachFromActor(1, 1, 1)
  lit:SetActorHiddenInGame(true); lit.audioDiringProcess:SetPaused(true) -- on the host it goes back to his hero, see WithTick
  lit = nil
end
local function Grip(mesh, scale) -- its place and turn against the hand: upright beside the leg, the thin side to it
  local b = mesh:GetBounds()
  local x, y, z = b.BoxExtent.X * scale.X, b.BoxExtent.Y * scale.Y, b.BoxExtent.Z * scale.Z
  local q = x > y and { 0, 0, math.sqrt(0.5), math.sqrt(0.5) } or { 0, 0, 0, 1 }
  local o = Pos.rot(q, { b.Origin.X * scale.X, b.Origin.Y * scale.Y, b.Origin.Z * scale.Z })
  local out, down = math.max(0, math.min(x, y) - 4), math.min(9 + math.max(0, z - 5), 78 - z) -- big things are held by the top, very long ones higher
  local back = Pos.inv(HAND)
  local at = Pos.rot(back, { -out - o[1], -o[2], -down - o[3] })
  return V(at[1], at[2], at[3]), Pos.Rotator(Pos.mul(back, q))
end
local function Picture(k, body, fig, mesh)
  local p = Pictures[k]
  if not (p and p:IsValid()) then
    p = fig:AddComponentByClass(StaticFindObject("/Script/Engine.StaticMeshComponent"), false, { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = V(0, 0, 0), Scale3D = V(1, 1, 1) }, false)
    p:SetCollisionEnabled(0)
    Pictures[k] = p
  end
  p:SetStaticMesh(mesh.StaticMesh)
  for m = 0, mesh:GetNumMaterials() - 1 do p:SetMaterial(m, mesh:GetMaterial(m)) end
  p:K2_AttachToComponent(body, FName("hand_r"), 2, 2, 2, false)
  p:SetVisibility(true, false)
  return p
end
local function ShowHis()
  local i, hero = Items[his], Seats.OtherHero()
  him = hero and Spot(hero)
  local body = Alive(i) and hero and require("players").Body(hero)
  local burns = body and Told[his][2]:find("Burns=1", 1, true)
  local want = body and his .. body:GetFullName() .. (burns and " burns" or "") or ""
  if want == shown and (want == "" or lit and Alive(lit) and not lit.bHidden or not lit and Pictures[1]:IsValid()) then return end
  shown = want
  PutAway()
  for _, p in pairs(Pictures) do if p:IsValid() then p:SetVisibility(false, false) end end
  if not body then return end
  local all, scale = { i.StaticMesh }, i:GetActorScale3D()
  for _, part in pairs(Seats.Parts(i)) do all[#all + 1] = part.StaticMesh end
  local at, turn = Grip(i.StaticMesh.StaticMesh, scale)
  if burns then
    lit = i
    i:K2_AttachToComponent(body, FName("hand_r"), 2, 2, 1, false)
    i:K2_SetActorRelativeLocation(at, false, {}, true); i:K2_SetActorRelativeRotation(turn, false, {}, true)
    i:SetActorHiddenInGame(false); i.audioDiringProcess:SetPaused(false)
    return
  end
  for k, mesh in ipairs(all) do
    local p = Picture(k, body, hero.refHeroChar, mesh)
    p:K2_SetRelativeLocationAndRotation(at, turn, false, {}, true); p:SetRelativeScale3D(scale)
  end
end
local function Lies(hero) -- what he holds would go through his legs
  local sky = FindFirstOf("BP_StylizedWeather_C")
  return sky:IsValid() and sky.TimePlayRate ~= 1 or hero.ImSitting and hero.NowRestPlace:GetClass():GetFName():ToString():find("Bed", 1, true)
end
local function HoldTick()
  local hero = LocalHero()
  local i = hero and not Riding() and not Lies(hero) and hero.ItemsInHand[hero.ItemInHandIndex + 1]
  local no = Alive(i) and No(i) or ""
  if no ~= mine then mine = no; Send("HOLD|" .. no) end
  ShowHis()
end
local function OnHold(no) his = no; ShowHis() end

-- ---------- the same list on both PCs ----------
local List = {} -- client: class -> { { number, place, away, condition } }
local function SendList()
  for _, it in ipairs(With) do it.back = true end -- he has nothing in his hands any more
  Forget(); ready = true; InBed = {} -- other numbers from here on
  world = LocalPC():GetFullName()
  local by = {}
  for _, i in ipairs(FindAllOf(CLASS) or {}) do
    if Alive(i) and not IsPart(i) then
      local no = NewNo()
      Register(i, no)
      if i.InHand then Held[no] = i end
      for _, it in ipairs(With) do if Same(it.thing, i) then Away[no] = true end end
      local class = Class(i)
      by[class] = by[class] or {}
      table.insert(by[class], no .. "~" .. Told[no][1] .. "~" .. ((i.InHand or Away[no]) and 1 or i.IsSelling and 2 or 0) .. "~" .. Told[no][2])
    elseif Alive(i) and No(i) then i.ObjectId = "" -- put on a car while the friend was away
    end
  end
  for class, all in pairs(by) do SendAll("LIST|" .. class .. "|", all) end
  Send("LISTED|" .. count)
  P("items: the friend gets the list, " .. count)
end
local function OnList(rest)
  if NetRole() ~= "client" then return end
  local class, all = rest:match("^([^|]+)|(.+)$")
  List[class] = List[class] or {}
  for no, place, away, condition in all:gmatch("([^~;]+)~([^~]+)~([012])~([^;]*)") do
    table.insert(List[class], { no = no, place = place, away = away == "1", selling = away == "2", condition = condition })
  end
end
local function OnListed(rest)
  if NetRole() ~= "client" then return end
  local total, new, own = 0, 0, {}
  for _, l in pairs(List) do total = total + #l end
  if total ~= tonumber(rest) then List = {}; asked = false; P("items: the list is not complete, once more"); return end
  for _, i in ipairs(FindAllOf(CLASS) or {}) do
    if Alive(i) and not IsPart(i) then
      local c = Class(i)
      own[c] = own[c] or {}
      own[c][i] = Place(i)
    end
  end
  for class, all in pairs(List) do
    local pairsOf = {}
    for _, want in ipairs(all) do
      for i, place in pairs(own[class] or {}) do pairsOf[#pairsOf + 1] = { want, i, Far(want.place, place) } end
    end
    table.sort(pairsOf, function(a, b) return a[3] < b[3] end)
    for _, p in ipairs(pairsOf) do -- the nearest ones belong together
      if not p[1].item and own[class][p[2]] then p[1].item = p[2]; p[1].far = p[3]; own[class][p[2]] = nil end
    end
    for _, want in ipairs(all) do
      local i = want.item
      if not i then i = Create(class, want.place, want.condition); new = new + 1 end
      if i then
        i.ObjectId = want.no; Items[want.no] = i; Told[want.no] = { want.place, want.condition }; Wheel[want.no] = IsWheel(i)
        if want.away then GiveAway(want.no)
        elseif want.selling then
          if i.InHand then OutOfHand(i) end
          if not i.IsSelling then Move(i, want.place); OnShelf(i) end
          SetHue(i, want.condition)
          Selling[want.no] = ShelfPrice(i)
        else
          OffShelf(i)
          if i.InHand then OutOfHand(i) end
          if want.far and want.far > 5 ^ 2 then Move(i, want.place) end
          SetCondition(i, want.condition)
        end
      end
    end
  end
  local extra = 0
  for _, left in pairs(own) do for i in pairs(left) do
    OffShelf(i); if i.InHand then OutOfHand(i) end
    i:K2_DestroyActor(); extra = extra + 1
  end end
  List, Said, ready = {}, {}, true
  P("items: " .. total .. " as at the host's, " .. new .. " made, " .. extra .. " removed")
end

-- ---------- what the other player does ----------
local function PayBack(price) LocalPC().PlayerState:ChangeMoney(price, {}); P("items: money back, " .. price) end
local function OnTake(rest)
  local no, heard = rest:match("^([^|]+)|?(%d*)$")
  local i = Items[no]
  Heard(no)
  if NetRole() == "server" and (not ready or not Alive(i) or Held[no] or i.InHand or tonumber(heard) ~= (Said[no] or 0)) then
    Tell("NO", no, tostring((Said[no] or 0) + 1)) -- with the count: if ever a word got lost, they agree again. Both took it at once, the host has it or had it
    if not ready or not Alive(i) or Away[no] then return end
    if i.InHand then Held[no], Selling[no] = i, nil elseif not Held[no] then TellPut(no) end -- what he holds he is told when it is put down
    return
  end
  if not ready or not Alive(i) or Held[no] then return end -- held: his NO is on its way
  if Selling[no] and i.InHand and not i.IsSelling then PayBack(Selling[no]) end -- bought a moment ago, the host does not know of it
  GiveAway(no)
end
local function OnNo(rest) -- client: somebody was faster
  local no, count = rest:match("^([^|]+)|(%d+)$")
  local i = Items[no]
  Heard(no, count)
  if NetRole() ~= "client" or not Alive(i) then return end
  if Bought[no] then PayBack(Bought[no]) end
  GiveAway(no); Bought[no] = nil
end
local function OnPut(rest)
  local no, place, speed, condition = rest:match("^([^|]+)|([^|]+)|([^|]+)|(.*)$")
  local i = no and Items[no]
  if no then Heard(no) end
  if not Alive(i) or Held[no] or not Away[no] then return end
  Away[no] = nil
  if lit and Same(lit, i) then PutAway(); i.audioDiringProcess:SetPaused(false) end
  LetGo(i); Move(i, place); Solid(i, true); SetCondition(i, condition)
  local v = Numbers(speed)
  i.StaticMesh:SetPhysicsLinearVelocity(V(v[1], v[2], v[3]), false, FName("None"))
  Told[no] = { place, condition }
  Watch(no)
  if NetRole() == "server" then Hot[no] = os.time() + 5 end -- where it comes to rest is the host's word, and it comes when the friend listens again
end
local function OnMove(rest, firm) -- firm: the host himself moves it
  local server = NetRole() == "server"
  for no, place, condition in rest:gmatch("([^|;]+)|([^|;]+)|([^|;]*)") do
    local i = Items[no]
    if firm then Hot[no] = nil end
    local free = ready and Alive(i) and not Held[no] and not Away[no] and not (not server and Hot[no])
    if free and not server and Parent(i) and not i.InHand and not IsPart(i) then i:K2_DetachFromActor(1, 1, 1); Pinned[no] = { 3, true } end -- fastened in the bed only here
    if free and not Parent(i) then
      if server and turn < (Ours[no] or 0) then -- both push it: his word counts
        SetCondition(i, condition)
        Told[no] = { Place(i), Condition(i) }
        ours[#ours + 1] = Word(no)
      else
        Glide(no, place); SetCondition(i, condition)
        Told[no] = { place, condition }
        Watch(no)
        if server then Hot[no] = os.time() + 5 end
      end
    end
  end
end
local function OnState(rest) -- the other one has poured from it or into it, or lit it
  local no, condition = rest:match("^([^|]+)|(.*)$")
  local i = no and Items[no]
  if not Alive(i) or Held[no] or NetRole() == "client" and not Away[no] then return end
  SetCondition(i, condition)
  Told[no][2] = condition
end
local function Again(no) -- host: the friend has lost it by mistake
  local i = Items[no]
  if not Alive(i) or Selling[no] then return end
  Said[no] = nil
  Send("NEW|" .. no .. "|" .. Class(i) .. "|" .. Place(i) .. "|" .. ((Held[no] or i.InHand) and 1 or 0) .. "|" .. Condition(i))
end
local function OnGone(no)
  local i = Items[no]
  if not i then return end
  local money = Alive(i) and Class(i):find("ITEM_Money", 1, true) -- v0.11.0: picked up, it goes without passing through the hands. Given back, he would pick it up again and again
  if NetRole() == "server" and not Away[no] and not money then Again(no); return end -- only what he had in his hands may go
  if NetRole() == "server" then P("items: the friend has used up " .. no .. " " .. (Alive(i) and i:GetFName():ToString() or "")) end
  if Alive(i) then
    if Held[no] then OutOfHand(i) end
    i:K2_DestroyActor()
  end
  Drop(no)
end
local function OnNew(rest)
  local no, class, place, held, condition = rest:match("^([^|]+)|([^|]+)|([^|]+)|([01])|(.*)$")
  if not ready or not no or Items[no] then return end
  local i = Create(class, place, condition)
  if not i then return end
  Register(i, no); Told[no], Said[no] = { place, condition }, nil
  if held == "1" then GiveAway(no) end
end

local function OnFits(rest) -- host: the friend has put it on a car
  local no, key, place = rest:match("^([^|]+)|([^|]+)|(.+)$")
  local i, car = no and Items[no], key and Carriers()[key]
  if car and place:find(">", 1, true) then car, place = Seats.Parts(car)[place:match("^[^>]+")], place:match("[^>]+$") end
  if NetRole() ~= "server" or not Alive(i) then return end
  if not Away[no] then Again(no); Seats.TellParts(); return end -- his TAKE came too late
  if not car or Seats.Parts(car)[place] then -- the host was faster: a new thing for both, and the friend's car as it is here
    P("items: " .. no .. " does not fit, it lies by the host")
    for _, it in ipairs(With) do if Same(it.thing, i) then it.back = true end end
    Seats.TellParts()
  else
    LetGo(i); Solid(i, true)
    Seats.WithHostHands(function() i:AttachItem(car, nil, FName(place)); i:Loaded(); Seats.Mounted(i) end)
  end
  i.ObjectId = ""; Drop(no)
end
local function OnOff(rest) -- host: the friend has taken it off a car or a wheel
  local no, key, place, class = rest:match("^([^|]+)|([^|]+)|([^|]+)|(.+)$")
  local car = key and Carriers()[key]
  if NetRole() ~= "server" or not ready then return end
  local i = car and AllParts(car)[place]
  if not i or Class(i) ~= class then Send("GONE|" .. no); Seats.TellParts(); return end -- the host was faster
  Seats.WithHostHands(function() Seats.TakeOff(i); OutOfHand(i, Seats.OtherHero()) end)
  Register(i, no); GiveAway(no)
end

local function Tick()
  if cfg.SyncItems == false then return end
  local pc = LocalPC()
  role = NetRole()
  if role == "standalone" or not pc then return end
  if pc:GetFullName() ~= world then world = pc:GetFullName(); M.Forget(); return end
  if role == "client" and not asked then
    local settled, his = Seats.Settled()
    calm = Placed() and settled and calm + (his and 1 or 0.2) or 0 -- his things come from the save only at the end of loading
    if calm >= 28 then asked = os.time(); List = {}; Send("ITEMS") end
  elseif role == "client" and not ready and os.time() - asked > 30 then asked = false -- something went wrong, once more
  end
  turn = turn + 1
  if not ready then
    if role == "server" and turn % 4 == 0 then BedTick() end -- v0.17.0: the friend sits at the wheel 7 s and more before he asks for the list, till then his load lay loose here and slid off the bed (run280)
    return
  end
  if role == "server" then WithTick() end
  local his = Items[lifted]
  if Alive(his) and OutOfBed(his) then Pinned[lifted] = Pinned[lifted] or { 3, true } end
  if turn % 4 == 0 then BedTick() end
  if role == "server" and #RemotePCs() == 0 then OnDrag(""); return end
  HandsTick(); StockTick(); RoundTick(); HoldTick()
  if turn % 4 == 2 and role == "client" then RememberParts() end -- not in one turn with BedTick
end

function M.Forget() Forget(); List, With, Stock = {}, {}, {}; Pictures, shown, lit = {}, "", nil end
function M.Init(api)
  P, Safe, Send, NetRole, LocalPC, RemotePCs, LocalHero, Placed, Seats, cfg, HookOnce = api.P, api.Safe, api.Send, api.NetRole, api.LocalPC, api.RemotePCs, api.LocalHero, api.Placed, api.Seats, api.cfg, api.HookOnce
  api.On("ITEMS", function() if NetRole() == "server" and cfg.SyncItems ~= false then SendList() end end)
  api.On("LIST", OnList); api.On("BED", OnBed); api.On("LISTED", OnListed); api.On("TAKE", OnTake); api.On("NO", OnNo); api.On("PUT", OnPut)
  api.On("MOVE", function(rest) OnMove(rest) end); api.On("MINE", function(rest) if NetRole() == "client" then OnMove(rest, true) end end); api.On("GONE", OnGone); api.On("NEW", OnNew); api.On("FITS", OnFits); api.On("OFF", OnOff); api.On("STOCK", OnStock); api.On("STATE", OnState); api.On("HOLD", OnHold); api.On("DRAG", OnDrag)
  api.GameLoop(250, function() Safe("items.tick", Tick) end)
  api.GameLoop(33, function() if next(Glides) then glide.Run() end end)
end

return M
