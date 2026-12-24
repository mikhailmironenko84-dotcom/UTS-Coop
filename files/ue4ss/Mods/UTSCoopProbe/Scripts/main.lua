-- UTSCoopProbe: read-only diagnostics for the co-op mod. Press F6 in game.
local function P(s) print("[UTSCoopProbe] " .. tostring(s) .. "\n") end
local function try(f, ...) local ok, r = pcall(f, ...); if ok then return r end; return "ERR:" .. tostring(r) end

local function dumpClass(name, props)
  local all = FindAllOf(name)
  if not all then P(name .. ": 0 instances"); return end
  P(name .. ": " .. #all .. " instance(s)")
  for i, o in ipairs(all) do
    if i > 3 then break end
    local line = "  " .. try(function() return o:GetFullName() end)
    for _, p in ipairs(props) do
      line = line .. " | " .. p .. "=" .. tostring(try(function() return o[p] end))
    end
    P(line)
  end
end


local CVARS = {"r.ViewDistanceScale","foliage.DensityScale","grass.DensityScale","r.Shadow.MaxResolution","r.Shadow.MaxCSMResolution","r.Shadow.RadiusThreshold","r.Shadow.CSM.MaxCascades","r.ScreenPercentage","t.MaxFPS","r.VSync"}
local function dumpPerf()
  local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
  local line = "cvars:"
  for _, n in ipairs(CVARS) do
    line = line .. " " .. n .. "=" .. tostring(try(function() return ksl:GetConsoleVariableFloatValue(n) end))
  end
  P(line)
  local worlds = FindAllOf("World") or {}
  local actors = FindAllOf("Actor") or {}
  P("loaded worlds/levels: " .. #worlds .. " | actors: " .. #actors)
end

local function probe()
  P("===== probe start =====")
  for _, d in ipairs({"SteamNetDriver", "IpNetDriver", "NetDriver"}) do
    local all = FindAllOf(d)
    if all then
      for _, nd in ipairs(all) do
        P(d .. ": " .. try(function() return nd:GetFullName() end)
          .. " | NetDriverName=" .. tostring(try(function() return nd.NetDriverName:ToString() end))
          .. " | ServerConnection=" .. tostring(try(function() return nd.ServerConnection:IsValid() end))
          .. " | ClientConnections=" .. tostring(try(function() return #nd.ClientConnections end)))
      end
    else
      P(d .. ": none")
    end
  end
  dumpClass("GameModeBase", {})
  dumpClass("GameStateBase", {})
  dumpClass("PlayerController", {"bReplicates"})
  dumpClass("BP_Hero_C", {"bReplicates", "bReplicateMovement"})
  dumpClass("Vehicle_DemoBase_C", {"bReplicates", "bReplicateMovement"})
  dumpClass("__ITEM_Parent_C", {"bReplicates", "bReplicateMovement"})
  dumpClass("BP_ChunkSpawner_C", {"bReplicates"})
  dumpPerf()
  P("===== probe end =====")
end

RegisterKeyBind(Key.F6, function() ExecuteInGameThread(probe) end)
P("loaded, press F6 in game")
