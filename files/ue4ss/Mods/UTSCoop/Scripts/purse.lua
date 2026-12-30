-- UTS-Coop: the friend's own money, health, hunger, thirst and sleep (v0.9.0)
-- The friend loads the host's save and would have the host's money after every join. So the host keeps the friend's
-- values. They are written next to the world when the game saves it: loaded again, both players are at the same moment.
local M = {}
local P, Safe, Send, NetRole, LocalPC, Placed, Slot, Dir, ReadFile, ReplaceFile
local api
local FIELDS = { "Money", "StatHealth", "StatHungry", "StatThirst", "StatSleep" }
local kept = nil                                 -- host: what the friend has, in his own words
local mine, asked, said, saidAt = nil, 0, nil, 0 -- friend: the PlayerController that has got its values back
local loaded = nil -- friend: the PlayerController whose hero the game has loaded (it saves 2 s after that); before, his values would be lost
local waited = 0   -- friend: ticks next to the host without that save

local function File() return Dir() .. "utscoop_friend_" .. Slot() .. ".txt" end
local function State() local s = LocalPC() and LocalPC().PlayerState; return s and s:IsValid() and s or nil end

-- v0.19.0: money from hand to hand. The host does every transfer: his own money and what he keeps for the friend change in one step, so no save and no
-- broken line can come between. The friend's screen follows. Until he says that it has, what he tells of himself is still without the sum.
local AMOUNTS, NEAR = { 100, 500, 1000 }, 500
local way, number = nil, os.time() -- host: { id, sum } on its way to the friend; the last number. Not from 1: a restarted game must not repeat them
local done, short = nil, 0         -- friend: the number of the last one he has carried out; what he no longer had of it
local function With(words) -- host: what the friend says of himself, with the sum that is on its way
  local money, needs = words:match("^(%d+)(.*)$")
  return math.max(0, tonumber(money) + (way and way.sum or 0)) .. needs
end
local function Say(change)
  local s, L = State(), api.L
  api.Show((change > 0 and L("Вам передали ") or L("Вы отдали ")) .. math.abs(change) .. (change > 0 and L(". Теперь у вас ") or L(". Осталось ")) .. s.Money .. ".", 5)
end
local function Busy() api.Show(api.L("Прошлый перевод ещё идёт, подождите пару секунд."), 4) end
local function Transfer(sum) -- host. sum: what the friend gets; below 0 he gives it
  local s = State()
  if way then if sum > 0 then Busy() else Send("BUSY") end; return end
  if not (kept and s) or (sum > 0 and s.Money or tonumber(kept:match("^%d+"))) < math.abs(sum) then return end
  number = number + 1
  way = { id = number, sum = sum }
  s:ChangeMoney(-sum, {}); kept = With(kept)
  Send("GIVE|" .. number .. "|" .. sum)
  P("purse: " .. sum .. " to the friend")
  Say(-sum)
end
local function OnGive(rest) -- friend
  local id, sum = rest:match("^(%d+)|(%-?%d+)$")
  local s = State()
  if not (id and s) or mine ~= LocalPC():GetFullName() then return end -- his own values are still to come, with this sum in them
  if id ~= done then
    local change = math.max(tonumber(sum), -s.Money) -- he may have spent it in this very moment: below zero the game takes nothing at all
    done, short = id, change - tonumber(sum)
    s:ChangeMoney(change, {}); Say(change)
  end
  Send("GOT|" .. id .. "|" .. s.Money .. "|" .. short)
end
local function OnGot(rest) -- host
  local id, money, less = rest:match("^(%d+)|(%d+)|(%d+)$")
  if not (way and kept and tonumber(id) == way.id) then return end
  way = nil; kept = money .. kept:match("^%d+(.*)$")
  State():ChangeMoney(-tonumber(less), {})
