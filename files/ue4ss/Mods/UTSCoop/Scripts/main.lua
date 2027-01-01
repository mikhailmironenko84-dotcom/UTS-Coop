-- UTSCoop v0.11.0: co-op core for UNDER the SAND (UE4SS Lua).
-- Ctrl+F5 = host (saves, then listen server). Ctrl+F9 = join host from config.lua. F6 = UTSCoopProbe.
-- Bus: server->client PlayerController:ClientMessage, client->server PlayerController:ServerChangeName.
local VERSION = "0.21.0"
local PREFIX = "UTS|"
local CHUNK = 4000           -- base64 chars per message
local SEND_PER_TICK = 4      -- messages per 100 ms
local WINDOW = 4             -- v0.5.4: world parts per request, v0.10.0: two requests on the way (40 bunches); UE4 drops a client with more than 256 unacknowledged ones
local cfg = require("config")
local texts = require("texts")
local build = require("build") -- v0.16.0: which version of the game this is
local function L(ru) local other = texts[cfg.Language]; return other and other[ru] or ru end -- v0.10.0: a text for the screen in the language of config.lua

local function P(s) print("[UTSCoop] " .. tostring(s) .. "\n") end

-- v0.21.0: Steam replaces config.lua with every update of the mod. What a player wants otherwise stands in a file of his own, in lines like
-- those of config.lua: NightLight = 0.2. It is read and not run, and a line that makes no sense is skipped.
local ownBad = {}            -- the numbers of such lines
do
  local f = io.open((os.getenv("LOCALAPPDATA") or "") .. "\\UnderTheSandREDUX\\Saved\\utscoop_config.txt", "rb")
  local names, strange, n = {}, {}, 0
  for line in ((f and f:read("a") or ""):gsub("^\239\187\191", "") .. "\n"):gmatch("(.-)\n") do
    n, line = n + 1, line:gsub("%-%-.*", "")
    local name, v = line:match("^%s*(%w+)%s*=%s*(.-)%s*,?%s*$")
    if v == "true" or v == "false" then v = v == "true" else v = v and (tonumber(v) or v:match('^"([^"]*)"$')) end
    local was = cfg[name]
    if v ~= nil and was == nil then strange[#strange + 1] = name
    elseif v ~= nil and (type(v) == type(was) or v == false and name ~= "CoopSlot" and name ~= "ListenMap") then cfg[name] = v; names[#names + 1] = name -- false = off
    elseif line:find("%S") then ownBad[#ownBad + 1] = n end
  end
  if f then
    f:close()
    P("own settings: " .. table.concat(names, ", ") .. (#strange > 0 and "; unknown names: " .. table.concat(strange, ", ") or "") .. (#ownBad > 0 and "; cannot read line " .. table.concat(ownBad, ", ") or ""))
  end
end
local function Safe(tag, f, ...)
  local ok, err = pcall(f, ...)
  if not ok then P(tag .. " error: " .. tostring(err)) end
  return ok
end

-- ---------- helpers ----------
-- v0.5.1: timers run on the game thread (LoopAsync + ExecuteInGameThread raced with the Lua state).
local function GameLoop(ms, f)
  if LoopInGameThreadWithDelay then LoopInGameThreadWithDelay(ms, f); return end
  LoopAsync(ms, function() ExecuteInGameThread(f); return false end)
end
local function After(ms, f)
  if ExecuteInGameThreadWithDelay then ExecuteInGameThreadWithDelay(ms, f); return end
  ExecuteWithDelay(ms, function() ExecuteInGameThread(f) end)
end

-- v0.12.1: the free camera (console: ToggleDebugCamera) is one more controller on this PC, and it came first in the list: the mod took it for a new
-- world. It had no console commands of its own either, so the same command could not switch it off again (first real game, 26.12.2026)
local flying = false
-- v0.20.0: a search goes through all objects of the game, 0.3 ms. With two in the world there were 400 a second for the net driver and the controllers,
-- 2 to 3 ms of every picture. Now one serves for a tenth of a second, unless something that it has found is gone.
local lists = {}
GameLoop(100, function() lists = {} end)
local function All(class)
  local list = lists[class]
  for _, o in ipairs(list or {}) do if not o:IsValid() then list = nil; break end end
  if not list then list = FindAllOf(class) or {}; lists[class] = list end
  return list
end
local function IsCamera(pc)
  if not pc:GetFullName():find("^DebugCameraController ") then return false end
  if not pc.CheatManager:IsValid() then pc.CheatManager = StaticConstructObject(StaticFindObject("/Script/Engine.CheatManager"), pc) end
  flying = pc.Player:IsValid()
  return true
end
local function LocalPC()
  flying = false
  for _, pc in ipairs(All("PlayerController")) do
    if pc:IsValid() and pc:IsLocalPlayerController() and not IsCamera(pc) then return pc end
  end
  return nil
end

local function AllRemotePCs()
  local out = {}
  for _, pc in ipairs(All("PlayerController")) do
    -- the engine keeps the controller of a player who has left for a while, only without authority
    if pc:IsValid() and not pc:IsLocalPlayerController() and pc:HasAuthority() then table.insert(out, pc) end
  end
  return out
end

-- v0.10.0: the friend is the one who said HELLO last with the right version. After a crash he is back sooner than the engine
-- notices that his old connection is dead, and through an open port strangers may come in: nobody else counts.
local friendKey, friendHero = nil, nil
local function RemotePCs()
  for _, pc in ipairs(friendKey and AllRemotePCs() or {}) do if pc:GetFullName() == friendKey then return { pc } end end
  return {}
end
local function FriendHero() -- host. At the wheel the pawn is the car, so the hero is remembered
  local pc = RemotePCs()[1]
  local p = pc and pc.Pawn
  if not pc then friendHero = nil
  elseif p and p:IsValid() and p:GetClass():GetFName():ToString() == "BP_Hero_C" then friendHero = p end
  return friendHero and friendHero:IsValid() and not friendHero.bActorIsBeingDestroyed and friendHero or nil
end
local function Kick(pc, why) -- to destroy the controller is how the engine itself closes a connection
  P("net: connection closed: " .. why)
  Safe("Kick", function() pc:K2_DestroyActor() end)
end

-- v0.5.1: a driver named PendingNetDriver is only a connection attempt, not a connection.
local function NetDrivers() -- game driver, pending driver
  local game, pending = nil, nil
  for _, nd in ipairs(All("IpNetDriver")) do
    if nd:IsValid() then
      local name = nd.NetDriverName:ToString()
      if name == "PendingNetDriver" then
        if nd.ServerConnection and nd.ServerConnection:IsValid() then pending = nd end
      elseif name == "GameNetDriver" then
        if not game or (nd.ServerConnection and nd.ServerConnection:IsValid()) then game = nd end
      end
    end
  end
  return game, pending
end

local function NetRole() -- "server" | "client" | "standalone"
  local nd = NetDrivers()
  if not nd then return "standalone" end
  local sc = nd.ServerConnection
  if sc and sc:IsValid() then return "client" end
  return "server"
end

local function Console(cmd)
  local pc = LocalPC()
  if not pc then P("no local PlayerController"); return end
  local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
  ksl:ExecuteConsoleCommand(pc, cmd, pc)
  P("console: " .. cmd)
end

local function GameInstance()
  local gi = FindFirstOf("UTS_GameInstance_C")
  if gi and gi:IsValid() then return gi end
  return nil
end

-- v0.5.5: a line on the screen, players do not see the log
local shownNow, shownText = nil, nil
local menu = nil             -- v0.14.0: menu.lua, when switched on
local cover = nil            -- v0.17.0: cover.lua, when switched on
local function Hide(w)
  -- after a map change the widget is gone and its address may belong to something else
  if w and w:IsValid() and w:GetClass():GetFName():ToString() == "UserWidget" then w:RemoveFromParent() end
end
local function Show(text, seconds, bad)
  Safe("Show", function()
    if cover and cover.Say(text, bad) then return end -- the loading screen lies above everything, the text stands on it
    if menu and menu.Say(text, bad) then return end -- in the main menu the place for it is under the line with the address
    Hide(shownNow)
    local w = StaticConstructObject(StaticFindObject("/Script/UMG.UserWidget"), GameInstance())
    w.WidgetTree = StaticConstructObject(StaticFindObject("/Script/UMG.WidgetTree"), w)
    local line = StaticConstructObject(StaticFindObject("/Script/UMG.TextBlock"), w.WidgetTree)
    w.WidgetTree.RootWidget = line
    line:SetText(FText(text))
    line:SetShadowOffset({ X = 2, Y = 2 }); line:SetShadowColorAndOpacity({ R = 0, G = 0, B = 0, A = 1 })
    w:SetVisibility(3) -- does not catch the mouse
    w:AddToViewport(100); w:SetPositionInViewport({ X = 60, Y = 830 }, false) -- between the menu buttons and the health bar
    shownNow, shownText = w, text
    After((seconds or 10) * 1000, function() Safe("Hide", function() if shownNow == w then Hide(w); shownNow = nil end end) end)
  end)
end

-- v0.5.4: behind the wheel PlayerController.Pawn is the car, so the own hero is remembered
local myHero = nil
local Seats = nil -- seats module, when switched on
local function LocalHero()
  local pc = LocalPC()
  local p = pc and pc.Pawn
  if p and p:IsValid() and p:GetClass():GetFName():ToString() == "BP_Hero_C" then myHero = p end
  return myHero and myHero:IsValid() and myHero or nil
end

-- v0.5.4: saving before the game has loaded the world overwrites it with an empty one
local function WorldReady()
  local spawners = FindAllOf("BP_ChunkSpawner_C") or {}
  for _, sp in ipairs(spawners) do if sp:IsValid() and not sp.LoadComplete then return false end end
  for _, w in ipairs(FindAllOf("WBP_LoadingScreen_C") or {}) do if w:IsValid() and w:IsInViewport() and not (cover and cover.Is(w)) then return false end end
  return #spawners > 0
end

local function SaveDir()
  return (os.getenv("LOCALAPPDATA") or "") .. "\\UnderTheSandREDUX\\Saved\\SaveGames\\"
end

-- ---------- direct connection by IP (v0.5.2) ----------
-- Steam P2P did not connect the two players, so by default the host listens on UDP 7777 (bIsLanMatch turns the
-- Steam driver into a plain IP driver) and the friend joins by IP. config.lua: Direct = false returns Steam P2P.
local DIRECT = cfg.Direct ~= false
local function AddressFile()
  return (os.getenv("LOCALAPPDATA") or "") .. "\\UnderTheSandREDUX\\Saved\\utscoop_host.txt"
end
local function ParseAddress(s)
  local ip, port = (s or ""):match("^%s*(%d+%.%d+%.%d+%.%d+)(:?%d*)%s*$")
  if not ip then return nil end
  for n in ip:gmatch("%d+") do if tonumber(n) > 255 then return nil end end
  if port ~= "" and not port:match("^:%d+$") then return nil end
  return ip .. port
end
local function ReadFile(path)
  local f = io.open(path, "rb"); if not f then return nil end
  local data = f:read("a"); f:close()
  return data
end
-- v0.6.0: the host may have several addresses (Radmin, Tailscale, home network), the friend's PC tries them in turn
local pick = 1              -- friend: number of the address that is tried now
local searchFrom, sentAt = nil, 0 -- friend: since when the mod looks for the host; when the engine was last told to open an address
local function HostAddresses()
  local out = {}
  for s in (ReadFile(AddressFile()) or ""):gmatch("%S+") do out[#out + 1] = ParseAddress(s) end
  return out
end
local function JoinTarget() -- nil when the friend has not entered the host's IP yet
  if DIRECT then local all = HostAddresses(); return all[pick] or all[1] end
  if cfg.HostSteamId and cfg.HostSteamId ~= "" then return "steam." .. cfg.HostSteamId end
  return nil
end

local function WriteFile(path, data) -- compares the result: the disk may be full
  local f = io.open(path, "wb"); if not f then return false end
  f:write(data); f:close()
  return ReadFile(path) == data
end
local function Open(target) sentAt = os.time(); Console("open " .. target) end
local function OpenHost(target) searchFrom = os.time(); Open(target) end
local function ReplaceFile(path, data) -- the game may be reading the slot, it must not see half a file
  local tmp = path .. ".tmp"
  local ok = WriteFile(tmp, data)
  if ok then
    os.remove(path)
    ok = os.rename(tmp, path) or WriteFile(path, data)
  end
  os.remove(tmp)
  return ok
end

-- v0.5.4: the game autosaves on the friend's PC too, so the co-op slot must be active before the host's map opens.
-- The first backup is kept: it is the friend's own world.
local function UseCoopSlot()
  local path = SaveDir() .. cfg.CoopSlot .. ".sav"
  local own = ReadFile(path)
  if own and not ReadFile(path .. ".bak") and not WriteFile(path .. ".bak", own) then
    os.remove(path .. ".bak") -- an incomplete backup must not pass for a good one next time
    P("cannot back up " .. cfg.CoopSlot .. " (disk full?), not joining"); return false
  end
  local gi = GameInstance()
  if not gi then P("no GameInstance, not joining"); return false end
  gi.CurrentSaveSlot = cfg.CoopSlot
  return true
end

-- ---------- network self-check (v0.5.3) ----------
-- Runs standard Windows tools in the background and writes a short result to the log. Changes nothing in the system.
local function DiagFile() return (os.getenv("LOCALAPPDATA") or "") .. "\\UnderTheSandREDUX\\Saved\\utscoop_diag.txt" end
local function RunDiag(cmds, waitMs, report)
  if not os.execute then P("check: not available"); return end
  local out = DiagFile()
  local old = io.open(out, "wb"); if old then old:close() end
  local body = "(" .. table.concat(cmds, " & ") .. " & echo ##END)"
  Safe("check", os.execute, 'start "" /b cmd /c "' .. body .. ' > "' .. out .. '" 2>&1"')
  After(waitMs, function() Safe("check", function()
    local f = io.open(out, "rb")
    local text = f and f:read("a") or ""
    if f then f:close() end
    if not text:find("##END", 1, true) then P("check: not finished in time, result may be incomplete") end
    report(text)
  end) end)
end
local function IPNumber(s)
  local a, b, c, d = s:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
  return a and (tonumber(a) << 24 | tonumber(b) << 16 | tonumber(c) << 8 | tonumber(d))
end
local VPN = { "26.0.0.0/8", "25.0.0.0/8", "100.64.0.0/10" } -- Radmin, Hamachi, Tailscale
local HOME = { "192.168.0.0/16", "10.0.0.0/8", "172.16.0.0/12" }
local function Covers(net, ip) -- "26.0.0.0/8", "26.0.0.0/255.0.0.0" or "26.0.0.0-26.255.255.255"
  local from, sep, to = net:match("^([%d.]+)([/-])([%d.]+)$")
  local a, b, n = IPNumber(from), IPNumber(to), IPNumber(ip)
  if sep == "-" then return a <= n and n <= b end
  local mask = b or 0xFFFFFFFF << (32 - tonumber(to)) & 0xFFFFFFFF
  return a & mask == n & mask
end
local function VPNOf(ip) for i, net in ipairs(VPN) do if Covers(net, ip) then return i end end end
local function Outside(ip) return not (VPNOf(ip) or Covers(HOME[1], ip) or Covers(HOME[2], ip) or Covers(HOME[3], ip)) end -- address on the internet
local VIRTUAL = { "vEthernet", "WSL", "VirtualBox", "VMware" } -- networks inside this PC, nobody can come in there
local function MyAddresses(text) -- from ipconfig; only the word IPv4 and the names of the adapters are the same in every language
  local vpn, home, open, adapter = {}, {}, {}, ""
  for line in text:gmatch("[^\r\n]+") do
    if line:match("^%S") then adapter = line end
    local ip = line:find("IPv4", 1, true) and line:match("%d+%.%d+%.%d+%.%d+")
    for _, word in ipairs(VIRTUAL) do if adapter:find(word, 1, true) then ip = nil end end
    -- v0.10.0: ZeroTier gives out addresses like those of a home network. After Radmin, before Tailscale (WireGuard is filtered in Russia)
    local rank = ip and (adapter:find("ZeroTier", 1, true) and 1.5 or VPNOf(ip))
    if rank then vpn[#vpn + 1] = ip; vpn[ip] = rank
    elseif ip and not Outside(ip) then home[#home + 1] = ip
    elseif ip and not ip:find("^169%.254%.") then open[#open + 1] = ip end -- v0.14.0: this PC stands on the internet itself
  end
  table.sort(vpn, function(a, b) return vpn[a] < vpn[b] end)
  return vpn, home, open
end
local function RuleAllows(rule, ip) -- by the numbers, the words depend on the language of Windows
  local limited = false
  for net in rule:gmatch("%d+%.%d+%.%d+%.%d+[/-][%d.]+") do
    limited = true
    if Covers(net, ip) then return true end
  end
  -- ZeroTier: ХОСТ_1 lets it in as the local subnet, a word without numbers in the same list
  if not VPNOf(ip) then for list in rule:gmatch("[^\r\n]*%d+%.%d+%.%d+%.%d+[/-][^\r\n]*") do
    for word in (list:match(":(.*)$") or ""):gmatch("[^,]+") do if not word:find("%d") then return true end end
  end end
  return not limited
end
-- v0.10.0: when another program holds UDP 7777, the engine silently takes 7778, and nobody finds the game there
local function WhoHoldsPort(udp, tasks)
  local names, holder, moved = {}, nil, false
  for name, pid in tasks:gmatch("([^\r\n]-)%s+(%d+) [^\r\n]+") do names[pid] = name end
  for port, pid in udp:gmatch(":(%d+)%s+%*:%*%s+(%d+)") do
    port = tonumber(port)
    if port == 7777 then holder = pid
    elseif port > 7777 and port < 7800 and (names[pid] or ""):find("^UnderTheSandREDUX") then moved = true end
  end
  return moved and holder and (names[holder] or "?") or nil
end
-- v0.14.0: opened with the button of the menu: the address goes to the clipboard, the host only has to send it
local function ClipFile() return (os.getenv("LOCALAPPDATA") or "") .. "\\UnderTheSandREDUX\\Saved\\utscoop_clip.txt" end
local function CopyAddress(ip, done)
  if not WriteFile(ClipFile(), ip) then done(false); return end
  RunDiag({ 'clip < "' .. ClipFile() .. '" && echo ##COPIED' }, 1500, function(t) os.remove(ClipFile()); done(t:find("##COPIED", 1, true) ~= nil) end)
end
local function HostCheck()
  RunDiag({ "echo ##PORT", "netstat -ano -p udp", "echo ##TASKS", "tasklist", "echo ##IP", "ipconfig", "echo ##FW", 'netsh advfirewall firewall show rule name=UTS-Coop' }, 8000, function(t)
    local port, ip, fw = t:match("##PORT(.-)##IP(.*)##FW(.*)$")
    if not port then P("check: no data"); return end
    local udp, tasks = port:match("^(.-)##TASKS(.*)$")
    local thief = udp and WhoHoldsPort(udp, tasks)
    P("check: game port UDP 7777 open: " .. (thief and "NO, it is held by " .. thief or port:find(":7777%f[%D]") and "YES" or "NO"))
    local vpn, home, open = MyAddresses(ip)
    local mine = table.concat(#vpn > 0 and vpn or home, " ")
    P("check: my addresses: VPN " .. table.concat(vpn, ", ") .. "; home " .. table.concat(home, ", "))
    local rule, closed = fw:find("UTS-Coop", 1, true), {}
    for _, a in ipairs(vpn) do if rule and not RuleAllows(fw, a) then closed[#closed + 1] = a end end
    P("check: firewall rule UTS-Coop: " .. (rule and "YES" or "NO") .. (#closed > 0 and ", but not for " .. table.concat(closed, ", ") or ""))
    if #AllRemotePCs() > 0 then return end
    local text = mine == "" and L("Сервер открыт, но VPN не включён: другу некуда подключаться.")
      or L("Сервер открыт. Друг вводит в консоли: coop ") .. mine
    if #vpn == 0 and mine ~= "" then text = text .. L("\nVPN не включён: этот адрес годится только внутри одной домашней сети.") end
    local wall = not rule and L("\nВ брандмауэре нет правила UTS-Coop, друг может не войти.")
      or #closed > 0 and L("\nБрандмауэр не пустит друга по адресу ") .. table.concat(closed, " ") or ""
    text = text .. wall
    if thief then text = L("Порт игры 7777 занят программой ") .. thief .. L(", друг не войдёт.\nЗакройте её и нажмите Ctrl+F5 ещё раз.") end
    local function Tell() -- not over the loading screen
      if NetRole() ~= "server" or #AllRemotePCs() > 0 then return end
      if WorldReady() then Show(text, 30) else After(1000, Tell) end
    end
    local give = vpn[1] or open[1]
    if thief or not (menu and menu.TakeCopy()) then Tell(); return end
    if not give then
      text = L("Сервер открыт, но VPN не включён: другу некуда подключаться.") .. L("\nВключите Radmin VPN, ZeroTier или Tailscale и нажмите Ctrl+F5.")
      Tell(); return
    end
    CopyAddress(give, function(copied)
      text = L("Адрес ") .. give .. (copied and L(" скопирован, отправьте его другу.") or L(": отправьте его другу."))
        .. (vpn[1] and "" or L("\nЭто ваш настоящий адрес, отправляйте только другу.")) .. wall
      Tell()
    end)
  end)
end
local whyNot = ""           -- friend: the reason on the screen
local function ShowFailed(why) Show(L("Не удалось войти к хосту. Ctrl+F9: ещё раз.\n") .. why, nil, true) end
local Waiting = nil         -- friend: function, true while the host has not answered
local function FriendCheck(hosts)
  whyNot = ""
  local cmds = { "echo ##IP", "ipconfig", "echo ##ZAPRET", "tasklist", "echo ##PING" }
  for i, a in ipairs(hosts) do hosts[i] = a:match("^[%d.]+"); cmds[#cmds + 1] = "ping -n 2 -w 1500 " .. hosts[i] end
  RunDiag(cmds, 4000 + 3500 * #hosts, function(t)
    local mine, tasks, ping = t:match("##IP(.-)##ZAPRET(.-)##PING(.*)$")
    if not mine then P("check: no data"); return end
    local vpn = MyAddresses(mine)
    local zapret = tasks:lower():find("winws", 1, true) -- winws.exe, since version 2 winws2.exe
    local _, replies = ping:gsub("TTL=", "")
    P("check: my VPN addresses: " .. (#vpn > 0 and table.concat(vpn, ", ") or "NONE"))
    P("check: zapret running: " .. (zapret and "YES" or "no"))
    P("check: ping to " .. table.concat(hosts, ", ") .. ": " .. replies .. "/" .. 2 * #hosts .. " replies")
    local common, kinds = false, {}
    for _, a in ipairs(vpn) do kinds[VPNOf(a) or 0] = true end
    for _, a in ipairs(hosts) do if not VPNOf(a) or kinds[VPNOf(a)] then common = true end end
    if not common then whyNot = L("У вас нет адреса VPN, как у хоста (") .. hosts[1] .. L("). Включите VPN и войдите в его сеть.")
    elseif replies == 0 and Outside(hosts[1]) then whyNot = L("Хост не отвечает: он ещё не открыл игру для друга или порт UDP 7777 закрыт на его роутере.")
    elseif replies == 0 then whyNot = L("Компьютер хоста не отвечает. Проверьте адрес и VPN у обоих.\nWindows иногда просто не отвечает на такую проверку, попробуйте ещё раз: Ctrl+F9.")
    else whyNot = L("Компьютер хоста на связи, но игра на нём молчит: хост ещё не открыл её для друга или мешает его брандмауэр.") end
    if zapret then whyNot = whyNot .. L("\nРаботает zapret: если связи не будет, добавьте адрес хоста в его исключения.") end
    if Waiting() then Show(whyNot) end
  end)
end

-- ---------- base64 + checksum ----------
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64DEC = {}
for i = 1, 64 do B64DEC[B64:byte(i)] = i - 1 end

local function b64enc(data)
  local out, n = {}, #data
  for i = 1, n, 3 do
    local a, b, c = data:byte(i, i + 2)
    local v = a * 65536 + (b or 0) * 256 + (c or 0)
    local c1 = (v >> 18) & 63; local c2 = (v >> 12) & 63; local c3 = (v >> 6) & 63; local c4 = v & 63
    out[#out + 1] = B64:sub(c1 + 1, c1 + 1) .. B64:sub(c2 + 1, c2 + 1)
      .. (b and B64:sub(c3 + 1, c3 + 1) or "=") .. (c and B64:sub(c4 + 1, c4 + 1) or "=")
  end
  return table.concat(out)
end

local function b64dec(s)
  local out = {}
  for i = 1, #s, 4 do
    local a, b, c, d = s:byte(i, i + 3)
    local v = B64DEC[a] * 262144 + B64DEC[b] * 4096 + (B64DEC[c] or 0) * 64 + (B64DEC[d] or 0)
    out[#out + 1] = string.char((v >> 16) & 255)
    if c ~= 61 then out[#out + 1] = string.char((v >> 8) & 255) end
    if d ~= 61 then out[#out + 1] = string.char(v & 255) end
  end
  return table.concat(out)
end

local function checksum(data)
  local h = 0
  for i = 1, #data do h = (h * 31 + data:byte(i)) & 0xFFFFFFFF end
  return h
end

-- ---------- message bus ----------
local WelcomedPC, helloPC, helloAt, helloCount = nil, nil, 0, 0
local refused = {}          -- controllers that do not play: another version of the mod, or a third player
local placedPC = nil        -- client: PlayerController that is already standing next to the host
local inCoop = false        -- friend: standing in the host's world
local Back = nil            -- friend: lost the host without wanting it, { till, next }
local function PCKey(pc) return pc:GetFullName() end
local Handlers = {}
local function On(kind, fn) Handlers[kind] = fn end
local Outbox = {}
local Silence = { ran = 0, tick = 0, said = 0 } -- v0.10.0: seconds without a packet from the other PC, see SilenceTick
local deaf = nil            -- friend: since when the host does not hear him; host: true while he does not hear the friend

local function SendToClients(msg) table.insert(Outbox, { to = "clients", msg = PREFIX .. msg }) end
local function SendToServer(msg) table.insert(Outbox, { to = "server", msg = PREFIX .. msg }) end
local function SendToOther(msg)
  if NetRole() == "standalone" then lists = {} end -- v0.20.0: the connection may be younger than the last search, and a lost word is not said again
  local role = NetRole()
  if role == "server" then SendToClients(msg) elseif role == "client" then SendToServer(msg) end
end

local function FlushOutbox()
  if Silence.ran >= 5 or deaf then return end -- nothing is confirmed now: the words wait here, not in the engine, which holds 256 and then closes the connection
  if NetRole() == "client" then -- v0.10.0: the host hears only a friend whom he has welcomed. Until then the messages wait
    local pc = LocalPC()
    if not pc or WelcomedPC ~= PCKey(pc) then return end
    if flying then return end -- v0.12.1: the engine sends nothing for him while he looks through the free camera
  end
  local n = 0
  while #Outbox > 0 and n < SEND_PER_TICK do
    local m = table.remove(Outbox, 1)
    if m.to == "clients" then
      for _, pc in ipairs(RemotePCs()) do pc:ClientMessage(m.msg, FName("UTS"), 0.0) end
    else
      local pc = LocalPC()
      if pc then pc:ServerChangeName(m.msg) end
    end
    n = n + 1
  end
end

local function Dispatch(raw, fromPC)
  if raw:sub(1, #PREFIX) ~= PREFIX then return end
  local body = raw:sub(#PREFIX + 1)
  local kind, rest = body:match("^([^|]+)|?(.*)$")
  local h = kind and Handlers[kind]
  if h then Safe("handler " .. kind, h, rest, fromPC) else P("unknown message: " .. body:sub(1, 60)) end
end

RegisterHook("/Script/Engine.PlayerController:ClientMessage", function(self, S)
  if NetRole() ~= "client" then return end
  Dispatch(S:get():ToString(), nil)
end)

RegisterHook("/Script/Engine.PlayerController:ServerChangeName", function(self, S)
  if NetRole() ~= "server" then return end
  local raw, pc = S:get():ToString(), self:get()
  if PCKey(pc) == friendKey or raw:sub(1, #PREFIX + 6) == PREFIX .. "HELLO|" then Dispatch(raw, pc) end
end)

-- ---------- world sync (host save -> friend coop slot -> rejoin) ----------
local Synced = false        -- client: already rejoined with the host's world, holds its number
local RejoinPending = false -- client: world received, but the rejoin has not succeeded yet
local Incoming = nil        -- client: { id, parts, total, size, sum, got, want, at, bad }
local Outgoing = nil        -- host: { id, enc, total, at }, one snapshot for the whole transfer
local worldId = os.time()  -- not from 1: after a restart of the host's game the numbers must not repeat
local worldData = nil       -- client: the downloaded world, until he has come in with it

-- v0.5.4: the world as it is now, not as it was at the last save. The host is saved outside his car, otherwise the
-- friend would load that world as its driver. The host's own slot is not touched.
local SHARE = "UTSR_CoopShare"
local function SnapshotWorld()
  local sc, hero = FindFirstOf("BP_SaveController_C"), LocalHero()
  if not (sc and sc:IsValid() and hero) then return nil end
  local slot, car = sc.CurrentSaveSlot:ToString(), hero.ImInCar
  local ok, err = pcall(function()
    sc.CurrentSaveSlot = SHARE
    hero.ImInCar = nil
    sc:SavingGame()
  end)
  sc.CurrentSaveSlot = slot -- first: with the wrong slot the host's next saves would be lost
  pcall(function() hero.ImInCar = car end)
  if not ok then P("host: snapshot failed: " .. tostring(err)) end
  local path = SaveDir() .. SHARE .. ".sav"
  local data = ok and ReadFile(path) or nil
  os.remove(path)
  return data
end

local function HostSendSave()
  local gi = GameInstance()
  local slot = gi and gi.CurrentSaveSlot:ToString() or ""
  if slot == "" then P("host: CurrentSaveSlot is empty, cannot send world"); return end
  local data = SnapshotWorld() or ReadFile(SaveDir() .. slot .. ".sav")
  if not data then P("host: cannot read the save " .. slot); return end
  local enc = b64enc(data)
  local total = math.ceil(#enc / CHUNK)
  worldId = worldId + 1
  Outgoing = { id = worldId, enc = enc, total = total, at = os.time() }
  SendToClients("SAVEBEGIN|" .. worldId .. "|" .. total .. "|" .. #data .. "|" .. checksum(data))
  P(string.format("host: sending world %s (%d bytes, %d parts)", slot, #data, total))
end

-- v0.5.4: the friend asks for the next parts when the previous ones have arrived. While his game is frozen by
-- map loading nothing piles up on the host.
On("SAVEGET", function(rest)
  local id, from = rest:match("^(%d+)|(%d+)$")
  id, from = tonumber(id), tonumber(from)
  if not Outgoing or id ~= Outgoing.id or from < 1 then return end
  Outgoing.at = os.time()
  for i = from, math.min(from + WINDOW - 1, Outgoing.total) do
    SendToClients("SAVECHUNK|" .. id .. "|" .. i .. "|" .. Outgoing.enc:sub((i - 1) * CHUNK + 1, i * CHUNK))
  end
  if from + WINDOW > Outgoing.total then P("host: world sent") end
end)

local function RequestParts(again)
  if again then Incoming.want = Incoming.got end
  Incoming.at = os.time()
  while Incoming.want < math.min(Incoming.got + 2 * WINDOW, Incoming.total) do
    SendToServer("SAVEGET|" .. Incoming.id .. "|" .. (Incoming.want + 1))
    Incoming.want = math.min(Incoming.want + WINDOW, Incoming.total)
  end
end

On("SAVEBEGIN", function(rest)
  if refused[PCKey(LocalPC())] then return end -- a host with another version
  local id, total, size, sum = rest:match("^(%d+)|(%d+)|(%d+)|(%d+)$")
  Incoming = { id = tonumber(id), parts = {}, total = tonumber(total), size = tonumber(size), sum = tonumber(sum), got = 0, bad = 0 }
  P("receiving host world: " .. total .. " parts")
  Show(L("Загружаю мир хоста. Игра загрузит его дважды."))
  RequestParts(true)
end)

local function WorldReceived()
  local data = b64dec(table.concat(Incoming.parts))
  local ok = #data == Incoming.size and checksum(data) == Incoming.sum
  local worldId, bad = Incoming.id, Incoming.bad + 1
  if not ok and bad < 3 then
    P("world transfer corrupted, asking for it again")
    Incoming.bad, Incoming.parts, Incoming.got = bad, {}, 0
    RequestParts(true); return
  end
  Incoming = nil
  if not ok then P("world transfer corrupted 3 times, giving up"); Show(L("Мир хоста пришёл повреждённым. Ctrl+F9: ещё раз."), 20); return end
  if not UseCoopSlot() then return end
  if not ReplaceFile(SaveDir() .. cfg.CoopSlot .. ".sav", data) then
    P("cannot write " .. cfg.CoopSlot .. " (disk full?), stay on current world"); return
  end
  Synced = worldId
  RejoinPending, worldData = true, data
  P("host world saved to " .. cfg.CoopSlot .. ", rejoining...")
  local target = JoinTarget()
  if target then OpenHost(target) else P("no host address, press Ctrl+F9") end
end

On("SAVECHUNK", function(rest)
  local id, i, data = rest:match("^(%d+)|(%d+)|(.*)$")
  if not Incoming or tonumber(id) ~= Incoming.id or tonumber(i) ~= Incoming.got + 1 then return end -- old or repeated part
  Incoming.got = Incoming.got + 1
  Incoming.parts[Incoming.got] = data
  Incoming.at = os.time()
  if Incoming.got % 20 == 0 then
    P("world " .. Incoming.got .. "/" .. Incoming.total)
    if cover then cover.Say(L("Загружаю мир хоста: ") .. math.floor(100 * Incoming.got / Incoming.total) .. "%") end
  end
  if Incoming.got == Incoming.total then WorldReceived()
  elseif Incoming.want - Incoming.got <= WINDOW then RequestParts() end
end)

local function TransferTick()
  if Incoming and os.time() - Incoming.at >= 10 then
    P("no world data for 10 s (" .. Incoming.got .. "/" .. Incoming.total .. "), asking again")
    RequestParts(true)
  end
end

-- ---------- handshake ----------
-- v0.5.1: HELLO is sent only through the real (replicated) PlayerController and repeated until WELCOME.
local HELLO_EVERY = 4       -- seconds
local WorldSentTo = {}      -- host: PlayerControllers that already got the world

local MISMATCH = L("Разные версии мода: у %s %s, у вас %s.\nУ кого старее: перезапустите Steam и игру. Не помогло: запустите новую установку.")
local FULL = L("У хоста уже играет другой друг. Мод рассчитан на двоих.")
local tries = {}            -- host: how often somebody has said HELLO while the friend is here
local function Heard(pc)    -- host: when the last packet came from him, nil = this UE4SS build cannot tell
  local ok, at = pcall(function() return pc.NetConnection.LastReceiveTime end)
  return ok and type(at) == "number" and at or nil
end
local function Refuse(pc, word, why)
  refused[PCKey(pc)] = true
  pc:ClientMessage(PREFIX .. "WELCOME|" .. word, FName("UTS"), 0.0) -- he sees the reason on his screen
  -- a version before 0.10.0 does not leave by itself: without the menu he falls under the map and cannot read why
  After(3000, function() if pc:IsValid() then Safe("Refuse", function() pc:ClientReturnToMainMenu("") end) end end)
  After(5000, function() if pc:IsValid() then Kick(pc, why) end end)
end
On("HELLO", function(rest, fromPC)
  local sc = FindFirstOf("BP_SaveController_C")
  if sc and sc:IsValid() and not WorldReady() then return end -- the friend repeats HELLO
  local ver, has, number = rest:match("^([^|]*)|?([^|]*)|?(.*)$")
  local key = fromPC and PCKey(fromPC)
  if not key or refused[key] then return end
  P("friend connected, mod v" .. ver .. (ver == VERSION and "" or ("  MISMATCH, host has v" .. VERSION)))
  if ver ~= VERSION then -- v0.10.0: other versions speak another language, they would spoil the host's world
    Show(MISMATCH:format(L("друга"), ver, VERSION), 20)
    Refuse(fromPC, VERSION, "another version of the mod")
    return
  end
  if friendKey ~= key then
    local old = RemotePCs()[1]
    if old then
      local was, now = Heard(old), Heard(fromPC)
      if was and now and now - was < 10 then -- the friend is here and talks: this is a third player. Three HELLOs to be sure
        tries[key] = (tries[key] or 0) + 1
        if tries[key] >= 3 then Refuse(fromPC, "FULL", "the friend is here already, the mod is for two") end
        return
      end
      -- he says HELLO again in 4 s: until then the cars and the things have noticed that the old one has gone
      friendKey, friendHero = nil, nil
      Outbox = {} -- what waited for him is about the world before
      Kick(old, "the friend has come in anew, his old connection is dead"); return
    end
    friendKey, friendHero = key, nil
    for _, pc in ipairs(AllRemotePCs()) do -- he lost the line before his HELLO: that dead connection would leave a second hero here for 5 minutes
      local was, now = Heard(pc), Heard(fromPC)
      if PCKey(pc) ~= key and was and now and now - was >= 10 then Kick(pc, "it has been silent for 10 s and never said HELLO") end
    end
  end
  build.Meet(number)
  SendToClients("WELCOME|" .. VERSION .. "|" .. build.Mine())
  -- v0.5.6: the host may have died while the friend was loading, then the friend holds the world from before that
  local fresh = Outgoing and has == tostring(Outgoing.id) and os.time() - Outgoing.at < 600 -- an hour later the host has another world
  if cfg.SyncWorldOnJoin and not fresh then
    if WorldSentTo[key] then return end -- repeated HELLO, the world is already on its way
    WorldSentTo[key] = true
    HostSendSave()
  end
end)
On("WELCOME", function(rest)
  local ver, number = rest:match("^([^|]*)|?(.*)$")
  local pc = LocalPC()
  local key = pc and PCKey(pc) or "?"
  if WelcomedPC == key then return end
  WelcomedPC = key
  P(ver == "FULL" and "the host already plays with another friend" or "connected to host, host mod v" .. ver .. (ver == VERSION and "" or ("  MISMATCH, you have v" .. VERSION)))
  if ver ~= VERSION then
    refused[key] = true
    placedPC, inCoop, Back = nil, false, nil -- do not come back by himself: the answer would be the same
    local text = ver == "FULL" and FULL or MISMATCH:format(L("хоста"), ver, VERSION)
    Show(text); Console("disconnect")
    After(4000, function() Show(text, 20) end) -- the main menu is back by then
    return
  end
  build.Meet(number)
  if Synced then RejoinPending, worldData = false, nil end
end)

local function HelloTick()
  local pc = LocalPC()
  if not pc or pc:HasAuthority() then return end -- still loading, not the host's PlayerController yet
  local key = PCKey(pc)
  if key == WelcomedPC then return end
  if key ~= helloPC then
    helloPC, helloAt, helloCount = key, 0, 0
    if not RejoinPending then Synced = false end -- a new connection that the mod did not make itself: download the world
  end
  if os.time() - helloAt < HELLO_EVERY then return end
  helloAt = os.time()
  helloCount = helloCount + 1
  P("sending HELLO to host, try " .. helloCount)
  pc:ServerChangeName(PREFIX .. "HELLO|" .. VERSION .. "|" .. (Synced or "0") .. "|" .. build.Mine())
end

-- ---------- friend's place in the world (v0.5.4) ----------
-- The maps have no PlayerStart, so the friend appears at 0,0,0. The game switches movement on only for the first hero
-- it finds, which is the host's one on both PCs. A hero with inactive movement ignores the friend's moves on the server.
local respawn = false       -- client: "died", ask the host to place the hero again
local PlacedFor = {}        -- host: the same, by PlayerController

local function Walk(hero)
  hero.CharacterMovement:Activate(true)
  hero.CharacterMovement:SetComponentTickEnabled(true)
  hero.CharacterMovement:SetMovementMode(1, 0)
end

On("READY", function(again, fromPC)
  local host = LocalHero()
  local hero = fromPC and fromPC.Pawn
  if not (host and hero and hero:IsValid()) or not WorldReady() then return end -- the friend asks again
  local key = PCKey(fromPC)
  if again == "1" or not PlacedFor[key] then
    local at, turn = host:K2_GetActorLocation(), { Pitch = 0, Yaw = host:K2_GetActorRotation().Yaw, Roll = 0 } -- v0.12.1: not the lean of the car the host sits in
    local done = false
    local car = host:GetAttachParentActor()
    local seated = car and car:IsValid()
    -- in a car the host is lower than a standing hero, and the game does not let him out while the friend blocks the door
    for _, d in ipairs(seated and { 300, 500 } or { 150, 300, 500 }) do
      for _, o in ipairs({ { d, 0 }, { -d, 0 }, { 0, d }, { 0, -d } }) do
        done = done or hero:K2_TeleportTo({ X = at.X + o[1], Y = at.Y + o[2], Z = at.Z + (seated and 140 or 20) }, turn)
      end
    end
    if not done then P("no free place next to you, step aside"); return end
    PlacedFor[key] = true
    Walk(hero)
    if Seats then Seats.Tell() end
    if cfg.TwoCars ~= false then require("convoy").Placed(WorldSentTo[key]) end
    local warning = build.Warning()
    P("friend placed next to you"); Show(L("Друг подключился.") .. (warning and "\n" .. warning or ""), warning and 20)
  end
  SendToClients("PLACED")
end)
On("PLACED", function()
  local pc, hero = LocalPC(), LocalHero()
  if not hero or placedPC == PCKey(pc) then return end
  placedPC, respawn = PCKey(pc), false
  Walk(hero)
  P("you are next to the host")
  local waits = cfg.SyncWorldOnJoin and (RejoinPending or not Synced) -- the world is still to come, the text about it would take the place of this one
  local warning = not waits and build.Warning()
  if warning then Show(warning, 20) end
end)
local function PlaceTick() -- repeated until PLACED arrives
  local pc = LocalPC()
  if not pc or pc:HasAuthority() or Incoming then return end
  local key = PCKey(pc)
  if respawn and Seats and Seats.Leave() then return end -- leave the car first
  if key == WelcomedPC and key ~= placedPC and WorldReady() then SendToServer("READY|" .. (respawn and "1" or "0")) end
end

-- ---------- friend's own hero (v0.5.4) ----------
-- The game is written for one hero: GetHero returns the first one in the world, on the friend's PC that is the host.
-- Items, cars, HUD and saving then work with the wrong hero, so on the friend's PC the answer is replaced.
local GET_HERO = "/Game/_WORK/FUNC_Casts.FUNC_Casts_C:GetHero"
local GET_STATE = "/Game/_WORK/FUNC_Casts.FUNC_Casts_C:GetHeroState"
local CHANGE_HEALTH = "/Game/_HERO/PS_HeroState.PS_HeroState_C:ChangeHealth"
local ZONE_LEFT = "/Game/_OBJECTS/Radioactivity/BP_RadioactivityZone.BP_RadioactivityZone_C:BndEvt__BP_Radioactivity_OuterRadius_K2Node_ComponentBoundEvent_1_ComponentEndOverlapSignature__DelegateSignature"
local ownHero, ownState = nil, nil -- ownState: only while this PC is a client
local friendState = {}  -- host: address of the friend's hero -> his PlayerState
local damageRate = 1
local settingsFor = nil -- the hero that already has this player's settings
local hookedAt = {}

local notThere = {}
local function HookOnce(path, fn, after) -- hooks again when the game has reloaded the blueprint
  local f = StaticFindObject(path)
  if not f:IsValid() then -- v0.13.0: said once, after an update of the game one sees what has got another name
    if not notThere[path] and WorldReady() then notThere[path] = true; P("the game has no function " .. path) end
    return
  end
  if hookedAt[path] == f:GetAddress() then return end
  if after then RegisterHook(path, fn, after) else RegisterHook(path, fn) end
  hookedAt[path] = f:GetAddress()
end

local function GiveOwnHero(_, _, out)
  local hero = Seats and Seats.Hands or ownHero
  if hero and hero:IsValid() then out:set(hero) end
end

-- Zero health makes the game open the friend's own world. Its damage rate is held at 0 and the damage is counted here.
local function OnChangeHealth(self, value)
  local s, v = ownState, value:get()
  if not s or not s:IsValid() or self:get():GetAddress() ~= s:GetAddress() then return end
  if v >= 0 or s.GS_DamageRate ~= 0 then return end
  local left = s.StatHealth + v * damageRate
  if left > 1 then s.StatHealth = left; return end
  s.StatHealth, s.StatHungry, s.StatThirst, s.StatSleep = 50, 50, 50, 50 -- the same values as after a death in the game
  if not respawn then P("you died, going back to the host") end
  placedPC, respawn = nil, true
end

-- GetHeroState always answers with the state of player 0: the host would be hurt when the friend falls.
-- v0.11.2: broken glass in a window asks for it whoever is in it, both would be hurt. Without an answer the game does nothing.
-- shortcut: both in one window at once, each is hurt twice; the hook runs after the function and cannot tell whose touch it was.
local function GiveState(_, ctx, out)
  local caller = (ownHero or next(friendState)) and ctx:get()
  if not (caller and caller:IsValid()) then return end
  local state = friendState[caller:GetAddress()]
  if state and state:IsValid() then out:set(state)
  elseif caller:GetClass():GetFName():ToString() == "BP_Glass_C" and ownHero and ownHero:IsValid() and not caller:IsOverlappingActor(ownHero) then out:set(nil) end
end

-- v0.11.2: a radiation zone stops when anyone leaves it: the one who stays in it had no harm and no sound any more
local function StaysInZone(zone, _, who)
  zone = zone:get()
  if ownHero and ownHero:IsValid() and who:get():GetAddress() ~= ownHero:GetAddress() and zone.OuterRadius:IsOverlappingActor(ownHero) then
    StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):K2_UnPauseTimer(zone, "HeroInZone")
  end
end

local function FriendStateTick()
  friendState = {}
  local role = NetRole()
  if role == "standalone" then return end
  HookOnce(GET_STATE, GiveState); HookOnce(ZONE_LEFT, StaysInZone)
  if role ~= "server" then return end
  for _, pc in ipairs(AllRemotePCs()) do -- from the first moment, he falls while his PC is still loading
    local hero, state = pc.Pawn, pc.PlayerState
    if hero and hero:IsValid() and state and state:IsValid() then friendState[hero:GetAddress()] = state end
  end
end

local function OwnHeroTick()
  if NetRole() == "server" then -- the engine does not promise to find the host's hero first
    ownHero, ownState = LocalHero(), nil
    HookOnce(GET_HERO, GiveOwnHero)
    return
  end
  local pc = NetRole() == "client" and LocalPC() or nil
  local hero, state = pc and LocalHero(), pc and pc.PlayerState
  if not (hero and state and state:IsValid()) or pc:HasAuthority() then ownHero, ownState = nil, nil; return end
  ownHero, ownState = hero, state
  HookOnce(GET_HERO, GiveOwnHero)
  HookOnce(CHANGE_HEALTH, OnChangeHealth)
  if hookedAt[GET_HERO] and settingsFor ~= hero:GetAddress() then
    settingsFor = hero:GetAddress()
    GameInstance():ApplySettings() -- the game has given the field of view and head bob to the host's hero
  end
  if state.GS_DamageRate ~= 0 then damageRate = state.GS_DamageRate; state.GS_DamageRate = 0 end
  -- references that the game took before the friend's hero had arrived from the host
  pc.refHero, state.refHero = hero, hero
  for _, zone in ipairs(FindAllOf("BP_RadioactivityZone_C") or {}) do if zone:IsValid() then zone.refHero = hero end end
  local save = FindFirstOf("BP_SaveController_C")
  if save and save:IsValid() then save.refHero, save.refHeroState = hero, state end
  local hud = pc:GetHUD()
  local w = hud and hud:IsValid() and hud.widGameMain
  if w and w:IsValid() then w.refHero, w.refHeroState = hero, state; w:UpdateStats(); w:UpdateMoney() end
end

-- v0.5.6: once in 68 loads the game did not load the settings of the world: no damage, no hunger, no fuel use.
-- The same two functions that the game calls itself, the second one adds the bonus of the hero's class.
local settingsChecked = nil -- PlayerState
local function WorldSettingsTick()
  local pc = NetRole() ~= "standalone" and LocalPC()
  local s = pc and pc.PlayerState
  if not (s and s:IsValid() and WorldReady()) or settingsChecked == PCKey(pc) then return end
  settingsChecked = PCKey(pc)
  if s.GS_ThirstRate == 0 and s.GS_StarveRate == 0 and s.GS_FatigueRate == 0 then
    s:LoadGameplaySettings(); s:Loaded()
    -- v0.6.1: the cars and their parts have copied the zeros while loading: no fuel use, no wear
    for _, car in ipairs(FindAllOf("Vehicle_DemoBase_C") or {}) do if car:IsValid() then car["Calculate Consumtions"](car) end end
    -- (not with their function Loaded: a trunk door opens or closes there)
    for class, rate in pairs({
      _ITEM_AttachedComp_parent_C = { "GameplaySettings_DamageRate", s.GS_CarPartsDamageRate },
      _ITEM_Engine_parent_C = { "GameplaySetting_OilConsumption", s.GS_EngineOilConsumption },
      _ITEM_Radiator_parent_C = { "WaterConsumptionRate", s.GS_EngineWaterConsumption },
    }) do
      for _, part in ipairs(FindAllOf(class) or {}) do if part:IsValid() then part[rate[1]] = rate[2] end end
    end
    P(string.format("the game has not loaded the settings of this world, loaded again: thirst %.2f", s.GS_ThirstRate))
  end
end

local takenCars = {} -- v0.12.0, friend: cars of the host that already have the parts of a local one. Of two cars of a model each gets its own
local waitingCars = {} -- friend: address of a local car -> since when it waits for the host's one
-- v0.5.6: actors of the old world must not be touched after it is gone
if RegisterLoadMapPreHook then
  RegisterLoadMapPreHook(function()
    -- the game may have autosaved the friend's old world over the downloaded one while the host was answering
    if worldData then Safe("worldData", ReplaceFile, SaveDir() .. cfg.CoopSlot .. ".sav", worldData) end
    myHero, ownHero, ownState, friendState = nil, nil, nil, {}
    Outgoing, WorldSentTo, PlacedFor, settingsChecked = nil, {}, {}, nil
    friendKey, friendHero, refused, tries = nil, nil, {}, {}
    Outbox = {} -- they were about the old world
    settingsFor, waitingCars, takenCars = nil, {}, {}
    require("mirror").Forget()
    if Seats then Seats.Forget(); require("players").Forget(); require("items").Forget(); require("purse").Forget(); require("convoy").Forget(); require("contact").Forget(); require("jam").Forget(); require("keys").Forget(); require("autosave").Forget(); require("gestures").Forget()
      require("night").Forget(); require("lights").Forget(); require("idle").Forget(); require("dash").Forget() end
    require("parts").Forget()
    require("help").Forget()
    if menu then menu.Forget() end
    if cover then cover.Forget() end
    lists = {} -- even IsValid() is not to be asked of what a closed world leaves behind
  end)
end

-- ---------- connection log (v0.5.1) ----------
local Try = nil             -- client: { start, first, answered, said, driver, ran, tick }
local function DriverId(nd) local ok, id = pcall(function() return nd:GetAddress() end); return ok and id end
local function LastPacket(nd) -- nil when this UE4SS build cannot read the value
  local ok, v = pcall(function() return nd.ServerConnection.LastReceiveTime end)
  return ok and type(v) == "number" and v or nil
end
local function Answer() if Try.first == nil then return "unknown" end; return Try.answered and "yes" or "no" end
local Lost                  -- function: the friend is coming back by himself
Waiting = function() return Try and not Try.answered end
-- 12 s for an address that is silent, then the next one. v0.10.0: with one address the same again: every "open" takes a new
-- port, and filters on the way often cut off just one pair of ports. One that has answered and then falls silent for 25 s is
-- tried again itself: the host's PC may be slow, nothing is lost by it.
local SILENT, STOPPED, SEARCH = 12, 25, 180
local function NextAddress()
  local gi = GameInstance()
  if gi and gi.CurrentSaveSlot:ToString() ~= cfg.CoopSlot then searchFrom = nil; P("net: another file is chosen in the menu, the search stops"); return end
  if os.time() - searchFrom >= SEARCH then P("net: no address answers"); Console("disconnect"); return end
  local same = Try.answered or #HostAddresses() == 1
  if not same then pick = pick % #HostAddresses() + 1 end
  Try = nil
  local why = Lost() and L("Связь с хостом потеряна. Возвращаюсь к нему.") or whyNot
  if why ~= "" then Show(why) end -- the search takes up to 3 minutes, without a text it looks like a hang
  P("net: silence, trying " .. (same and "again from another port" or "the next address")); Open(JoinTarget())
end
local function KeepAddress() -- the address that worked goes first
  local all = HostAddresses()
  if pick > 1 and all[pick] then
    table.insert(all, 1, table.remove(all, pick))
    ReplaceFile(AddressFile(), table.concat(all, " "))
  end
  pick = 1
end
-- v0.10.0: the game's own 60 s are too short for a slow PC that loads the map. Until now only a block in Engine.ini changed that.
local FRIEND_WAITS, HOST_WAITS = 120, 300
local function Patience(nd, seconds) if nd and nd.InitialConnectTimeout < seconds then nd.InitialConnectTimeout = seconds end end
-- v0.10.0: silence. Only seconds in which the own game runs are counted: a game that loads a map hears nothing.
local Join                  -- function, below
local carsMute = false      -- friend: his cars say nothing now
-- Inside a VPN a new port changes nothing, the filters on the way see only the VPN: the line comes back by itself. At 60 s the engine gives up.
local function GiveUpAfter()
  local ip = (HostAddresses()[pick] or ""):match("^[%d.]+")
  return ip and Outside(ip) and STOPPED or 55
end
local function SilenceTick(game)
  local role, friend = NetRole(), RemotePCs()[1]
  local conn = role == "client" and inCoop and game and game.ServerConnection or role == "server" and friend and PlacedFor[PCKey(friend)] and friend.NetConnection
  local last = conn and conn:IsValid() and conn.LastReceiveTime
  if type(last) ~= "number" or last ~= Silence.last then Silence = { last = last, ran = 0, tick = os.time(), said = Silence.said }
  else Silence.ran, Silence.tick = Silence.ran + math.min(os.time() - Silence.tick, 1), os.time() end
  if role == "server" then
    local now = Silence.ran >= 3 or nil
    -- the way from the host may still be open: the friend cannot notice by himself that nothing of his arrives
    if now ~= deaf and friend then friend:ClientMessage(PREFIX .. "DEAF|" .. (now and 1 or 0), FName("UTS"), 0.0) end
    deaf = now
  elseif not conn then deaf = nil end
  local quiet = math.max(Silence.ran, role == "client" and deaf and os.time() - deaf + 3 or 0)
  if role == "client" and Seats and (quiet >= 3 or carsMute) then carsMute = quiet >= 3; Seats.CarsTalk(not carsMute) end
  if quiet == 0 then Silence.said = 0 end
  if quiet - Silence.said >= 5 then
    Silence.said = quiet
    P("net: no packets for " .. quiet .. " s" .. (Silence.ran == 0 and ", the host does not hear me" or ""))
    Show((role == "client" and L("Нет ответа от хоста ") or L("Нет ответа от друга ")) .. quiet .. L(" с"), 5)
  end
  -- a router or a filter on the way has dropped this pair of ports: a new "open" takes a new one, the host then lets the old one go
  if role == "client" and quiet >= GiveUpAfter() then
    Silence.ran, Silence.said, deaf = 0, 0, nil
    P("net: coming back from a new port"); Join(true)
  end
end
On("DEAF", function(yes) deaf = yes == "1" and os.time() or nil end)
local lastClients = 0       -- host: number of incoming connections
local hostSince, hostSaid, everClient = nil, 0, false -- host: heartbeat, proves that the server is alive
local openedFrom = nil      -- host: his controller when he pressed Ctrl+F5; another one = the new world is there
local function ConnTick()
  local game, pending = NetDrivers()
  Patience(pending, FRIEND_WAITS)
  if not pending then Safe("Silence", SilenceTick, game) end
  Patience(game, game and game.ServerConnection and game.ServerConnection:IsValid() and FRIEND_WAITS or HOST_WAITS)
  if pending then
    local last = LastPacket(pending)
    if Try and Try.driver ~= DriverId(pending) then Try = nil end -- "coop" or Ctrl+F9 once more while connecting
    if not Try then
      Try = { start = os.time(), first = last, answered = false, said = 0, driver = DriverId(pending), ran = 0, last = last, quiet = 0, tick = os.time(), looks = 0 }
      if not UseCoopSlot() then Try.own = true; Console("disconnect") end -- also covers a plain "open <IP>"
      pending.ResolutionConnectionTimeout = FRIEND_WAITS -- 20 s is too short for a slow PC
      P(string.format("net: connecting to host... (timeouts %.0f / %.0f s)", pending.InitialConnectTimeout, pending.ConnectionTimeout))
    end
    Try.looks = Try.looks + 1
    if last ~= Try.last then Try.last, Try.quiet = last, Try.ran end
    if Try.looks == 2 then Try.first = last end -- the engine itself sets this time once right after the start
    if last and Try.first and last ~= Try.first and not Try.answered then
      Try.answered = true
      P("net: host ANSWERED after " .. (os.time() - Try.start) .. " s")
    end
    local waited = os.time() - Try.start
    Try.ran, Try.tick = Try.ran + math.min(os.time() - Try.tick, 1), os.time() -- without the seconds when the friend's own game stood still
    if waited - Try.said >= 5 then
      Try.said = waited
      P("net: waiting " .. waited .. " s, answer from host: " .. Answer())
    end
    if searchFrom and Try.first and Try.ran - (Try.answered and Try.quiet or 0) >= (Try.answered and STOPPED or SILENT) then NextAddress() end
  elseif Try then
    local waited = os.time() - Try.start
    local ok = game and game.ServerConnection and game.ServerConnection:IsValid()
    if ok then P("net: CONNECTED after " .. waited .. " s, loading host map"); if searchFrom then KeepAddress() end
    else
      P("net: FAILED after " .. waited .. " s, answer from host: " .. Answer())
      local why = Try.answered and "" or whyNot
      if waited <= 3 and not Try.own then -- v0.16.0: the engine turns another version of the game away by itself, in the first second and without a word
        P("net: refused at once, most likely the host has another version of the game")
        whyNot = L("Хост отказал: похоже, разные версии игры. Обновите её в Steam у обоих."); why = whyNot
      end
      -- the engine goes back to the main menu now, a text shown before that would be lost
      if not Lost() then After(3000, function() if not Try and NetRole() ~= "client" then ShowFailed(why) end end) end
    end
    Try, searchFrom = nil, nil
  end
  local n = 0
  if game and not (game.ServerConnection and game.ServerConnection:IsValid()) then n = #game.ClientConnections end
  if n ~= lastClients then
    P("net: incoming connections " .. lastClients .. " -> " .. n)
    lastClients = n
    if n > 0 then everClient = true end
  end
  if NetRole() == "server" then
    local pc = openedFrom and LocalPC()
    if pc and PCKey(pc) ~= openedFrom then openedFrom, hostSince = nil, nil end -- look at the port again, he may have closed the program that held it
    if not hostSince then
      hostSince, hostSaid, everClient = os.time(), 0, false
      if DIRECT then HostCheck() end
    end
    local up = os.time() - hostSince
    if n == 0 and up - hostSaid >= 30 then
      hostSaid = up
      P("net: hosting " .. up .. " s, server is alive, " .. (everClient and "friend is not connected now" or "nobody has reached it yet"))
    end
  else
    hostSince = nil
  end
end

-- ---------- pause and time of day (v0.6.0) ----------
-- The pause menu stops the whole server, the friend's world would freeze with it.
local pausedAlone = false   -- the host opened the menu before the friend came
RegisterHook("/Script/Engine.GameplayStatics:SetGamePaused", function(_, _, paused)
  if NetRole() ~= "server" then return end
  if #AllRemotePCs() > 0 then paused:set(false) end -- also while he is still loading
  pausedAlone = paused:get()
end)
local function UnpauseTick()
  if not pausedAlone or NetRole() ~= "server" or #AllRemotePCs() == 0 then return end
  pausedAlone = false
  StaticFindObject("/Script/Engine.Default__GameplayStatics"):SetGamePaused(LocalPC(), false)
end
-- Each PC has its own clock, and sleep moves only the clock of the player who sleeps. The host's clock is the right one.
local function Sky() local w = FindFirstOf("BP_StylizedWeather_C"); return w and w:IsValid() and w or nil end
local timeSentAt = 0
-- v0.7.0: when an hour begins, each PC draws its weather from the same list. The host draws one hour ahead and tells the friend.
local Drawn, last = {}, nil  -- hour -> place in the list; its last place
local hourSeen = nil
local function WeatherList(w) last = #w.RaffleWeatherArray - 1; hourSeen = hourSeen or w.CurrentHour end
RegisterHook("/Script/Engine.KismetMathLibrary:RandomIntegerInRange", function(_, min, max)
  if not last or max:get() ~= last or min:get() ~= 0 then return end
  local w = Sky()
  if not w or w.CurrentHour == hourSeen then return end -- the game draws the weather first thing in a new hour, everything else is not ours
  hourSeen = w.CurrentHour
  local place = NetRole() ~= "standalone" and Drawn[hourSeen]
  if place then min:set(place); max:set(place) end
end)
local function TimeTick()
  if NetRole() ~= "server" or #RemotePCs() == 0 then return end
  local w = Sky()
  if not w then return end
  WeatherList(w)
  local now, after = w.CurrentHour, (w.CurrentHour + 1) % 24
  if not Drawn[after] then Drawn = { [now] = Drawn[now], [after] = math.random(0, last) } end
  if w.TimePlayRate ~= 1 then timeSentAt = 0; return end -- he sleeps, the time goes out when he wakes up
  if os.time() - timeSentAt < 10 then return end
  timeSentAt = os.time()
  if Seats then require("night").Tell() end
  SendToClients("TIME|" .. w.CurrentHour .. "|" .. w["Current Minute"] .. "|" .. w["Before Weather"] .. "|" .. (Drawn[now] or -1) .. "|" .. Drawn[after])
end
On("TIME", function(rest)
  local w = Sky()
  local hour, minute, weather, place, nextPlace = rest:match("^(%d+)|(%d+)|(%d+)|(%-?%d+)|(%d+)$")
  if not (w and hour and placedPC) or w.TimePlayRate ~= 1 then return end -- before that the game may still load its own time
  WeatherList(w)
  Drawn = { [tonumber(hour)] = place ~= "-1" and tonumber(place) or nil, [(hour + 1) % 24] = tonumber(nextPlace) }
  local late = math.abs(hour * 60 + minute - w.CurrentHour * 60 - w["Current Minute"])
  local other = tonumber(hour) == w.CurrentHour and tonumber(minute) > 15 and w["Current Minute"] > 15 and tonumber(weather) ~= w["Before Weather"]
  if math.min(late, 1440 - late) > 3 or other then
    w["Time Skip"](w, tonumber(hour), tonumber(minute), tonumber(weather))
    require("night").Look() -- v0.13.0: the sky of the other weather is still light, not one picture of it
    P("time of the host: " .. hour .. ":" .. minute)
  end
end)

-- ---------- mirrored interactions (v0.4) ----------
local mirror = require("mirror")
mirror.Init({
  P = P, Safe = Safe, On = On, After = After, NetRole = NetRole, LocalPC = LocalPC, LocalHero = LocalHero,
  Placed = function() local pc = LocalPC(); return pc ~= nil and placedPC == PCKey(pc) end,
  Send = SendToOther,
})

-- ---------- seats & driving (v0.5) ----------
-- v0.6.0: the game shows the host's trailer to the friend but not its movement
local function FixTrailers()
  for _, trailer in ipairs(FindAllOf("Vehicle_Demo_TrailerBase_C") or {}) do
    if trailer:IsValid() then
      local tell = not (Seats and (Seats.TrailerNet(trailer) or Seats.FriendTows(trailer))) -- v0.17.0: the plugin tells it, else the engine
      if trailer.bReplicateMovement ~= tell then trailer:SetReplicateMovement(tell) end
    end
  end
end
require("parts").Init({ P = P })
build.Init({ P = P, L = L })
if cfg.Seats ~= false then
  Seats = require("seats")
  local api = {
    P = P, Safe = Safe, On = On, All = All, cfg = cfg, LocalHero = LocalHero, GameLoop = GameLoop, After = After,
    NetRole = NetRole, LocalPC = LocalPC, RemotePCs = RemotePCs, FriendHero = FriendHero, FixTrailers = FixTrailers, HookOnce = HookOnce, Show = Show, L = L,
    Showing = function() return shownNow and shownText end, -- v0.20.0: what he reads now
    Placed = function() local pc = LocalPC(); return pc ~= nil and placedPC == PCKey(pc) end,
    Send = SendToOther,
  }
  Seats.Init(api)
  api.Driver, api.OtherSeat, api.OtherHero = Seats.Driver, Seats.OtherSeat, Seats.OtherHero
  require("players").Init(api) -- v0.7.0: the players see each other
  api.Seats = Seats
  require("items").Init(api) -- v0.8.0: the same things around both
  api.ReadFile, api.ReplaceFile = ReadFile, ReplaceFile
  api.Dir = function() return (os.getenv("LOCALAPPDATA") or "") .. "\\UnderTheSandREDUX\\Saved\\" end
  api.Slot = function() local gi = GameInstance(); return gi and gi.CurrentSaveSlot:ToString() or "" end
  require("help").Init(api) -- v0.20.0: the sign with the key and the list of keys
  require("keys").Init(api) -- v0.19.0: the keys of the money and of the gestures
  if cfg.Gestures ~= false or cfg.Smoke ~= false then require("gestures").Init(api) end
  require("purse").Init(api) -- v0.9.0: the friend's own money and needs
  if cfg.TwoCars ~= false then require("convoy").Init(api) end -- v0.12.0: two cars through the tunnel
  if cfg.CarContact ~= false then require("contact").Init(api) end -- v0.12.0: two cars run into each other
  api.WorldReady, api.Console = WorldReady, Console
  api.SaveDir = SaveDir
  api.FriendComing = function() for _, pc in ipairs(AllRemotePCs()) do if not PlacedFor[PCKey(pc)] then return true end end return false end
  if cfg.AutoSaveMinutes ~= false and cfg.AutoSaveMinutes ~= 0 then require("autosave").Init(api) end -- v0.19.0
  require("night").Init(api) -- v0.13.0: a dark night, the same for both
  require("lights").Init(api) -- v0.13.0: longer headlights, weaker at night
  if cfg.MaxGraphics ~= false then require("graphics").Init(api) end -- v0.13.0: the highest level of the menu as it should be
  if cfg.SleepIdle ~= false then require("idle").Init(api) end -- v0.15.0: what nobody is near works less often
  if cfg.DashLight ~= false then require("dash").Init(api) end -- v0.15.1: the instruments of a car can be read at night
  if cfg.JamForBoth ~= false then require("jam").Init(api) end -- v0.17.0: a wheel is jammed for both or for nobody
  if cfg.LoadingScreen ~= false then -- v0.17.0: the friend sees the loading screen of the game while he comes in
    cover = require("cover")
    api.Here = function() return api.Placed() and not (RejoinPending or Incoming) end
    api.Rejoining = function() return RejoinPending end
    On("TRIP", function(what) cover.Trip(what) end)
    cover.Init(api)
  end
end

-- ---------- the game loads another map (v0.5.5) ----------
-- Death and a new biome open the map without "listen", so the server was gone and the friend was out.
Lost = function() return Back ~= nil end
RegisterHook("/Script/Engine.GameplayStatics:OpenLevel", function(_, _, level, _, options)
  local role, o = NetRole(), options:get():ToString()
  local reload = o == "ReturnToHouse" or o == "ChangeBiom"
  if role == "server" and reload then
    options:set(o .. "?listen" .. (DIRECT and "?bIsLanMatch" or ""))
    P("host: the game loads the map again, the server stays open")
    local pc = RemotePCs()[1] -- v0.17.0: straight to him, the queue would be gone with this world. The engine sends it before the map goes
    if pc then pc:ClientMessage(PREFIX .. "TRIP|" .. o, FName("UTS"), 0.0) end
  elseif role == "client" and reload and JoinTarget() then -- "finish the trip" in the friend's menu, his own world would open
    level:set(FName(JoinTarget())); options:set("")
    P("only the host can finish the trip, going back to him")
  else -- the player's own choice: main menu, another world
    if Seats and o == "NewGame" then require("purse").NewGame() end
    local add = menu and role == "standalone" and menu.Opens(level:get():ToString(), o) or o
    if add ~= o then options:set(add); P("host: the world is opened for the friend from the menu") end
    inCoop, Back = false, nil
    RejoinPending, worldData = false, nil -- if he plays File 3 alone, the download must not come over it later
  end
end)

-- The tunnel to the next biome works for anybody who drives in, on each PC on its own. The game takes along only the
-- car that the host drives himself. A car where he is a passenger, or that he has just left, would be lost with
-- everything in it. boxStartFade makes the screen dark on the way and never bright again.
local DRIVE_YOURSELF = L("Чтобы попасть в новый биом, хост должен сам сесть за руль.")
On("ZONE", function() Show(DRIVE_YOURSELF) end)
local function Dist(a, b)
  a, b = a:K2_GetActorLocation(), b:K2_GetActorLocation()
  return math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2)
end
local function CarNear(zone)
  for _, car in ipairs(FindAllOf("Vehicle_DemoBase_C") or {}) do
    if car:IsValid() and not car.bActorIsBeingDestroyed and Dist(zone, car) < 15000 then return true end
  end
  return false
end
local zoneSaid = false
local function ZoneTick()
  local role, hero = NetRole(), LocalHero()
  if role == "standalone" then return end
  local drives = false
  if role == "server" and hero then
    if Seats then drives = Seats.HostDrives() else drives = hero.ImInCar:IsValid() end
  end
  local block = false
  for _, zone in ipairs(FindAllOf("BP_ChangeBiom_C") or {}) do
    if zone:IsValid() and zone.boxTransit:IsValid() and zone.boxStartFade:IsValid() then
      local dist = hero and Dist(zone, hero) or math.huge
      local open = role == "server" and dist < 25000 and (drives or not CarNear(zone))
      if role == "server" and dist < 10000 and not open then block = true end
      for box, on in pairs({ [zone.boxTransit] = open and dist < 10000, [zone.boxStartFade] = open }) do
        local want = on and 1 or 0 -- 1 = query only
        if box:GetCollisionEnabled() ~= want then
          box:SetCollisionEnabled(want)
          if not on and dist < 30000 then LocalPC().PlayerCameraManager:StopCameraFade() end
        end
      end
    end
  end
  if block and not zoneSaid then
    P("to go to the next biome the host must drive the car himself")
    Show(DRIVE_YOURSELF); SendToClients("ZONE")
  end
  zoneSaid = block
end

-- ---------- join ----------
function Join(quiet)
  local target = JoinTarget()
  if not target then P("no host address: open the console (F10) and type: coop <host IP>"); return end
  if NetRole() == "server" then P("you are the host, joining is for the friend"); return end
  if not UseCoopSlot() then return end
  Synced = RejoinPending and Synced -- world already received, only the rejoin failed: do not download it again
  OpenHost(target)
  if DIRECT and not quiet then FriendCheck(HostAddresses()) end
end

-- ---------- periodic jobs ----------
local function FixCars()
  local cars = FindAllOf("Vehicle_DemoBase_C")
  if not cars then return end
  for _, car in ipairs(cars) do
    if car:IsValid() and not car.bReplicateMovement then
      car:SetReplicateMovement(true)
      P("replicating movement: " .. car:GetFName():ToString())
    end
  end
end

local function CarsAndTrailers()
  local all = FindAllOf("Vehicle_DemoBase_C") or {}
  for _, trailer in ipairs(FindAllOf("Vehicle_Demo_TrailerBase_C") or {}) do all[#all + 1] = trailer end
  return all
end

-- client: the save also spawns cars locally; the host's replicated cars replace them
-- v0.5.4: engine, battery, doors and hood are items, and items are not sent over the network. The friend's own copies
-- hang on his local car, so they move to the host's car before the local one is removed.
local function HostCarFor(car)
  local best, bestD = nil, nil
  local a = car:K2_GetActorLocation()
  for _, c in ipairs(FindAllOf(car:GetClass():GetFName():ToString()) or {}) do
    if c:IsValid() and not c:HasAuthority() and not c.bActorIsBeingDestroyed and not takenCars[c:GetFullName()] then
      local b = c:K2_GetActorLocation()
      local d = (a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2
      if not bestD or d < bestD then best, bestD = c, d end
    end
  end
  return best
end
local function MoveParts(from, to)
  for _, item in ipairs(FindAllOf("__ITEM_Parent_C") or {}) do
    local at = item:IsValid() and item:GetAttachParentActor()
    if at and at:IsValid() and at:GetAddress() == from:GetAddress() then
      local socket = item.NowAttachedToSocket -- not GetAttachParentSocketName: wheels hang on the car without a socket
      if socket:ToString() ~= "None" then item:AttachItem(to, to.VehicleMesh, socket); if Seats then Seats.Mounted(item) end end
    end
  end
end

-- the friend's local car stands exactly inside the host's one: when he is near, both get physics and throw each other into the air
local function GhostLocalCars()
  for _, car in ipairs(CarsAndTrailers()) do
    if car:IsValid() and car:HasAuthority() and not car.bActorIsBeingDestroyed and HostCarFor(car) then car:SetActorEnableCollision(false) end
  end
end

local function RemoveLocalCars()
  for _, car in ipairs(CarsAndTrailers()) do
    local mine = car:IsValid() and car:HasAuthority() and not car.bActorIsBeingDestroyed
    local hostCar = mine and HostCarFor(car)
    local since = mine and (waitingCars[car:GetAddress()] or os.time())
    if mine then waitingCars[car:GetAddress()] = since end
    if hostCar then
      local function move() MoveParts(car, hostCar) end
      if cfg.TwoCars ~= false then takenCars[hostCar:GetFullName()] = true end
      Safe("MoveParts", function() if Seats then Seats.WithHostHands(move) else move() end end)
    end
    if mine and (hostCar or os.time() - since >= 10) then
      waitingCars[car:GetAddress()] = nil
      P("client: removing local copy of " .. car:GetFName():ToString())
      car:K2_DestroyActor()
    end
  end
end

local function SmoothRemotePlayers()
  local heroes = FindAllOf("BP_Hero_C")
  if not heroes then return end
  for _, h in ipairs(heroes) do
    if h:IsValid() and not h:IsLocallyControlled() then
      -- v0.5.4: when the host sits in a car, his solid body pushes the car up on the friend's PC (1 = no physics)
      if NetRole() == "client" and ownHero and h:GetAddress() ~= ownHero:GetAddress() then h.CapsuleComponent:SetCollisionEnabled(1) end
      local cm = h.CharacterMovement
      if cm and cm:IsValid() and not cm:IsComponentTickEnabled() then cm:Activate(true) end -- v0.7.0: while loading, the game stops the first hero it finds, and that is the host's. v0.11.4: a hero that is not finished yet loses only the tick, not the active mark
      if cm and cm:IsValid() and cm.NetworkSmoothingMode ~= 2 then
        cm.NetworkSmoothingMode = 2
        P("smoothing remote player: " .. h:GetFName():ToString())
      end
    end
  end
end

local lastRole = "standalone"
local function SlowTick()
  local role = NetRole()
  if role ~= lastRole then
    P("net role: " .. lastRole .. " -> " .. role)
    if role == "client" then Back = nil
    elseif lastRole == "client" and inCoop then
      Back = { till = os.time() + 900, next = os.time() + 3 } -- the host may have to start his game again
      P("the connection with the host is lost, coming back to him (15 minutes)")
    end
    inCoop = false
    lastRole = role
    local gi = GameInstance(); if gi then P("save slot: " .. gi.CurrentSaveSlot:ToString()) end
  end
  if role == "server" and cfg.ReplicateCarMovement and cfg.Seats == false then Safe("FixCars", FixCars) end
  if role == "standalone" and not RejoinPending then Synced = false end -- left the host: download his world next time
  if role == "client" and Synced then Safe("RemoveLocalCars", RemoveLocalCars) end
  if role == "server" then
    Safe("FixTrailers", FixTrailers)
    Safe("Relevant", function() for _, h in ipairs(FindAllOf("BP_Hero_C") or {}) do if h:IsValid() then h.bAlwaysRelevant = true end end end)
  end
  if role ~= "standalone" and cfg.SmoothRemotePlayers then Safe("Smooth", SmoothRemotePlayers) end
  if role == "client" then HelloTick(); TransferTick(); PlaceTick() else Incoming = nil end
  if role == "client" and placedPC then inCoop = true end
  if Back and Try then Back.next = os.time() + 5 end
  if Back and not Try then
    local hero, gi = LocalHero(), GameInstance()
    local other = gi and gi.CurrentSaveSlot:ToString() ~= cfg.CoopSlot -- he has chosen a file of his own in the menu
    other = other or (hero and hero:HasAuthority())
    if os.time() > Back.till or other then
      Back = nil; P("not trying to come back any more, Ctrl+F9 = join")
      if not other then ShowFailed(whyNot) end
    elseif os.time() >= Back.next then
      Back.next = os.time() + 5
      Show(L("Связь с хостом потеряна. Возвращаюсь к нему.")); Join(true)
    end
  end
end

GameLoop(2000, function() Safe("SlowTick", SlowTick); Safe("Time", TimeTick) end)
GameLoop(500, function() Safe("ConnTick", ConnTick); Safe("Unpause", UnpauseTick); Safe("Zone", ZoneTick); Safe("OwnHero", OwnHeroTick); Safe("FriendState", FriendStateTick); Safe("WorldSettings", WorldSettingsTick) end)
GameLoop(100, function()
  if #Outbox > 0 then Safe("Outbox", FlushOutbox) end
  if (Synced or cfg.SyncWorldOnJoin) and NetRole() == "client" then Safe("GhostLocalCars", GhostLocalCars) end -- v0.17.0: also while the world is on its way: his old one has the same cars in the same places after a tunnel, and the game seats him at once (run278)
end)

-- ---------- hotkeys ----------
RegisterKeyBind(Key.F5, {ModifierKey.CONTROL}, function()
  ExecuteInGameThread(function()
    local sc = FindFirstOf("BP_SaveController_C")
    if sc and sc:IsValid() then
      if not WorldReady() then
        P("the world is still loading, press Ctrl+F5 again in a few seconds")
        Show(L("Мир ещё загружается. Нажмите Ctrl+F5 через несколько секунд.")); return
      end
      Safe("SavingGame", function() sc:SavingGame() end); P("host: game saved")
    end
    After(1500, function() openedFrom = LocalPC() and PCKey(LocalPC()); Console("open " .. cfg.ListenMap .. "?listen" .. (DIRECT and "?bIsLanMatch" or "")) end)
  end)
end)
RegisterKeyBind(Key.F9, {ModifierKey.CONTROL}, function() ExecuteInGameThread(function() Join() end) end)

local function JoinBy(list) -- saves the addresses and joins
  local addr = table.concat(list, " ")
  pick = 1
  if ReplaceFile(AddressFile(), addr) then P("host address saved: " .. addr) else P("cannot save host address") end
  if not DIRECT then P("Direct = false in config.lua, the address is ignored") end
  After(100, function() Join() end)
end
if cfg.MainMenu ~= false and DIRECT then -- v0.14.0
  menu = require("menu")
  menu.Init({
    P = P, L = L, GameLoop = GameLoop, LocalPC = LocalPC, ParseAddress = ParseAddress, JoinBy = JoinBy, MAP = cfg.ListenMap:match("[^/]+$"),
    SavedAddress = function() return table.concat(HostAddresses(), " ") end,
    Joining = function() return Try ~= nil or searchFrom ~= nil and os.time() - sentAt < 5 end,
    OwnBad = #ownBad > 0 and L("В файле utscoop_config.txt не поняты строки: %s. Они пропущены. Пример строки: NightLight = 0.2"):format(table.concat(ownBad, ", ")) or nil,
  })
end

-- console: "coop 26.1.2.3" saves the host's address (or several, with spaces) and joins; later Ctrl+F9 is enough
-- v0.13.0: "coop night 0.1 0.1" how light the ground and the sky are at night
RegisterConsoleCommandHandler("coop", function(_, params)
  if Seats and (params[1] or ""):lower() == "night" then
    local words = {}
    for i = 2, #params do words[#words + 1] = params[i] end
    require("night").Command(words)
    return true
  end
  local list = {}
  for i = 1, #params do
    list[i] = ParseAddress(params[i])
    if not list[i] then list = {}; break end
  end
  if #list == 0 then P("usage: coop <host IP>, for example: coop 26.1.2.3"); Show(L("Пример: coop 26.1.2.3")); return true end
  JoinBy(list)
  return true
end)

P("v" .. VERSION .. " loaded. Ctrl+F5 = host, Ctrl+F9 = join " .. (JoinTarget() or "(no address yet, console: coop <host IP>)"))
