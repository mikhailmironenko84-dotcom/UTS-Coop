-- UTSCoop v0.9.2: co-op core for UNDER the SAND (UE4SS Lua).
-- Ctrl+F5 = host (saves, then listen server). Ctrl+F9 = join host from config.lua. F6 = UTSCoopProbe.
-- Bus: server->client PlayerController:ClientMessage, client->server PlayerController:ServerChangeName.
local VERSION = "0.9.3"
local PREFIX = "UTS|"
local CHUNK = 4000           -- base64 chars per message
local SEND_PER_TICK = 4      -- messages per 100 ms
local WINDOW = 4             -- v0.5.4: world parts per request; UE4 drops a client with more than 256 unacknowledged bunches
local cfg = require("config")

local function P(s) print("[UTSCoop] " .. tostring(s) .. "\n") end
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

local function LocalPC()
  local all = FindAllOf("PlayerController")
  if not all then return nil end
  for _, pc in ipairs(all) do
    if pc:IsValid() and pc:IsLocalPlayerController() then return pc end
  end
  return nil
end

local function RemotePCs()
  local out = {}
  local all = FindAllOf("PlayerController")
  if not all then return out end
  for _, pc in ipairs(all) do
    -- the engine keeps the controller of a player who has left for a while, only without authority
    if pc:IsValid() and not pc:IsLocalPlayerController() and pc:HasAuthority() then table.insert(out, pc) end
  end
  return out
end

-- v0.5.1: a driver named PendingNetDriver is only a connection attempt, not a connection.
local function NetDrivers() -- game driver, pending driver
  local game, pending = nil, nil
  for _, nd in ipairs(FindAllOf("IpNetDriver") or {}) do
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
local shownNow = nil
local function Hide(w)
  -- after a map change the widget is gone and its address may belong to something else
  if w and w:IsValid() and w:GetClass():GetFName():ToString() == "UserWidget" then w:RemoveFromParent() end
