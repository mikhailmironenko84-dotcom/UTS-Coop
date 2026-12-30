-- cover.lua: v0.17.0. The host drives through a tunnel, or dies: his game loads the map anew and the friend has to come in again. For 41 to 44 s he saw the main menu
-- and then an empty desert (first real game, 29.12.2026, B-89). The loading screen of the game covers that, from the tunnel until he stands next to the host; also when he joins.
-- It lives on these names of the game: WBP_LoadingScreen_C with txtLoadingDots below the line "Loading" in a VerticalBox, WBP_MainMenu_C.
local parts = require("parts")
local M = {}
local api, part
local CLASS = "/Game/_HUD/LoadingScreen/WBP_LoadingScreen.WBP_LoadingScreen_C"
local TOP, HIDDEN = 10000, 2         -- above everything: "a new car has been found" of the game lies at 1000 (run272); the visibility of a widget
local PATIENCE = 90                  -- seconds without any news, then he gets the menu back
local STAYS = 10                     -- the host's game has not left after all
local screen = nil                   -- what covers the picture now
local on = false                     -- it has to be there
local trip = nil                     -- the host has said that his game loads the map: left = the friend is out already, ran = seconds since then
local enough = false                 -- he has pressed Esc or it took too long: not again before he is next to the host
local was = nil                      -- the controller with which he stood next to the host
local text, news, quiet, role = "", nil, 0, "standalone" -- the line; a text of the mod that nobody could read below the screen; seconds without news
local pages = {}                     -- pages of the main menu below it -> their own visibility

local function There(w, class) return w ~= nil and w:IsValid() and w:GetClass():GetFName():ToString() == class end -- after a map change its address may belong to something else
function M.Is(w) return screen ~= nil and w:GetAddress() == screen:GetAddress() end -- main.lua: this one does not mean that the game is loading
function M.On() return on end

local function Write()
  local dots = parts.Object(screen, "txtLoadingDots")
  local line = parts.Object(dots.Slot, "Parent"):GetChildAt(0) -- "Loading" of the game, in the corner. The hints below the picture stay the game's own
  parts.Need(line:IsValid() and line:GetAddress() ~= dots:GetAddress(), "the line above txtLoadingDots")
  line:SetAutoWrapText(true)
  line:SetText(FText(text))
end
local function Menu() -- a click or the keyboard must not reach a button that he cannot see
  for _, w in ipairs(FindAllOf("WBP_MainMenu_C") or {}) do
    if w:IsValid() and w:IsInViewport() and w:GetVisibility() ~= HIDDEN then pages[#pages + 1] = { w = w, own = w:GetVisibility() }; w:SetVisibility(HIDDEN) end
  end
end
local function Raise()
  local pc = api.LocalPC()
  if not pc then return end -- the new world is not there yet
  local class = StaticFindObject(CLASS)
  if not class:IsValid() then LoadAsset(CLASS:match("^[^.]+")); class = StaticFindObject(CLASS) end
  parts.Need(class:IsValid(), "WBP_LoadingScreen_C")
  screen = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary"):Create(pc, class, pc)
  parts.Need(screen:IsValid(), "WidgetBlueprintLibrary:Create")
  screen:AddToViewport(TOP)
  Write()
end
local function Lower(fresh) -- fresh: only a text that has just come; when he has arrived the older ones mean nothing any more
  on = false
  if There(screen, "WBP_LoadingScreen_C") then screen:RemoveFromParent() end
  screen = nil
  for _, p in ipairs(pages) do if There(p.w, "WBP_MainMenu_C") then p.w:SetVisibility(p.own) end end
  pages = {}
  local last = news
  news = nil
  if last and (not fresh or os.time() - last.at <= 1) then api.Show(last.text, 10, last.bad) end -- he could not read it below the screen
end

-- ---------- when ----------
local function Wanted()
  local pc = role == "client" and api.LocalPC()
  local key = pc and pc:GetFullName()
  if role == "server" then trip = nil; return false end
  if role == "client" and api.Here() then
    was = key
    if trip and not trip.left and trip.ran < STAYS then return true end -- still in the old world
    trip, enough = nil, false
    return false
  end
  if trip then trip.left = true end
  if enough then return false end
  if on and role == "standalone" and api.Rejoining() then return true end -- between the two loadings of the host's world
  return trip ~= nil or role == "client" and key ~= was -- the same controller: he is only on his way back from a "death"
end
local function Look() -- twice a second
  local now = api.NetRole()
  if now ~= role then role, quiet = now, 0 end
  if trip then trip.ran = trip.ran + 0.5 end
  if on then quiet = quiet + 0.5 end -- only while his game runs: a slow PC that loads a map says nothing for a minute
  if on and quiet >= PATIENCE then api.P("cover: nothing new for " .. PATIENCE .. " s, taken away"); trip, enough = nil, true end
  local want = Wanted()
  if want and not on then
    if not trip then text = api.L("Вхожу в мир хоста.") end
    on, quiet, news = true, 0, nil
    api.P("cover: up")
  elseif on and not want then
    Lower(not enough); api.P("cover: down")
  end
  if on and role == "standalone" then Menu() end
end
local function Hold() -- the game throws it away with every map: there again before he sees much
  if on and not (There(screen, "WBP_LoadingScreen_C") and screen:IsInViewport()) then Raise() end
end

function M.Trip(what) -- friend: the host's game loads the map in this very moment
  if role ~= "client" or enough then return end
  trip = { ran = 0 }
  text = what == "ReturnToHouse" and api.L("Хост возвращается домой. Загружаю мир.") or api.L("Хост проехал туннель. Загружаю новый мир.")
  part.Run(Look); part.Run(Hold)
end
function M.Say(line, bad) -- main.lua: every text of the mod; true = it stands on the screen
  if not on or part.off then return false end
  if trip and line == api.L("Связь с хостом потеряна. Возвращаюсь к нему.") then return true end -- that is how a tunnel looks from here
  if line ~= text then quiet = 0 end
  if bad then trip, enough, news = nil, true, nil; part.Run(Lower); return false end -- it did not work: he needs the menu and the reason
  text, news = line, { text = line, at = os.time() }
  if There(screen, "WBP_LoadingScreen_C") then part.Run(Write) end
  return true
end
function M.Esc()
  if not on then return end
  trip, enough = nil, true
  part.Run(Lower); api.P("cover: taken away with Esc")
end
local function Back() on = false; Lower() end

function M.Forget() screen, pages = nil, {} end -- the widgets of the old world must not be touched after it is gone
function M.Init(a)
  api = a
  part = parts.New("cover", Look, Back)
  api.GameLoop(500, function() part.Run() end)
  api.GameLoop(16, function() if on then part.Run(Hold) end end)
  RegisterKeyBind(Key.ESCAPE, function() ExecuteInGameThread(function() part.Run(M.Esc) end) end)
end
return M
