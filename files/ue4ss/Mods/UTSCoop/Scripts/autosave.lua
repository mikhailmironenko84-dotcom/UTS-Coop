-- autosave.lua: v0.19.0. While the server is open the world of the host is saved every cfg.AutoSaveMinutes, by the same call as "save and exit"
-- of the pause menu. The game itself saves only after loading, in a tunnel, at death and on leaving: a crash could cost an hour.
local parts = require("parts")
local M = {}
local api, every, part
local last = nil -- when this world was last saved, by whomever

local function Calm() -- otherwise it waits for the first moment that is. In a tunnel the game saves and leaves in one step, nothing can come between
  if not api.WorldReady() or api.FriendComing() or require("players").Asleep() then return false end
  local hero = api.LocalHero()
  if not hero or parts.Number(api.LocalPC().PlayerState, "StatHealth", -1e9, 1e9) <= 0 then return false end
  return hero:GetAttachParentActor():IsValid() or not hero.CharacterMovement:IsFalling()
end
local function Keep(slot) -- the save there is now stays as a copy, with the friend's money of the same moment
  for from, to in pairs({ [api.SaveDir() .. slot .. ".sav"] = slot .. ".sav", [api.Dir() .. "utscoop_friend_" .. slot .. ".txt"] = slot .. "_friend.txt" }) do
    local data = api.ReadFile(from)
    if data and not api.ReplaceFile(api.Dir() .. "utscoop_before_autosave_" .. to, data) then return false end
  end
  return true
end
local function Save()
  local sc, slot, hero = FindFirstOf("BP_SaveController_C"), api.Slot(), api.LocalHero()
  parts.Need(sc and sc:IsValid() and slot ~= "", "BP_SaveController_C")
  if not Keep(slot) then -- the disk is full: the game would write half a file over the only good one
    last = os.time()
    api.P("autosave: no place for the copy of the last save, not saved")
    api.Show(api.L("Мир не сохранён: на диске нет места."), nil, true)
    return
  end
  local car = hero:GetAttachParentActor()
  local beside = car:IsValid() and not hero.ImInCar:IsValid() and car:IsA("/Game/VehicleSystem/DemoAssets/Vehicle_DemoBase.Vehicle_DemoBase_C")
  if beside then hero.ImInCar = car end -- a passenger: loaded again he would stand inside the car, so he is saved at its wheel
  last = nil
  local ok, err = pcall(function() sc:SavingGame() end)
  if beside then hero.ImInCar = nil end
  if not ok then error(err, 0) end
  parts.Need(last, "SaveGameToSlot")
  api.P("autosave: " .. slot)
  api.Show(api.L("Мир сохранён."), 3)
  api.Send("SAVED")
end
local function Work()
  if api.NetRole() ~= "server" then last = nil; return end
  last = last or os.time()
  if os.time() - last >= every and Calm() then Save() end
end

function M.Forget() last = nil end
function M.Saved() last = os.time() end -- purse.lua hears of every save
function M.Init(a)
  api, every = a, math.max(1, tonumber(a.cfg.AutoSaveMinutes) or 15) * 60
  part = parts.New("autosave", Work, function() end)
  api.On("SAVED", function() api.Show(api.L("Мир сохранён."), 3) end)
  api.GameLoop(1000, function() part.Run() end)
end
return M
