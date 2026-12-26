-- UTSCoop poses (v0.11.0): how the figure of the other player stands, crouches, sits, lies and where he looks. Pure arithmetic,
-- no objects of the game, so it can be drawn and tested without it (tools/pose_draw.py).
-- Everything is in the space of the figure: he looks along +Y, his left is +X, up is +Z, cm. A turn is { x, y, z, w }.
local M = {}

-- name, parent, turn from the bone of the hidden walking body to the bone of the figure (the names are the same, the axes are not),
-- place in the axes of the parent, how it is turned when he stands still (tools/pose_table.py computes all this from both bodies)
M.BONES = {
  { "pelvis", 0, { -0.9970, 0.0767, -0.0000, 0.0000 }, { 0.000, 0.000, 0.000 }, { 0.70512, -0.05298, 0.70512, -0.05293 } },
  { "spine_01", 1, { 0.0000, 0.0000, -0.0394, 0.9992 }, { 10.392, 0.000, -0.000 }, { -0.01758, -0.70689, 0.01754, 0.70689 } },
  { "spine_02", 2, { -0.9999, 0.0148, 0.0000, 0.0000 }, { 18.151, 0.000, 0.000 }, { 0.70520, -0.05180, 0.70521, -0.05175 } },
  { "spine_03", 3, { 0.0000, 0.0000, 0.1205, 0.9927 }, { 17.903, -0.000, -0.000 }, { -0.02693, -0.70660, 0.02688, 0.70659 } },
  { "neck_01", 4, { 0.0000, -0.0000, -0.0426, 0.9991 }, { 11.188, 0.000, 0.000 }, { 0.05639, 0.70485, -0.05635, -0.70486 } },
  { "head", 5, { -0.5057, 0.4942, 0.5057, 0.4942 }, { 12.164, -0.000, 0.000 }, { -0.70708, 0.00002, -0.00002, 0.70713 } },
  { "clavicle_l", 4, { -0.7040, -0.0465, -0.0644, 0.7057 }, { 5.801, 4.191, -7.438 }, { 0.68495, -0.17551, 0.16658, -0.68723 } },
  { "upperarm_l", 7, { -0.7040, -0.0031, -0.0002, 0.7102 }, { 13.228, 0.000, 0.017 }, { -0.64051, 0.32249, 0.26770, 0.64349 } },
  { "lowerarm_l", 8, { -0.8210, -0.0003, 0.0002, 0.5708 }, { 33.942, 0.144, -0.144 }, { 0.66254, -0.04070, -0.37304, -0.64825 } },
  { "hand_l", 9, { 0.9970, 0.0221, 0.0452, 0.0579 }, { 27.065, 0.000, -0.035 }, { 0.67546, -0.06384, -0.34902, -0.64643 } },
  { "clavicle_r", 4, { -0.7040, -0.0464, -0.0645, 0.7057 }, { 5.801, 4.191, 7.438 }, { 0.68721, 0.16663, 0.17556, 0.68495 } },
  { "upperarm_r", 11, { -0.7040, -0.0035, -0.0001, 0.7101 }, { -13.228, -0.000, -0.017 }, { -0.64361, 0.26786, -0.32207, -0.64054 } },
  { "lowerarm_r", 12, { -0.8211, -0.0004, 0.0005, 0.5708 }, { -33.942, -0.145, 0.144 }, { 0.64816, -0.37335, 0.04050, 0.66247 } },
  { "hand_r", 13, { 0.9970, 0.0219, 0.0449, 0.0580 }, { -27.066, 0.000, 0.035 }, { 0.64629, -0.34939, 0.06367, 0.67541 } },
  { "thigh_l", 1, { -0.6524, 0.0410, 0.0247, 0.7563 }, { -4.116, 2.692, 9.875 }, { -0.49201, -0.50790, -0.50785, 0.49199 } },
  { "calf_l", 15, { -0.9914, 0.0583, 0.0288, 0.1137 }, { -39.931, 0.046, 0.000 }, { 0.70311, 0.07528, 0.70571, -0.04419 } },
  { "foot_l", 16, { 0.0162, 0.0178, -0.4952, 0.8684 }, { -37.711, -0.006, -0.030 }, { 0.34644, -0.61641, -0.34645, 0.61644 } },
  { "ball_l", 17, { -0.0230, -0.0072, 0.9994, 0.0227 }, { -11.283, 0.000, 0.000 }, { 0.50001, -0.50001, -0.50003, 0.49995 } },
  { "thigh_r", 1, { -0.6525, 0.0410, 0.0247, 0.7563 }, { -4.116, 2.692, -9.875 }, { 0.49199, 0.50785, -0.50790, 0.49201 } },
  { "calf_r", 19, { -0.9914, 0.0583, 0.0288, 0.1136 }, { 39.931, -0.046, 0.000 }, { -0.04417, -0.70572, 0.07526, -0.70310 } },
  { "foot_r", 20, { 0.0162, 0.0177, -0.4952, 0.8684 }, { 37.711, 0.006, 0.030 }, { 0.61639, 0.34641, -0.61645, -0.34647 } },
  { "ball_r", 21, { -0.0230, -0.0072, 0.9994, 0.0227 }, { 11.283, -0.000, 0.000 }, { 0.49999, 0.49999, -0.49997, -0.50005 } },
}
local N, INDEX = #M.BONES, {}
for i, b in ipairs(M.BONES) do INDEX[b[1]] = i end
local LEGS = 0.906 -- hip height of the figure / of the walking body

