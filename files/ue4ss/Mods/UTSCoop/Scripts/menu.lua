-- menu.lua: v0.14.0, v0.16.0: a line when the mod has not been tested with this version of the game. Playing together from the main menu, no console needed: "play together (host)" and "join the friend" with a line for his address.
-- It lives on these names of the game: WBP_MainMenu_C with cbtnPlay in a VerticalBox; of the button Clicked, SetButtonText, txtText, FontSize, LeftJustification;
-- of the engine EditableTextBox with OnTextCommitted, and the UFunction in CLICK.
local parts = require("parts")
local M = {}
local api, P, L, part
local page, play, host, join, line, note = nil, nil, nil, nil, nil, nil
local looking = true                 -- false in a world: there is no main menu to look for
local open, copy = false, false      -- the next world is opened for the friend; his address still has to go to the clipboard
local busy = false                   -- the button says that it is connecting
local CLICK = "InvalidateLayoutAndVolatility" -- Clicked of a button calls a function of an object by its name. This one of the engine is there in every widget and changes nothing one can see
local INSIDE = 30                    -- the text of a button of the game begins so far inside it
local RED, WHITE = { R = 1, G = 0.15, B = 0.1, A = 1 }, { R = 1, G = 1, B = 1, A = 1 }
local SHOWN, COLLAPSED = 0, 1
local MOST = 5                       -- addresses at once, as many as one can have; the check of the network asks each of them

local function Engine(path) local o = StaticFindObject(path); return parts.Need(o and o:IsValid() and o, path) end
local function New(class, outer) return StaticConstructObject(Engine("/Script/UMG." .. class), outer) end
local function There(w) return w ~= nil and w:IsValid() end
local function Same(a, b) return There(a) and There(b) and a:GetAddress() == b:GetAddress() end
local function OnScreen() return There(page) and page:IsInViewport() and There(join) end

local column, top, mine = nil, nil, {} -- the list of the game; the space above it, nil: it does not hang by its middle; what is ours in it
local function Room(pad, above) return { Left = pad.Left, Top = above, Right = pad.Right, Bottom = pad.Bottom } end
local function Settle() -- half of what we have put into the list goes above it too, by so much its beginning has moved up: "Play" stays where the game has put it
  if not top then return end
  column:ForceLayoutPrepass()
  local more = 0
  for _, w in ipairs(mine) do
    if w:GetVisibility() ~= COLLAPSED then local p = w.Slot.Padding; more = more + p.Top + w:GetDesiredSize().Y + p.Bottom end
  end
  column.Slot:SetPadding(Room(column.Slot.Padding, top + more / 2))
end

function M.Say(text, bad) -- under the line for the address; false: the menu is not there
  if not OnScreen() then return false end
  note:SetText(FText(text)); note:SetColorAndOpacity({ SpecifiedColor = bad and RED or WHITE, ColorUseRule = 0 })
  note:SetVisibility(text == "" and COLLAPSED or SHOWN)
  Settle()
  return true
end

