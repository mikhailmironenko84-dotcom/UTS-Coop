-- help.lua: v0.20.0. A small sign that is always there: "F1: keys of the mod". F1 opens the list of the keys that the mod has added, F1 once more
-- takes the list away, the sign stays. In the game there is no mouse pointer, so it is a key and not a click. Before, two players looked for the seat beside
-- the driver in vain: the key was only in the guides.
-- It lives on MyHUD.widGameMain of the game: where that is not seen (menu, loading, asleep, F7), the sign is not seen either.
local parts = require("parts")
local M = {}
local api, L, part, key
local root, line = nil, nil       -- the widget and its text; the engine takes them away with the world
local open, down = false, false
local said, seen = nil, nil       -- the text and whether it is seen, as they are now
local COLLAPSED, HIDDEN, SEEN = 1, 2, 3 -- 3: the mouse goes through it

local function New(class, outer)
  local c = StaticFindObject("/Script/UMG." .. class)
  return StaticConstructObject(parts.Need(c and c:IsValid() and c, class), outer)
end
local function Text()
  if not open then return key .. L(": клавиши мода") end
  local cfg, role, t = api.cfg, api.NetRole(), { key .. L(": убрать подсказки"), "" }
  local function Add(k, what) if k then t[#t + 1] = k .. ": " .. what end end
  if role == "standalone" then
    Add("Ctrl+F5", L("открыть игру для друга"))
    t[#t + 1] = ""; t[#t + 1] = L("Когда играете вдвоём:")
  end
  Add("G", L("сесть пассажиром в машину рядом, ещё раз: выйти"))
  Add("E", L("глядя на машину, с пустыми руками: тоже сесть пассажиром"))
  Add(cfg.PassengerView ~= false and "C", L("пассажиром или с сигаретой: вид со стороны"))
  Add(cfg.Gestures ~= false and (cfg.Gestures or "B"), L("жесты и танцы, потом цифра"))
  Add(cfg.Smoke ~= false and (cfg.Smoke or "K"), L("закурить, ещё раз: бросить"))
  Add(cfg.GiveMoney ~= false and (cfg.GiveMoney or "N"), L("передать деньги, потом цифра"))
  if role == "server" then Add("Ctrl+F5", L("открыть игру для друга заново"))
  elseif role == "client" then Add("Ctrl+F9", L("войти к хосту ещё раз")) end
  Add("F6", L("записать сведения для журнала, если что-то сломалось"))
  return table.concat(t, "\n")
end
local function Build(pc)
  root = New("UserWidget", pc)
  root.WidgetTree = New("WidgetTree", root)
  local plate = New("Border", root.WidgetTree)
  line = New("TextBlock", root.WidgetTree)
  line.Font.Size = 14
  line:SetShadowOffset({ X = 1, Y = 1 }); line:SetShadowColorAndOpacity({ R = 0, G = 0, B = 0, A = 1 })
  plate:SetBrushColor({ R = 0, G = 0, B = 0, A = 0.35 })
  plate:SetPadding({ Left = 12, Top = 6, Right = 12, Bottom = 6 })
  plate:SetContent(line)
  root.WidgetTree.RootWidget = plate
  root:SetVisibility(COLLAPSED)
  root:AddToViewport(-1) -- under all that the game shows
  root:SetPositionInViewport({ X = 40, Y = 30 }, false)
  said, seen = nil, false
end
local function Work()
  local pc = api.LocalPC()
  if not pc then return end
  local hud = pc.MyHUD
  local main = hud and hud:IsValid() and hud.widGameMain
  local vis = main and main:IsValid() and main:IsInViewport() and main:GetVisibility() or HIDDEN
  local on = vis ~= COLLAPSED and vis ~= HIDDEN -- while a world loads the game has not shown it yet. Asking api.WorldReady 20 times a second would cost a picture
  if not (root and root:IsValid() and line:IsValid() and root:IsInViewport()) then
    if not on then return end
    Build(pc)
  end
  local now = on and pc:IsInputKeyDown({ KeyName = FName(key) }) or false
  if now and not down then open = not open end
  down = now
  if on then
    local text = Text()
    if text ~= said then line:SetText(FText(text)); said = text end
  end
  if on ~= seen then root:SetVisibility(on and SEEN or COLLAPSED); seen = on end
end
local function Back()
  local w = root
  root, line, said, seen = nil, nil, nil, nil
  if w and w:IsValid() then w:RemoveFromParent() end
end

function M.Forget() root, line, said, seen, down = nil, nil, nil, nil, false end -- open stays: after a tunnel the list is as he has left it
function M.Init(a)
  api, L, key = a, a.L, a.cfg.HelpKey
  if key == false then return end
  if type(key) ~= "string" or not key:match("^%w+$") then key = "F1" end
  part = parts.New("help", Work, Back)
  api.GameLoop(50, function() part.Run() end)
end
return M