-- ---------- turns ----------
local function mul(a, b)
  local x, y, z, w, X, Y, Z, W = a[1], a[2], a[3], a[4], b[1], b[2], b[3], b[4]
  return { w * X + x * W + y * Z - z * Y, w * Y - x * Z + y * W + z * X, w * Z + x * Y - y * X + z * W, w * W - x * X - y * Y - z * Z }
end
local function inv(q) return { -q[1], -q[2], -q[3], q[4] } end
local function unit(q)
  local n = math.sqrt(q[1] ^ 2 + q[2] ^ 2 + q[3] ^ 2 + (q[4] or 0) ^ 2)
  return { q[1] / n, q[2] / n, q[3] / n, q[4] and q[4] / n }
end
local function rot(q, v)
  local x, y, z, w, a, b, c = q[1], q[2], q[3], q[4], v[1], v[2], v[3]
  local s, t, u = 2 * (y * c - z * b), 2 * (z * a - x * c), 2 * (x * b - y * a)
  return { a + w * s + y * u - z * t, b + w * t + z * s - x * u, c + w * u + x * t - y * s }
end
local function about(axis, degrees) -- 1 = the axis from side to side: + looks up, 3 = the vertical one: + turns to the right, as the game's Yaw
  local a, q = math.rad(degrees) / 2, { 0, 0, 0, math.cos(math.rad(degrees) / 2) }
  q[axis] = math.sin(a)
  return q
end
local function add(a, b, k) k = k or 1; return { a[1] + b[1] * k, a[2] + b[2] * k, a[3] + b[3] * k } end
local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
local function len(a) return math.sqrt(dot(a, a)) end
local function arc(a, b) -- the shortest turn from direction a to direction b
  a, b = unit(a), unit(b)
  local d = dot(a, b)
  if d < -0.9999 then return { 0, 0, 1, 0 } end
  return unit({ a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1], 1 + d })
end
local function mix(a, b, k) -- between two turns
  if a[1] * b[1] + a[2] * b[2] + a[3] * b[3] + a[4] * b[4] < 0 then b = { -b[1], -b[2], -b[3], -b[4] } end
  return unit({ a[1] + (b[1] - a[1]) * k, a[2] + (b[2] - a[2]) * k, a[3] + (b[3] - a[3]) * k, a[4] + (b[4] - a[4]) * k })
end
local function clamp(v, low, high) return math.max(low, math.min(high, v)) end
M.mul, M.inv, M.rot = mul, inv, rot

-- ---------- the body ----------
local function Places(q, hip) -- where every bone is
  local at = { hip }
  for i = 2, N do local b = M.BONES[i]; at[i] = add(at[b[2]], rot(q[b[2]], b[4])) end
  return at
end
M.Places = Places
-- Two bones that must reach a point: thigh and calf, upper and lower arm. The joint between them bends towards "pole".
local function Reach(q, hip, first, target, pole)
  local at = Places(q, hip)
  local A, second, third = at[first], first + 1, first + 2
  local l1, l2 = len(M.BONES[second][4]), len(M.BONES[third][4])
  local way = add(target, A, -1)
  local far = clamp(len(way), math.abs(l1 - l2) + 1, l1 + l2 - 0.3)
  way = unit(way)
  local side = add(pole, way, -dot(pole, way))
  side = len(side) > 0.01 and unit(side) or { 0, 1, 0 }
  local along = (l1 * l1 + far * far - l2 * l2) / (2 * l1 * far)
  local joint = add(add(A, way, l1 * along), side, l1 * math.sqrt(math.max(0, 1 - along * along)))
  local stop = add(A, way, far)
  q[first] = mul(arc(add(at[second], A, -1), add(joint, A, -1)), q[first])
  q[second] = mul(arc(add(at[third], at[second], -1), add(stop, joint, -1)), q[second])