end
local function Show(text, seconds)
  Safe("Show", function()
    Hide(shownNow)
    local w = StaticConstructObject(StaticFindObject("/Script/UMG.UserWidget"), GameInstance())
    w.WidgetTree = StaticConstructObject(StaticFindObject("/Script/UMG.WidgetTree"), w)
    local line = StaticConstructObject(StaticFindObject("/Script/UMG.TextBlock"), w.WidgetTree)
    w.WidgetTree.RootWidget = line
    line:SetText(FText(text))
    line:SetShadowOffset({ X = 2, Y = 2 }); line:SetShadowColorAndOpacity({ R = 0, G = 0, B = 0, A = 1 })
    w:SetVisibility(3) -- does not catch the mouse
    w:AddToViewport(100); w:SetPositionInViewport({ X = 60, Y = 830 }, false) -- between the menu buttons and the health bar
    shownNow = w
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
  for _, w in ipairs(FindAllOf("WBP_LoadingScreen_C") or {}) do if w:IsValid() and w:IsInViewport() then return false end end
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
local searchFrom = nil      -- friend: since when the mod looks for the host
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
local function OpenHost(target) searchFrom = os.time(); Console("open " .. target) end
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
local HOME = { "192.168.0.0/16", "10.0.0.0/8" }
local function Covers(net, ip) -- "26.0.0.0/8", "26.0.0.0/255.0.0.0" or "26.0.0.0-26.255.255.255"
  local from, sep, to = net:match("^([%d.]+)([/-])([%d.]+)$")
  local a, b, n = IPNumber(from), IPNumber(to), IPNumber(ip)
  if sep == "-" then return a <= n and n <= b end
  local mask = b or 0xFFFFFFFF << (32 - tonumber(to)) & 0xFFFFFFFF
  return a & mask == n & mask
end
local function VPNOf(ip) for i, net in ipairs(VPN) do if Covers(net, ip) then return i end end end
local function Outside(ip) return not (VPNOf(ip) or Covers(HOME[1], ip) or Covers(HOME[2], ip)) end -- address on the internet
local function MyAddresses(text) -- from ipconfig; only the word IPv4 is the same in every language
  local vpn, home = {}, {}
  for line in text:gmatch("[^\r\n]+") do
    local ip = line:find("IPv4", 1, true) and line:match("%d+%.%d+%.%d+%.%d+")
    if ip and VPNOf(ip) then vpn[#vpn + 1] = ip
    elseif ip and not Outside(ip) then home[#home + 1] = ip end
  end
  table.sort(vpn, function(a, b) return VPNOf(a) < VPNOf(b) end)
  return vpn, home
end
local function RuleAllows(rule, ip) -- by the numbers, the words depend on the language of Windows
  local limited = false
  for net in rule:gmatch("%d+%.%d+%.%d+%.%d+[/-][%d.]+") do
    limited = true
    if Covers(net, ip) then return true end
  end
  return not limited
end
local function HostCheck()
  RunDiag({ "echo ##PORT", "netstat -an -p udp", "echo ##IP", "ipconfig", "echo ##FW", 'netsh advfirewall firewall show rule name=UTS-Coop' }, 8000, function(t)
    local port, ip, fw = t:match("##PORT(.-)##IP(.*)##FW(.*)$")
    if not port then P("check: no data"); return end
    P("check: game port UDP 7777 open: " .. (port:find(":7777%f[%D]") and "YES" or "NO"))
    local vpn, home = MyAddresses(ip)
    local mine = table.concat(#vpn > 0 and vpn or home, " ")
    P("check: my addresses: VPN " .. table.concat(vpn, ", ") .. "; home " .. table.concat(home, ", "))
    local rule, closed = fw:find("UTS-Coop", 1, true), {}
    for _, a in ipairs(vpn) do if rule and not RuleAllows(fw, a) then closed[#closed + 1] = a end end
    P("check: firewall rule UTS-Coop: " .. (rule and "YES" or "NO") .. (#closed > 0 and ", but not for " .. table.concat(closed, ", ") or ""))
    if #RemotePCs() > 0 then return end
    local text = mine == "" and "The server is open, but no VPN is on: the friend has no address to connect to."
      or "The server is open. The friend types in the console: coop " .. mine
    if not rule then text = text .. "\nThe firewall has no rule UTS-Coop, the friend may not get in."
    elseif #closed > 0 then text = text .. "\nThe firewall will not let the friend in at " .. table.concat(closed, " ") end
    local function Tell() -- not over the loading screen
      if NetRole() ~= "server" or #RemotePCs() > 0 then return end
      if WorldReady() then Show(text, 30) else After(1000, Tell) end
    end
    Tell()
  end)
end
local whyNot = ""           -- friend: the reason on the screen
local function ShowFailed(why) Show("Could not join the host. Ctrl+F9: try again.\n" .. why) end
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
    for _, a in ipairs(vpn) do kinds[VPNOf(a)] = true end
    for _, a in ipairs(hosts) do if not VPNOf(a) or kinds[VPNOf(a)] then common = true end end
    if not common then whyNot = "You have no VPN address like the host's (" .. hosts[1] .. "). Turn on the VPN and join its network."
    elseif replies == 0 and Outside(hosts[1]) then whyNot = "The host does not answer: Ctrl+F5 was not pressed, or UDP port 7777 is closed on the host's router."
    elseif replies == 0 then whyNot = "The host's computer does not answer. Check the address and the VPN on both sides."
    else whyNot = "The host's computer is online, but the game on it is silent: Ctrl+F5 was not pressed, or the firewall blocks it." end
    if zapret then whyNot = whyNot .. "\nzapret is running: if there is no connection, add the host's address to its exceptions." end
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
local Handlers = {}
local function On(kind, fn) Handlers[kind] = fn end
local Outbox = {}

local function SendToClients(msg) table.insert(Outbox, { to = "clients", msg = PREFIX .. msg }) end
local function SendToServer(msg) table.insert(Outbox, { to = "server", msg = PREFIX .. msg }) end

local function FlushOutbox()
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
  Dispatch(S:get():ToString(), self:get())
end)

-- ---------- world sync (host save -> friend coop slot -> rejoin) ----------
local Synced = false        -- client: already rejoined with the host's world, holds its number
local RejoinPending = false -- client: world received, but the rejoin has not succeeded yet
local Incoming = nil        -- client: { id, parts, total, size, sum, got, want, at }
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

local function RequestParts()
  Incoming.want = math.min(Incoming.got + WINDOW, Incoming.total)
  Incoming.at = os.time()
  SendToServer("SAVEGET|" .. Incoming.id .. "|" .. (Incoming.got + 1))
end

On("SAVEBEGIN", function(rest)
  local id, total, size, sum = rest:match("^(%d+)|(%d+)|(%d+)|(%d+)$")
  Incoming = { id = tonumber(id), parts = {}, total = tonumber(total), size = tonumber(size), sum = tonumber(sum), got = 0 }
  P("receiving host world: " .. total .. " parts")
  Show("Loading the host's world. The game will load it twice.")
  RequestParts()
end)

local function WorldReceived()
  local data = b64dec(table.concat(Incoming.parts))
  local ok = #data == Incoming.size and checksum(data) == Incoming.sum
  local worldId = Incoming.id
  Incoming = nil
  if not ok then P("world transfer corrupted, stay on current world"); return end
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
  if Incoming.got % 20 == 0 then P("world " .. Incoming.got .. "/" .. Incoming.total) end
  if Incoming.got == Incoming.total then WorldReceived()
  elseif Incoming.got == Incoming.want then RequestParts() end
end)

local function TransferTick()
  if Incoming and os.time() - Incoming.at >= 10 then
    P("no world data for 10 s (" .. Incoming.got .. "/" .. Incoming.total .. "), asking again")
    RequestParts()
  end
end

-- ---------- handshake ----------
-- v0.5.1: HELLO is sent only through the real (replicated) PlayerController and repeated until WELCOME.
local HELLO_EVERY = 4       -- seconds
local WelcomedPC, helloPC, helloAt, helloCount = nil, nil, 0, 0
local WorldSentTo = {}      -- host: PlayerControllers that already got the world

local function PCKey(pc) return pc:GetFullName() end

On("HELLO", function(rest, fromPC)
  local sc = FindFirstOf("BP_SaveController_C")
  if sc and sc:IsValid() and not WorldReady() then return end -- the friend repeats HELLO
  local ver, has = rest:match("^([^|]*)|?(.*)$")
  P("friend connected, mod v" .. ver .. (ver == VERSION and "" or ("  MISMATCH, host has v" .. VERSION)))
  if ver ~= VERSION then Show("Different mod versions: the friend has " .. ver .. ", you have " .. VERSION .. ". They must be the same.") end
  SendToClients("WELCOME|" .. VERSION)
  -- v0.5.6: the host may have died while the friend was loading, then the friend holds the world from before that
  local fresh = Outgoing and has == tostring(Outgoing.id) and os.time() - Outgoing.at < 600 -- an hour later the host has another world
  if cfg.SyncWorldOnJoin and not fresh then
    local key = fromPC and PCKey(fromPC) or "?"
    if WorldSentTo[key] then return end -- repeated HELLO, the world is already on its way
    WorldSentTo[key] = true
    HostSendSave()
  end
end)
On("WELCOME", function(ver)
  local pc = LocalPC()
  local key = pc and PCKey(pc) or "?"
  if WelcomedPC == key then return end
  WelcomedPC = key
  if Synced then RejoinPending, worldData = false, nil end
  P("connected to host, host mod v" .. ver .. (ver == VERSION and "" or ("  MISMATCH, you have v" .. VERSION)))
  if ver ~= VERSION then Show("Different mod versions: the host has " .. ver .. ", you have " .. VERSION .. ". They must be the same.") end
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
  SendToServer("HELLO|" .. VERSION .. "|" .. (Synced or "0"))
end

-- ---------- friend's place in the world (v0.5.4) ----------
-- The maps have no PlayerStart, so the friend appears at 0,0,0. The game switches movement on only for the first hero
-- it finds, which is the host's one on both PCs. A hero with inactive movement ignores the friend's moves on the server.
local placedPC = nil        -- client: PlayerController that is already standing next to the host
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
    local at, turn = host:K2_GetActorLocation(), host:K2_GetActorRotation()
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
    P("friend placed next to you"); Show("The friend has joined.")
  end
  SendToClients("PLACED")
end)
On("PLACED", function()
  local pc, hero = LocalPC(), LocalHero()
  if not hero or placedPC == PCKey(pc) then return end
  placedPC, respawn = PCKey(pc), false
  Walk(hero)
  P("you are next to the host")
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
local ownHero, ownState = nil, nil -- set only while this PC is a client
local friendState = {}  -- host: address of the friend's hero -> his PlayerState
local damageRate = 1
local settingsFor = nil -- the hero that already has this player's settings
local hookedAt = {}

local function HookOnce(path, fn) -- hooks again when the game has reloaded the blueprint
  local f = StaticFindObject(path)
  if not f:IsValid() or hookedAt[path] == f:GetAddress() then return end
  RegisterHook(path, fn)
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
local function FriendStateTick()
  friendState = {}
  if NetRole() ~= "server" then return end
  for _, pc in ipairs(RemotePCs()) do
    local hero, state = pc.Pawn, pc.PlayerState
    if hero and hero:IsValid() and state and state:IsValid() then friendState[hero:GetAddress()] = state end
  end
  HookOnce(GET_STATE, function(_, ctx, out)
    local caller = next(friendState) and ctx:get()
    local state = caller and caller:IsValid() and friendState[caller:GetAddress()]
    if state and state:IsValid() then out:set(state) end
  end)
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

local waitingCars = {} -- friend: address of a local car -> since when it waits for the host's one
-- v0.5.6: actors of the old world must not be touched after it is gone
if RegisterLoadMapPreHook then
  RegisterLoadMapPreHook(function()
    -- the game may have autosaved the friend's old world over the downloaded one while the host was answering
    if worldData then Safe("worldData", ReplaceFile, SaveDir() .. cfg.CoopSlot .. ".sav", worldData) end
    myHero, ownHero, ownState, friendState = nil, nil, nil, {}
    Outgoing, WorldSentTo, PlacedFor, settingsChecked = nil, {}, {}, nil
    settingsFor, waitingCars = nil, {}
    if Seats then Seats.Forget(); require("players").Forget(); require("items").Forget(); require("purse").Forget() end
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
-- 12 s for an address that is silent. The one that answers keeps the full 120 s: the host's PC may be slow.
local function NextAddress()
  local gi = GameInstance()
  if gi and gi.CurrentSaveSlot:ToString() ~= cfg.CoopSlot then searchFrom = nil; P("net: another file is chosen in the menu, the search stops"); return end
  if os.time() - searchFrom >= 120 then P("net: no address answers"); Console("disconnect"); return end
  pick = pick % #HostAddresses() + 1
  Try = nil
  P("net: silence, trying the next address"); Console("open " .. JoinTarget())
end
local function KeepAddress() -- the address that worked goes first
  local all = HostAddresses()
  if pick > 1 and all[pick] then
    table.insert(all, 1, table.remove(all, pick))
    ReplaceFile(AddressFile(), table.concat(all, " "))
  end
  pick = 1
end
local lastClients = 0       -- host: number of incoming connections
local hostSince, hostSaid, everClient = nil, 0, false -- host: heartbeat, proves that the server is alive
local function ConnTick()
  local game, pending = NetDrivers()
  if pending then
    local last = LastPacket(pending)
    if Try and Try.driver ~= DriverId(pending) then Try = nil end -- "coop" or Ctrl+F9 once more while connecting
    if not Try then
      Try = { start = os.time(), first = last, answered = false, said = 0, driver = DriverId(pending), ran = 0, tick = os.time(), looks = 0 }
      if not UseCoopSlot() then Console("disconnect") end -- also covers a plain "open <IP>"
      pending.ResolutionConnectionTimeout = pending.InitialConnectTimeout -- 20 s is too short for a slow PC
      P(string.format("net: connecting to host... (timeouts %.0f / %.0f s)", pending.InitialConnectTimeout, pending.ConnectionTimeout))
    end
    Try.looks = Try.looks + 1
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
    if Try.ran >= 12 and searchFrom and Try.first and not Try.answered and #HostAddresses() > 1 then NextAddress() end
  elseif Try then
    local waited = os.time() - Try.start
    local ok = game and game.ServerConnection and game.ServerConnection:IsValid()
    if ok then P("net: CONNECTED after " .. waited .. " s, loading host map"); if searchFrom then KeepAddress() end
    else
      P("net: FAILED after " .. waited .. " s, answer from host: " .. Answer())
      local why = Try.answered and "" or whyNot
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
  if #RemotePCs() > 0 then paused:set(false) end
  pausedAlone = paused:get()
end)
local function UnpauseTick()
  if not pausedAlone or NetRole() ~= "server" or #RemotePCs() == 0 then return end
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
    P("time of the host: " .. hour .. ":" .. minute)
  end
end)

-- ---------- mirrored interactions (v0.4) ----------
local mirror = require("mirror")
mirror.Init({
  P = P, Safe = Safe, On = On,
  Send = function(msg)
    local role = NetRole()
    if role == "server" then SendToClients(msg) elseif role == "client" then SendToServer(msg) end
  end,
})

-- ---------- seats & driving (v0.5) ----------
if cfg.Seats ~= false then
  Seats = require("seats")
  local api = {
    P = P, Safe = Safe, On = On, cfg = cfg, LocalHero = LocalHero, GameLoop = GameLoop, After = After,
    NetRole = NetRole, LocalPC = LocalPC, RemotePCs = RemotePCs,
    Placed = function() local pc = LocalPC(); return pc ~= nil and placedPC == PCKey(pc) end,
    Send = function(msg)
      local role = NetRole()
      if role == "server" then SendToClients(msg) elseif role == "client" then SendToServer(msg) end
    end,
  }
  Seats.Init(api)
  api.Driver, api.OtherSeat, api.OtherHero = Seats.Driver, Seats.OtherSeat, Seats.OtherHero
  require("players").Init(api) -- v0.7.0: the players see each other
  api.Seats = Seats
  require("items").Init(api) -- v0.8.0: the same things around both
  api.ReadFile, api.ReplaceFile = ReadFile, ReplaceFile
  api.Dir = function() return (os.getenv("LOCALAPPDATA") or "") .. "\\UnderTheSandREDUX\\Saved\\" end
  api.Slot = function() local gi = GameInstance(); return gi and gi.CurrentSaveSlot:ToString() or "" end
  require("purse").Init(api) -- v0.9.0: the friend's own money and needs
end

-- ---------- the game loads another map (v0.5.5) ----------
-- Death and a new biome open the map without "listen", so the server was gone and the friend was out.
local inCoop = false        -- friend: standing in the host's world
local Back = nil            -- friend: lost the host without wanting it, { till, next }
Lost = function() return Back ~= nil end
RegisterHook("/Script/Engine.GameplayStatics:OpenLevel", function(_, _, level, _, options)
  local role, o = NetRole(), options:get():ToString()
  local reload = o == "ReturnToHouse" or o == "ChangeBiom"
  if role == "server" and reload then
    options:set(o .. "?listen" .. (DIRECT and "?bIsLanMatch" or ""))
    P("host: the game loads the map again, the server stays open")
  elseif role == "client" and reload and JoinTarget() then -- "finish the trip" in the friend's menu, his own world would open
    level:set(FName(JoinTarget())); options:set("")
    P("only the host can finish the trip, going back to him")
  else -- the player's own choice: main menu, another world
    if Seats and o == "NewGame" then require("purse").NewGame() end
    inCoop, Back = false, nil
    RejoinPending, worldData = false, nil -- if he plays File 3 alone, the download must not come over it later
  end
end)

-- The tunnel to the next biome works for anybody who drives in, on each PC on its own. The game takes along only the
-- car that the host drives himself. A car where he is a passenger, or that he has just left, would be lost with
-- everything in it. boxStartFade makes the screen dark on the way and never bright again.
local DRIVE_YOURSELF = "To enter the next biome, the host must drive the car."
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
local function Join(quiet)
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

-- v0.6.0: the game shows the host's trailer to the friend but not its movement
local function FixTrailers()
  for _, trailer in ipairs(FindAllOf("Vehicle_Demo_TrailerBase_C") or {}) do
    if trailer:IsValid() and not trailer.bReplicateMovement then trailer:SetReplicateMovement(true) end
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
    if c:IsValid() and not c:HasAuthority() and not c.bActorIsBeingDestroyed then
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
      if socket:ToString() ~= "None" then item:AttachItem(to, to.VehicleMesh, socket) end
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
      if cm and cm:IsValid() and not cm:IsActive() then cm:Activate(false) end -- v0.7.0: while loading, the game stops the first hero it finds, and that is the host's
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
      Back = { till = os.time() + 180, next = os.time() + 3 }
      P("the connection with the host is lost, coming back to him (3 minutes)")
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
      Show("Connection to the host lost. Going back."); Join(true)
    end
  end
end

GameLoop(2000, function() Safe("SlowTick", SlowTick); Safe("Time", TimeTick) end)
GameLoop(500, function() Safe("ConnTick", ConnTick); Safe("Unpause", UnpauseTick); Safe("Zone", ZoneTick); Safe("OwnHero", OwnHeroTick); Safe("FriendState", FriendStateTick); Safe("WorldSettings", WorldSettingsTick) end)
GameLoop(100, function()
  if #Outbox > 0 then Safe("Outbox", FlushOutbox) end
  if Synced and NetRole() == "client" then Safe("GhostLocalCars", GhostLocalCars) end
end)

-- ---------- hotkeys ----------
RegisterKeyBind(Key.F5, {ModifierKey.CONTROL}, function()
  ExecuteInGameThread(function()
    local sc = FindFirstOf("BP_SaveController_C")
    if sc and sc:IsValid() then
      if not WorldReady() then
        P("the world is still loading, press Ctrl+F5 again in a few seconds")
        Show("The world is still loading. Press Ctrl+F5 in a few seconds."); return
      end
      Safe("SavingGame", function() sc:SavingGame() end); P("host: game saved")
    end
    After(1500, function() Console("open " .. cfg.ListenMap .. "?listen" .. (DIRECT and "?bIsLanMatch" or "")) end)
  end)
end)
RegisterKeyBind(Key.F9, {ModifierKey.CONTROL}, function() ExecuteInGameThread(function() Join() end) end)

-- console: "coop 26.1.2.3" saves the host's address (or several, with spaces) and joins; later Ctrl+F9 is enough
RegisterConsoleCommandHandler("coop", function(_, params)
  local list = {}
  for i = 1, #params do
    list[i] = ParseAddress(params[i])
    if not list[i] then list = {}; break end
  end
  if #list == 0 then P("usage: coop <host IP>, for example: coop 26.1.2.3"); Show("Example: coop 26.1.2.3"); return true end
  local addr = table.concat(list, " ")
  pick = 1
  if ReplaceFile(AddressFile(), addr) then P("host address saved: " .. addr) else P("cannot save host address") end
  if not DIRECT then P("Direct = false in config.lua, the address is ignored") end
  After(100, function() Join() end)
  return true
end)

P("v" .. VERSION .. " loaded. Ctrl+F5 = host, Ctrl+F9 = join " .. (JoinTarget() or "(no address yet, console: coop <host IP>)"))