-- What he has typed goes nowhere but through ParseAddress: only numbers and dots come out of it
function M.Addresses(text)
  local list = {}
  if #text > 200 then return nil end
  for word in (text:match("^%s*[Cc][Oo][Oo][Pp]%s+(.*)$") or text):gmatch("%S+") do
    local address = api.ParseAddress(word)
    if not address or #list == MOST then return nil end
    list[#list + 1] = address
  end
  return #list > 0 and list or nil
end

local function Join()
  local list = M.Addresses(line:GetText():ToString())
  if not list then M.Say(L("Это не адрес. Введите IP хоста, например 26.1.2.3"), true); return end
  if busy and table.concat(list, " ") == api.SavedAddress() then return end -- only another address: he has mistyped it and need not wait for the end of the search
  M.Say("")
  api.JoinBy(list)
end
local function Host()
  play.Clicked:Broadcast() -- the same page with the saved games as after "Play"
  open = true
end
local function Clicked(context)
  local w = context:get()
  if Same(w, host) then Host()
  elseif Same(w, join) or Same(w, line) and OnScreen() and line:HasKeyboardFocus() then Join() end -- Enter; it also says so when he leaves the line, then the keyboard is elsewhere already
end

function M.Opens(level, options) -- the game opens a world by the player's choice; what has to be added to its options
  if not (open and level == api.MAP) then return options end
  open, copy = false, true
  return (options == "" and "" or options .. "?") .. "listen?bIsLanMatch"
end
function M.TakeCopy() local was = copy; copy = false; return was end

-- ---------- the buttons ----------
local rest = {}                      -- the buttons of the game below "Play" with their places
local function Place(w)
  local s = w.Slot
  local p, z = s.Padding, s.Size
  return { w = w, pad = { Left = p.Left, Top = p.Top, Right = p.Right, Bottom = p.Bottom }, size = { Value = z.Value, SizeRule = z.SizeRule }, h = s.HorizontalAlignment, v = s.VerticalAlignment }
end
local function Put(box, k, w)
  local s = box:AddChildToVerticalBox(w or k.w)
  s:SetPadding(k.pad); s:SetSize(k.size); s:SetHorizontalAlignment(k.h); s:SetVerticalAlignment(k.v)
  return s
end
local function Button(text, size)
  local b = Engine("/Script/UMG.Default__WidgetBlueprintLibrary"):Create(page, play:GetClass(), api.LocalPC())
  parts.Need(b:IsValid(), "WidgetBlueprintLibrary:Create")
  b.FontSize, b.LeftJustification = size, play.LeftJustification
  b:SetButtonText(FText(text))
  b.Clicked:Add(b, FName(CLICK))
  return b
end
local function Text(tree, text, size)
  local t = New("TextBlock", tree)
  t:SetFont(play.txtText.Font); t.Font.Size = size
  t:SetText(FText(text))
  return t
end
local function Build(w)
  page, play = w, parts.Object(w, "cbtnPlay")
  parts.Object(play, "txtText")
  local box, tree = parts.Object(play, "Slot").Parent, w.WidgetTree
  parts.Need(box:IsValid() and box:GetClass():GetFName():ToString() == "VerticalBox", "VerticalBox")
  local all, at = {}, nil
  for i = 0, box:GetChildrenCount() - 1 do all[#all + 1] = Place(box:GetChildAt(i)); if Same(all[#all].w, play) then at = #all end end
  -- everything is made first, the list of the game is touched last
  local size = parts.Number((all[at + 1] or all[at]).w, "FontSize", 5, 200) -- as big as the buttons below "Play"
  host, join = Button(L("Играть вдвоём (хост)"), size), Button(L("Войти к другу"), size)
  line = New("EditableTextBox", tree)
  line.ClearKeyboardFocusOnCommit = false
  line.WidgetStyle.Font.Size, line.WidgetStyle.Font.FontObject = size, play.txtText.Font.FontObject
  line.OnTextCommitted:Add(line, FName(CLICK))
  line:SetHintText(FText(L("IP хоста"))); line:SetText(FText(api.SavedAddress()))
  local width, row = New("SizeBox", tree), New("HorizontalBox", tree)
  width:SetWidthOverride(300); width:SetContent(line)
  row:AddChildToHorizontalBox(join); row:AddChildToHorizontalBox(width)
  local notice = require("build").Notice()
  if api.OwnBad then notice = (notice and notice .. "\n" or "") .. api.OwnBad end -- v0.21.0: his own settings
  note = Text(tree, notice or "", 18); note.WrapTextAt = 560; note:SetVisibility(notice and SHOWN or COLLAPSED)
  local by = Text(tree, "made by n1shtyak69", 14)
  column, top = box, box.Slot.VerticalAlignment == 2 and box.Slot.Padding.Top or nil
  mine = { host, row, note, by }
  rest = table.move(all, at + 1, #all, 1, {})
  for i = #rest, 1, -1 do box:RemoveChild(rest[i].w) end -- there is no way to put something in between
  Put(box, all[at], host); Put(box, all[at], row)
  local pad = all[at].pad
  local text = { Left = pad.Left + INSIDE, Top = pad.Top, Right = pad.Right, Bottom = pad.Bottom }
  Put(box, all[at], note):SetPadding(text)
  for _, k in ipairs(rest) do Put(box, k) end
  Put(box, all[at], by):SetPadding(text)
  busy = false
end
local function TakeBack()
  local box = There(play) and play.Slot.Parent
  for _, w in ipairs(mine) do if There(w) then w:RemoveFromParent() end end
  for _, k in ipairs(rest) do if There(k.w) then k.w:RemoveFromParent(); Put(box, k) end end
  if top and There(column) then column.Slot:SetPadding(Room(column.Slot.Padding, top)) end
  mine, rest, page, host, join, top = {}, {}, nil, nil, nil, nil
end

local seen = false                   -- the main menu has been found once since the game was started
local function Look()
  if not looking then return end
  if not (There(page) and page:IsInViewport()) then
    for _, w in ipairs(FindAllOf("WBP_MainMenu_C") or {}) do
      if w:IsValid() and w:IsInViewport() then
        Build(w)
        if not seen then seen = true; P("menu: ready") end
      end
    end
  end
  if #(FindAllOf("BP_ChunkSpawner_C") or {}) > 0 then -- a world
    looking = false
    if not seen then seen = true; P("menu: the main menu was not recognised, use Ctrl+F5 and Ctrl+F9") end
  end
  if not OnScreen() then return end
  open = false -- he has come back to the menu
  Settle() -- the heights are right only after the first picture of the page
  local now = api.Joining()
  if now ~= busy then
    busy = now
    join:SetButtonText(FText(now and L("Подключаюсь…") or L("Войти к другу")))
    join:SetIsEnabled(not now)
    if not (now or line:HasKeyboardFocus()) then join:SetFocus() end -- a widget that is switched off loses the keyboard
  end
end

function M.Forget() looking, page, host, join, mine, rest, top = true, nil, nil, nil, {}, {}, nil end
function M.Init(a)
  api, P, L = a, a.P, a.L
  part = parts.New("menu", Look, TakeBack)
  RegisterHook("/Script/UMG.Widget:" .. CLICK, function(context) if There(page) then part.Run(function() Clicked(context) end) end end)
  api.GameLoop(100, function() part.Run() end)
end
return M
