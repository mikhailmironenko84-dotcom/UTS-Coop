-- UTS-Coop: the friend's own money, health, hunger, thirst and sleep (v0.9.0)
-- The friend loads the host's save and would have the host's money after every join. So the host keeps the friend's
-- values. They are written next to the world when the game saves it: loaded again, both players are at the same moment.
local M = {}
local P, Safe, Send, NetRole, LocalPC, Placed, Slot, Dir, ReadFile, ReplaceFile
local FIELDS = { "Money", "StatHealth", "StatHungry", "StatThirst", "StatSleep" }
local kept = nil                                 -- host: what the friend has, in his own words
local mine, asked, said, saidAt = nil, 0, nil, 0 -- friend: the PlayerController that has got its values back
local loaded = nil -- friend: the PlayerController whose hero the game has loaded (it saves 2 s after that); before, his values would be lost
local waited = 0   -- friend: ticks next to the host without that save

local function File() return Dir() .. "utscoop_friend_" .. Slot() .. ".txt" end
local function State() local s = LocalPC() and LocalPC().PlayerState; return s and s:IsValid() and s or nil end

local function OnMe(rest)
  if NetRole() == "server" then
    if rest == "" then Send("ME|" .. (kept or ReadFile(File()) or "")) -- he asks
    elseif rest:match("^%d+|%d+|%d+|%d+|%d+$") then kept = rest end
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
function M.Init(api)
  P, Safe, Send, NetRole, LocalPC, Placed = api.P, api.Safe, api.Send, api.NetRole, api.LocalPC, api.Placed
  Slot, Dir, ReadFile, ReplaceFile = api.Slot, api.Dir, api.ReadFile, api.ReplaceFile
  api.On("ME", OnMe)
  api.GameLoop(250, function() Safe("purse", Tick) end)
  RegisterHook("/Script/Engine.GameplayStatics:SaveGameToSlot", function(_, _, slot)
    if slot:get():ToString() ~= Slot() then return end
    if NetRole() == "client" then loaded = LocalPC() and LocalPC():GetFullName()
    elseif kept and NetRole() == "server" then Safe("purse", ReplaceFile, File(), kept) end
  end)
end

return M