end
local function Bend(q, names, axis, degrees) -- "names" is { bone = share }, the bones that hang on them keep their direction
  for name, share in pairs(names) do local i = INDEX[name]; q[i] = mul(about(axis, degrees * share), q[i]) end
end
local LOOK = { spine_02 = 0.10, spine_03 = 0.22, clavicle_l = 0.22, clavicle_r = 0.22, neck_01 = 0.55, head = 0.95 }
local TURN = { spine_03 = 0.12, clavicle_l = 0.12, clavicle_r = 0.12, neck_01 = 0.45, head = 0.90 }
local LEAN = { spine_01 = 0.5, spine_02 = 0.8, spine_03 = 1, clavicle_l = 1, clavicle_r = 1, neck_01 = 0.5 }

local function Standing() local q = {}; for i, b in ipairs(M.BONES) do q[i] = { b[5][1], b[5][2], b[5][3], b[5][4] } end; return q end
function M.Walking(src) -- the turns of the walking body's bones -> those of the figure
  local q = {}
  for i, b in ipairs(M.BONES) do q[i] = mul(src[i], b[3]) end
  return q
end

local function Straight(q, s) local hand, arm = INDEX["hand_" .. s], INDEX["lowerarm_" .. s]; q[hand] = mul(mul(q[arm], inv(M.BONES[arm][5])), M.BONES[hand][5]) end -- the hand goes on from the arm
local function Hands(q, hip, knees, share) -- on the thighs, 0 = at the hip, 1 = at the knee. share: how far they are on the way there
  local at = Places(q, hip)
  for _, s in ipairs({ "l", "r" }) do
    local a, b, out = at[INDEX["thigh_" .. s]], at[INDEX["calf_" .. s]], s == "l" and 1 or -1
    local to = add(add(a, add(b, a, -1), knees), { out * 1, 0, 9 })
    local now = at[INDEX["hand_" .. s]]
    if share then to = add(now, add(to, now, -1), share) end
    Reach(q, hip, INDEX["upperarm_" .. s], to, { out * 0.9, -1, -0.2 })
    Straight(q, s)
  end
end
local FOOT = 5.6 -- ankle above the ground
local function Crouch(q, hip, t) -- t: 0 stands, 1 is all the way down. The feet stay where the walking body puts them
  local at, thigh = Places(q, hip), { INDEX.thigh_l, INDEX.thigh_r }
  local foot = { at[INDEX.foot_l], at[INDEX.foot_r] }
  local down = { hip[1], hip[2] - 13 * t, hip[3] + (33 - hip[3]) * t }
  q[1] = mul(about(1, -8 * t), q[1])
  Bend(q, LEAN, 1, -38 * t)
  for k, i in ipairs(thigh) do
    local out = k == 1 and 1 or -1
    local f = { foot[k][1] + out * 4 * t, foot[k][2] + 3 * t, math.max(FOOT, foot[k][3]) }
    Reach(q, down, i, f, { out * 0.35, 1, 0.2 })
  end
  Hands(q, down, 1.1, t) -- towards the knees
  return down
end

local function Sit(q, hip, floor) -- on a chair or a bench. floor: how high the ground is
  Bend(q, { pelvis = 0.6, spine_01 = 0.8, spine_02 = 1, spine_03 = 1, clavicle_l = 1, clavicle_r = 1, neck_01 = 0.5 }, 1, 7) -- leans back a little
  for k, i in ipairs({ INDEX.thigh_l, INDEX.thigh_r }) do
    local out = k == 1 and 1 or -1
    local high = clamp(floor + FOOT, hip[3] - 70, hip[3] - 30)
    Reach(q, hip, i, { out * 13, hip[2] + 35, high }, { out * 0.15, 1, 1 })
  end
  Hands(q, hip, 0.72)
