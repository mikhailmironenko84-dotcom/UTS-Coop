-- parts.lua: v0.13.0. Parts that live on names of the game. When an update of the game takes a name away, the part gives everything
-- back, says it once in the log and rests until the next world; the other parts and the game go on.
local M = {}
local P = print
local all = {}
function M.Init(api) P = api.P end

-- UE4SS answers a name that is not there with a "TrivialObject": it is not valid, writing to it is silent, calling it is an error
local function Gone(name) error({ gone = name }, 0) end
function M.Object(owner, name) -- also a function of the object
  local v = owner[name]
  if type(v) ~= "userdata" and type(v) ~= "table" or not v:IsValid() then Gone(name) end
  return v
end
function M.Number(owner, name, low, high)
  local v = owner[name]
  if type(v) ~= "number" or not (v >= low and v <= high) then Gone(name) end
  return v
end
function M.Need(ok, name) if not ok then Gone(name) end return ok end

function M.New(name, work, back) -- work() every time; back() gives the game its own values, it may fail at any place
  local part = { off = false }
  all[#all + 1] = part
  function part.Run(other)
    if part.off then return end
    local ok, err = pcall(other or work)
    if ok then return end
    part.off = true
    pcall(back)
    P("part " .. name .. " off: " .. (type(err) == "table" and err.gone and err.gone .. " not found" or tostring(err)))
  end
  return part
end
function M.Forget() for _, part in ipairs(all) do part.off = false end end
return M