end
local function Near()
  local me, he = api.LocalHero(), api.OtherHero()
  if not (me and he) then return false end
  local a, b = me:K2_GetActorLocation(), he:K2_GetActorLocation()
  return (a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2 < NEAR ^ 2
end
local function Offer() -- the key
  if not Near() then api.Show(api.L("Чтобы передать деньги, подойдите друг к другу."), 4); return end
  local picks = {}
  for i, n in ipairs(AMOUNTS) do
    picks[i] = function()
      local s = State()
      if not (s and Near()) then return end
      if s.Money < n then api.Show(api.L("Столько денег у вас нет."), 4) elseif NetRole() == "server" then Transfer(n) else Send("PAY|" .. n) end
    end
  end
  require("keys").Choose(api.L("Передать деньги: 1 = 100, 2 = 500, 3 = 1000"), picks)
end

local function OnMe(rest)
  if NetRole() == "server" then
    if rest == "" then way = nil; Send("ME|" .. (kept or ReadFile(File()) or "")) -- he asks. What was on its way is in it
    elseif rest:match("^%d+|%d+|%d+|%d+|%d+$") then kept = With(rest) end
    return
  end
  local s, pc = State(), LocalPC()
  if not s or mine == pc:GetFullName() then return end -- answered twice
  local values = {}
  for v in rest:gmatch("%d+") do values[#values + 1] = tonumber(v) end
  if #values ~= #FIELDS then -- the first time in this world: what the game gives in a new game
    local new = StaticFindObject("/Game/_HERO/PS_HeroState.Default__PS_HeroState_C")
    if not new:IsValid() then P("purse: no start values, the host's stay"); values = nil
    else for k, f in ipairs(FIELDS) do values[k] = new[f] end end
  end
  for k, f in ipairs(values and FIELDS or {}) do s[f] = values[k] end
  s:ChangeMoney(0, {}) -- the screen
  mine, said, saidAt = pc:GetFullName(), nil, 0
  P("purse: your own money, " .. s.Money)
end

local function Tick()
  if NetRole() ~= "client" or not Placed() then waited = 0; return end
  waited = waited + 1
  if waited >= 60 then loaded = LocalPC():GetFullName() end -- 15 s and no save: he must not stay with the host's money
  if loaded ~= LocalPC():GetFullName() then return end
  local s = State(); if not s or s.StatHealth <= 0 then return end -- dying: the next moment he has 50
  if mine ~= LocalPC():GetFullName() then -- until the answer is here he has the host's values and must not tell them
    if os.time() - asked >= 3 then asked = os.time(); Send("ME") end
    return
  end
  local money = tostring(s.Money)
  if said and money == said:match("^%d+") and os.time() - saidAt < 10 then return end
  local now = money
  for k = 2, #FIELDS do now = now .. "|" .. math.floor(s[FIELDS[k]] + 0.5) end
  saidAt = os.time()
  if now ~= said then said = now; Send("ME|" .. now) end
end

function M.Forget() kept, mine, asked, loaded = nil, nil, 0, nil end -- another world is loaded
function M.NewGame() os.remove(File()) end
function M.Init(a)
  api = a
  P, Safe, Send, NetRole, LocalPC, Placed = api.P, api.Safe, api.Send, api.NetRole, api.LocalPC, api.Placed
  Slot, Dir, ReadFile, ReplaceFile = api.Slot, api.Dir, api.ReadFile, api.ReplaceFile
  api.On("ME", OnMe)
  api.On("GIVE", OnGive); api.On("GOT", OnGot); api.On("BUSY", Busy)
  api.On("PAY", function(rest) if rest:match("^%d+$") then Transfer(-tonumber(rest)) end end)
  if api.cfg.GiveMoney ~= false then require("keys").On(api.cfg.GiveMoney or "N", Offer) end
  api.GameLoop(250, function() Safe("purse", Tick) end)
  RegisterHook("/Script/Engine.GameplayStatics:SaveGameToSlot", function(_, _, slot)
    if slot:get():ToString() ~= Slot() then return end
    require("autosave").Saved()
    if NetRole() == "client" then loaded = LocalPC() and LocalPC():GetFullName()
    elseif kept and NetRole() == "server" then Safe("purse", ReplaceFile, File(), kept) end
  end)
end

return M