end
local function Lie(q, hip, breath) -- on his back, the head behind him. Laid out upright, "y" is how high it will be, and turned over at the end
  local function P(x, y, z) return { hip[1] + x, hip[2] + y, hip[3] + z } end
  Reach(q, hip, INDEX.thigh_l, P(13, -3, -77), { 0.3, 1, 0 })
  Reach(q, hip, INDEX.thigh_r, P(-17, -3, -62), { -0.6, 1, 0 }) -- one knee a little up
  Reach(q, hip, INDEX.upperarm_l, P(3, 15 + breath, 14), { 1, -0.4, -0.3 }) -- a hand on the belly
  Reach(q, hip, INDEX.upperarm_r, P(-31, -3, -2), { -1, 0.1, 0 })
  Straight(q, "l"); Straight(q, "r")
  Bend(q, { spine_03 = 1, clavicle_l = 1, clavicle_r = 1 }, 1, breath * 0.6)
  Bend(q, { neck_01 = 0.6, head = 1 }, 1, -14) -- as on a pillow
  Bend(q, { head = 1 }, 3, 14)
  Bend(q, { foot_l = 1, ball_l = 1 }, 2, 18); Bend(q, { foot_r = 1, ball_r = 1 }, 2, -18)
  local over = about(1, 88)
  for i = 1, N do q[i] = mul(over, q[i]) end
end

-- o.kind: "walk" (src = turns of the walking body, hip = its hip), "car" (src = turns of the figure's own driving animation, hip = its hip),
-- "sit", "lie" (hip = where his hip has to be). o.crouch 0..1, o.lift: how far the walking body has sunk into the ground,
-- o.pitch: where he looks, + up, o.turn: his body against the figure's space, o.yaw: where he looks against his body, + to his right,
-- o.floor (sit), o.lap: hands on the lap (car), o.time: seconds, for the breath
function M.Make(src, hip, o)
  local kind, q = o.kind, nil
  local pitch, yaw = clamp(o.pitch or 0, -75, 80), clamp(o.yaw or 0, -80, 80)
  if kind == "walk" then
    q, hip = M.Walking(src), { hip[1] * LEGS, hip[2] * LEGS, hip[3] * LEGS }
    local t = clamp(o.crouch or 0, 0, 1)
    if t > 0.02 then hip = Crouch(q, hip, t) end
    hip = { hip[1], hip[2], hip[3] + (o.lift or 0) }
  elseif kind == "car" then
    q = src
    if o.lap then Hands(q, hip, 0.6) end
  else
    q = Standing()
    if kind == "sit" then Sit(q, hip, o.floor or hip[3] - 48)
    else Lie(q, hip, math.sin((o.time or 0) * 1.3)); pitch, yaw = 0, 0 end
  end
  if pitch ~= 0 then Bend(q, LOOK, 1, pitch) end
  if yaw ~= 0 then Bend(q, TURN, 3, yaw) end
  if o.turn and o.turn ~= 0 then
    local z = about(3, o.turn)
    for i = 1, N do q[i] = mul(z, q[i]) end
    if kind == "walk" then hip = rot(z, hip) end
  end
  return q, hip
end
function M.Between(q, hip, p, was, k) -- from the pose "p, was" to the pose "q, hip"
  local out = {}
  for i = 1, N do out[i] = mix(p[i], q[i], k) end
  return out, add(was, add(hip, was, -1), k)
end
function M.Rotator(q) -- degrees, as FQuat::Rotator
  local x, y, z, w = q[1], q[2], q[3], q[4]
  local s, yaw = z * x - w * y, math.atan(2 * (w * z + x * y), 1 - 2 * (y * y + z * z))
  if math.abs(s) > 0.4999995 then
    local up = s > 0 and 1 or -1
    return { Pitch = 90 * up, Yaw = math.deg(yaw), Roll = math.deg(up * yaw - 2 * math.atan(x, w)) }
  end
  return { Pitch = math.deg(math.asin(2 * s)), Yaw = math.deg(yaw), Roll = math.deg(math.atan(-2 * (w * x + y * z), 1 - 2 * (x * x + y * y))) }
end
function M.Turn(r) -- degrees -> { x, y, z, w }, as FRotator::Quaternion
  local p, y, l = math.rad(r.Pitch) / 2, math.rad(r.Yaw) / 2, math.rad(r.Roll) / 2
  local sp, cp, sy, cy, sr, cr = math.sin(p), math.cos(p), math.sin(y), math.cos(y), math.sin(l), math.cos(l)
  return { cr * sp * sy - sr * cp * cy, -cr * sp * cy - sr * cp * sy, cr * cp * sy - sr * sp * cy, cr * cp * cy + sr * sp * sy }
end
return M
