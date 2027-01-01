-- UTSCoopVoice: hold V to talk (Steam voice through the game's own VoIP).
-- Needs the UTSCOOP config block (bHasVoiceEnabled, [Voice] bEnabled, bRequiresPushToTalk).
local function P(s) print("[UTSCoopVoice] " .. tostring(s) .. "\n") end

local POLL_MS = 50
local talking = false
local warned = false
local VKey = nil

local mine = nil -- v0.20.0: remembered, a search 20 times a second goes through all objects of the game
local function LocalPC()
  if mine and mine:IsValid() then return mine end
  local all = FindAllOf("PlayerController")
  if not all then return nil end
  for _, pc in ipairs(all) do
    if pc:IsValid() and pc:IsLocalPlayerController() then mine = pc; return pc end
  end
  return nil
end

local function Tick()
  local ok, err = pcall(function()
    local pc = LocalPC()
    if not pc then talking = false; return end
    if not VKey then VKey = { KeyName = FName("V") } end
    local down = pc:IsInputKeyDown(VKey)
    if down ~= talking then
      talking = down
      pc:ToggleSpeaking(down)
      P(down and "mic ON" or "mic OFF")
    end
  end)
  if not ok and not warned then warned = true; talking = false; P("error: " .. tostring(err)) end
end

-- v0.5.1: poll on the game thread. LoopAsync + ExecuteInGameThread 25 times a second broke the Lua state.
if LoopInGameThreadWithDelay then
  LoopInGameThreadWithDelay(POLL_MS, Tick)
else
  LoopAsync(POLL_MS, function() ExecuteInGameThread(Tick); return false end)
end
P("loaded: hold V to talk")
