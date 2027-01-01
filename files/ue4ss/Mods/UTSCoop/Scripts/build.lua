-- build.lua: v0.16.0. Which build of the game this PC has and which one the other PC has. It only warns, nobody is kept out.
local M = {}
local TESTED = { b = "27473603", p = "1903992321" } -- this version of the mod was tested with: the build in Steam; the size of the game's pak
local P, L
local mine, other, told = "?", nil, nil -- "b:<build>", "p:<size>", "?" = cannot be read; told: the number of the other PC he has been warned about

function M.Folder() -- of the game, nil: unknown. v0.21.0: the mod may lie in the folder of the Steam Workshop, but package.path of every mod names the folder of the exe and Mods in the game
  return (package.path .. ";" .. debug.getinfo(1, "S").source):match("@?([^;]*)[/\\]UnderTheSandREDUX[/\\]Binaries[/\\]Win64[/\\]")
end
local function Read() -- an error means that it cannot be read
  local game = M.Folder()
  local f = io.open(game .. "\\..\\..\\appmanifest_1062960.acf", "rb")
  local number = f and (f:read("a") or ""):match('"buildid"%s+"(%d+)"')
  if f then f:close() end
  if number then return "b:" .. number end
  f = io.open(game .. "\\UnderTheSandREDUX\\Content\\Paks\\UnderTheSandREDUX-WindowsNoEditor.pak", "rb")
  local size = f and f:seek("end") -- over 2 GB: an error where Lua counts with 32 bits
  if f then f:close() end
  return size and size > 0 and string.format("p:%d", size) or "?"
end
local function Differ(a, b) return a ~= b and a:sub(1, 1) == b:sub(1, 1) end -- a build and a size say nothing about each other
local function Tested() local kind = mine:sub(1, 1); return TESTED[kind] and kind .. ":" .. TESTED[kind] or "?" end

function M.Mine() return mine end
function M.Notice() -- for the main menu
  if Differ(mine, Tested()) then return L("У вас другая версия игры. Мод на ней ещё не проверен, возможны ошибки.") end
end
function M.Meet(number) -- what the other PC says about its game
  number = #number < 25 and number:match("^[bp]:%d+$") or "?"
  if number == other then return end
  other = number
  P("game: here " .. mine .. ", on the other PC " .. other .. (Differ(mine, other) and "  DIFFERENT VERSIONS OF THE GAME" or mine == other and mine ~= "?" and ", the same" or ", cannot be compared"))
end
function M.Warning() -- once for each number, not after every tunnel
  if not (other and Differ(mine, other)) or told == other then return nil end
  told = other
  return L("У вас разные версии игры. Обновите её в Steam у обоих.")
end
function M.Init(a)
  P, L = a.P, a.L
  local ok, number = pcall(Read)
  mine = ok and number or "?"
  P("game: " .. (mine == "?" and "its version cannot be read" or mine .. (Differ(mine, Tested()) and "  NOT TESTED, the mod was tested with " .. Tested() or ", tested with the mod")))
end
return M
