-- keys.lua: v0.19.0. The keys of the new parts and the short list "now press a digit". The engine is asked for them, so a key counts only in the
-- window of the game and not while its console or a menu is open.
local parts = require("parts")
local M = {}
local api, part
local keys, down = {}, {}
local list = nil -- { pc, till, picks }
local DIGITS = { "One", "Two", "Three", "Four", "Five", "Six" }

local function Pressed(pc, name)
  local now = pc:IsInputKeyDown({ KeyName = FName(name) })
  local new = now and not down[name]
  down[name] = now
  return new
end
local function Close()
  local pc = list and list.pc
  list = nil
  if pc and pc:IsValid() then pc:EnableInput(pc) end
end
function M.Choose(text, picks) -- picks: what each digit does
  local pc = api.LocalPC()
  for i = 1, #picks do Pressed(pc, DIGITS[i]) end -- one that is held already does not count
  list = { pc = pc, till = os.clock() + 6, picks = picks }
  pc:DisableInput(pc) -- the digits change the thing in his hand. Only the keys of the controller rest: he can walk, look and drive
  api.Show(text, 6)
end
local function Work()
  local pc = api.NetRole() ~= "standalone" and api.LocalPC()
  if not pc then return end
  for name, f in pairs(keys) do if Pressed(pc, name) then api.Safe("key " .. name, f) end end
  if not list then return end
  if os.clock() > list.till then return Close() end
  for i, f in ipairs(list.picks) do
    if Pressed(pc, DIGITS[i]) then Close(); return api.Safe("digit", f) end
  end
end

function M.On(name, f) keys[name] = f end
function M.Forget() list, down = nil, {} end
function M.Init(a)
  api = a
  part = parts.New("keys", Work, Close)
  api.GameLoop(33, function() part.Run() end)
end
return M
