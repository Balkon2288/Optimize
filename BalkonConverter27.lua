if not game:IsLoaded() then game.Loaded:Wait() end
if game.PlaceId ~= 537413528 then
	print("[BALKON] Not Build a Boat, skipped")
	return
end
while not game:GetService("Players").LocalPlayer do task.wait() end
local HttpService = game:GetService("HttpService")
local CoreGui = game:GetService("CoreGui")
if gethui then
	local ok, hidden = pcall(gethui)
	if ok and hidden then CoreGui = hidden end
end
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local LocalPlayer = Players.LocalPlayer
MIN_BLOCK_SIZE = 0.05
EDGE_GAP = 0.35
EDGE_LIFT = 0
MAX_FILL = 24
FRAME_BUDGET = 0.012
WELD_EPS = 0.001
TOL = 1e-4
FACE_LIFT = 0
local connections = {}
function connect(signal, fn)
	local c = signal:Connect(fn)
	table.insert(connections, c)
	return c
end
local lastWait = os.clock()
local currentJob = 0
local activeJob = nil
function breathe()
	if os.clock() - lastWait > (activeJob and 0.2 or FRAME_BUDGET) then
		RunService.Heartbeat:Wait()
		lastWait = os.clock()
	end
	if activeJob and activeJob ~= currentJob then
		error("cancelled", 0)
	end
end
local Solver = { margin = 0.09, fast = false, level = 0 }
do
	local GOOD_ENOUGH = 0.003
	local EPS_AREA = 2e-5
	local SMALL = { { 1.5, 1 }, { 2.5, 2 }, { 4, 3 } }
	local function area(p)
		local s, n = 0, #p
		for i = 1, n do
			local a, b = p[i], p[i % n + 1]
			s += a[1] * b[2] - a[2] * b[1]
		end
		return s / 2
	end
	local function clip(p, nx, ny, c)
		local out, n = {}, #p
		for i = 1, n do
			local a, b = p[i], p[i % n + 1]
			local da, db = nx * a[1] + ny * a[2] - c, nx * b[1] + ny * b[2] - c
			if da <= 0 then out[#out + 1] = a end
			if (da < 0 and db > 0) or (da > 0 and db < 0) then
				local t = da / (da - db)
				out[#out + 1] = { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t }
			end
		end
		return out
	end
	local function piece(p)
		if #p < 3 then return nil end
		local a = area(p)
		if a < EPS_AREA then return nil end
		local cx, cy = 0, 0
		for _, q in ipairs(p) do cx += q[1] cy += q[2] end
		cx, cy = cx / #p, cy / #p
		local r = 0
		for _, q in ipairs(p) do
			r = math.max(r, math.sqrt((q[1] - cx) ^ 2 + (q[2] - cy) ^ 2))
		end
		return { p = p, area = a, cx = cx, cy = cy, r = r }
	end
	local function build(T, th, a, b)
		a, b = math.clamp(a, 0, 1), math.clamp(b, 0, 1)
		if b <= a then return nil end
		local ux, uy = math.cos(th), math.sin(th)
		local X, Y = {}, {}
		local xmin, xmax = math.huge, -math.huge
		for i = 1, 3 do
			X[i] = T[i][1] * ux + T[i][2] * uy
			Y[i] = T[i][2] * ux - T[i][1] * uy
			xmin, xmax = math.min(xmin, X[i]), math.max(xmax, X[i])
		end
		local x0, x1 = xmin + (xmax - xmin) * a, xmin + (xmax - xmin) * b
		if x1 - x0 < MIN_BLOCK_SIZE then return nil end
		local function section(x)
			local lo, hi = math.huge, -math.huge
			for i = 1, 3 do
				local j = i % 3 + 1
				local dx = X[j] - X[i]
				if math.abs(dx) < 1e-9 then
					if math.abs(x - X[i]) < 1e-7 then
						lo, hi = math.min(lo, Y[i], Y[j]), math.max(hi, Y[i], Y[j])
					end
				else
					local t = (x - X[i]) / dx
					if t >= -1e-9 and t <= 1 + 1e-9 then
						local y = Y[i] + (Y[j] - Y[i]) * t
						lo, hi = math.min(lo, y), math.max(hi, y)
					end
				end
			end
			return lo, hi
		end
		local l0, h0 = section(x0)
		local l1, h1 = section(x1)
		local y0, y1 = math.max(l0, l1), math.min(h0, h1)
		if y1 - y0 < MIN_BLOCK_SIZE then return nil end
		local w, d = x1 - x0, y1 - y0
		local mx, my = (x0 + x1) / 2, (y0 + y1) / 2
		return {
			th = th, a = a, b = b, ux = ux, uy = uy,
			x0 = x0, x1 = x1, y0 = y0, y1 = y1, w = w, d = d,
			cx = mx * ux - my * uy, cy = mx * uy + my * ux,
			r = math.sqrt(w * w + d * d) / 2,
		}
	end
	local function near(q, r)
		local dx, dy, s = q.cx - r.cx, q.cy - r.cy, q.r + r.r
		return dx * dx + dy * dy < s * s
	end
	local function gain(holes, r)
		local ux, uy, total = r.ux, r.uy, 0
		local rx0, rx1, ry0, ry1 = r.x0, r.x1, r.y0, r.y1
		for _, q in ipairs(holes) do
			if near(q, r) then
				-- быстрая проверка: кусок целиком внутри или снаружи, без обрезки
				local x0, x1, y0, y1 = math.huge, -math.huge, math.huge, -math.huge
				for _, v in ipairs(q.p) do
					local x, y = v[1] * ux + v[2] * uy, v[2] * ux - v[1] * uy
					if x < x0 then x0 = x end
					if x > x1 then x1 = x end
					if y < y0 then y0 = y end
					if y > y1 then y1 = y end
				end
				if x0 >= rx0 and x1 <= rx1 and y0 >= ry0 and y1 <= ry1 then
					total += q.area
				elseif x1 > rx0 and x0 < rx1 and y1 > ry0 and y0 < ry1 then
					local p = q.p
					if x0 < rx0 then p = clip(p, -ux, -uy, -rx0) end
					if #p >= 3 and x1 > rx1 then p = clip(p, ux, uy, rx1) end
					if #p >= 3 and y0 < ry0 then p = clip(p, uy, -ux, -ry0) end
					if #p >= 3 and y1 > ry1 then p = clip(p, -uy, ux, ry1) end
					if #p >= 3 then total += area(p) end
				end
			end
		end
		return total
	end
	local function subtract(holes, r)
		local out = {}
		local ux, uy = r.ux, r.uy
		local planes = {
			{ -ux, -uy, -r.x0 }, { ux, uy, r.x1 },
			{ uy, -ux, -r.y0 }, { -uy, ux, r.y1 },
		}
		for _, q in ipairs(holes) do
			if not near(q, r) then
				out[#out + 1] = q
			else
				local rest = q.p
				for _, h in ipairs(planes) do
					if #rest < 3 then break end
					local outside = piece(clip(rest, -h[1], -h[2], -h[3]))
					if outside then out[#out + 1] = outside end
					rest = clip(rest, h[1], h[2], h[3])
				end
			end
		end
		return out
	end
	local function total(holes)
		local s, big = 0, 0
		for _, q in ipairs(holes) do
			s += q.area
			big = math.max(big, q.area)
		end
		return s, big
	end
	local function refine(T, holes, r, score)
		local sa, sx = 0.12, 0.12
		while sx > 0.007 do
			local improved = false
			for _, m in ipairs({
				{ 0, sx, 0 }, { 0, -sx, 0 }, { 0, 0, sx }, { 0, 0, -sx },
				{ 0, sx, sx }, { 0, -sx, -sx }, { sa, 0, 0 }, { -sa, 0, 0 },
			}) do
				local c = build(T, r.th + m[1], r.a + m[2], r.b + m[3])
				if c then
					local s = gain(holes, c)
					if s > score + 1e-7 then
						r, score, improved = c, s, true
					end
				end
			end
			if not improved then sa /= 2 sx /= 2 end
		end
		return r, score
	end
	local CUTS = { 0, 0.18, 0.45, 0.75, 1 }
	local function place(T, holes, angles)
		local first, second, s1, s2 = nil, nil, 0, 0
		for _, th in ipairs(angles) do
			for i = 1, #CUTS - 1 do
				for j = i + 1, #CUTS do
					local c = build(T, th, CUTS[i], CUTS[j])
					if c then
						local s = gain(holes, c)
						if s > s1 then
							second, s2, first, s1 = first, s1, c, s
						elseif s > s2 then
							second, s2 = c, s
						end
					end
				end
			end
		end
		local sorted = table.clone(holes)
		table.sort(sorted, function(p, q) return p.area > q.area end)
		for h = 1, math.min(2, #sorted) do
			for _, th in ipairs(angles) do
				local ux, uy = math.cos(th), math.sin(th)
				local lo, hi = math.huge, -math.huge
				for i = 1, 3 do
					local x = T[i][1] * ux + T[i][2] * uy
					lo, hi = math.min(lo, x), math.max(hi, x)
				end
				local x0, x1 = math.huge, -math.huge
				for _, p in ipairs(sorted[h].p) do
					local x = p[1] * ux + p[2] * uy
					x0, x1 = math.min(x0, x), math.max(x1, x)
				end
				local c = build(T, th, (x0 - lo) / (hi - lo), (x1 - lo) / (hi - lo))
				if c then
					local s = gain(holes, c)
					if s > s1 then
						second, s2, first, s1 = first, s1, c, s
					elseif s > s2 then
						second, s2 = c, s
					end
				end
			end
		end
		if not first then return nil, 0 end
		first, s1 = refine(T, holes, first, s1)
		return first, s1
	end
	local function analyze(T)
		local side, ang = {}, {}
		for i = 1, 3 do
			local p, q = T[i], T[i % 3 + 1]
			local dx, dy = q[1] - p[1], q[2] - p[2]
			side[i] = math.sqrt(dx * dx + dy * dy)
			ang[i] = math.atan2(dy, dx)
		end
		local S = area(T)
		local info = { area = S, height = 2 * S / side[1], side = side }
		local biggest = math.deg(math.acos(math.clamp(
			(side[2] ^ 2 + side[3] ^ 2 - side[1] ^ 2) / (2 * side[2] * side[3]), -1, 1)))
		info.aspect = side[1] / info.height
		if info.aspect > 4 then
			info.kind = "needle"
		elseif biggest > 100 then
			info.kind = "obtuse"
		elseif biggest >= 80 then
			info.kind = "right"
		else
			info.kind = "acute"
		end
		local bis = {}
		for i = 1, 3 do
			local v, p, q = T[i], T[i % 3 + 1], T[(i + 1) % 3 + 1]
			local a = math.atan2(p[2] - v[2], p[1] - v[1])
			local b = math.atan2(q[2] - v[2], q[1] - v[1])
			bis[i] = math.atan2(math.sin(a) + math.sin(b), math.cos(a) + math.cos(b))
		end
		local q = math.pi / 2
		if info.kind == "needle" then
			info.angles = { ang[1], ang[2], ang[3], bis[1], bis[2] }
			info.starts = { ang[1], ang[2], ang[3] }
		elseif info.kind == "right" then
			info.angles = { ang[2], ang[2] + q, ang[1], bis[1], bis[2], bis[3] }
			info.starts = { ang[2], ang[1], bis[3] }
		elseif info.kind == "obtuse" then
			info.angles = { ang[1], ang[2], ang[3], bis[1], bis[2], bis[3] }
			info.starts = { ang[1], ang[2], ang[3] }
		else
			info.angles = { ang[1], ang[2], ang[3], bis[1] + q, bis[2] + q, bis[3] + q }
			info.starts = { ang[1], ang[2], ang[3] }
		end
		return info
	end
	local function inset(T, info, m)
		local a, b, c = info.side[2], info.side[3], info.side[1]
		local per = a + b + c
		local r = 2 * info.area / per
		if m >= r - 1e-4 then return nil end
		local ix = (T[1][1] * a + T[2][1] * b + T[3][1] * c) / per
		local iy = (T[1][2] * a + T[2][2] * b + T[3][2] * c) / per
		local k = 1 - m / r
		local out = {}
		for i = 1, 3 do
			out[i] = { ix + (T[i][1] - ix) * k, iy + (T[i][2] - iy) * k }
		end
		return out
	end
	local function holesAfter(start, rects, skip)
		local holes = start
		for i, r in ipairs(rects) do
			if i ~= skip then holes = subtract(holes, r) end
		end
		return holes
	end
	local function solve(T, N)
		local info = analyze(T)
		local size = 2 * info.area / (info.side[1] + info.side[2] + info.side[3]) / (Solver.margin / 0.45)
		local cap = nil
		for _, step in ipairs(SMALL) do
			if size <= step[1] then cap = step[2] break end
		end
		local minCount = cap or 4
		local limit = cap or math.max(N, 4)
		local target = { piece(inset(T, info, Solver.margin) or T) }
		if #target == 0 then return {} end
		local goal = math.min(target[1].area * GOOD_ENOUGH, 0.03)
		local useful = math.min(target[1].area * 0.0002, 0.004)
		local best, bestScore
		for _, th in ipairs({ info.starts[1], info.starts[2] }) do
			local rects, holes = {}, target
			for k = 1, math.min(2, limit) do
				local r, s = place(T, holes, k == 1 and { th } or info.angles)
				if not r or s < EPS_AREA then break end
				table.insert(rects, r)
				holes = subtract(holes, r)
				breathe()
			end
			local left, big = total(holes)
			local score = left + 0.5 * big
			if not bestScore or score < bestScore then best, bestScore = rects, score end
		end
		local rects = best
		local holes = holesAfter(target, rects)
		while #rects < limit and total(holes) > goal do
			local r, s = place(T, holes, info.angles)
			if not r or s < useful then break end
			table.insert(rects, r)
			holes = subtract(holes, r)
			breathe()
		end
		for _ = 1, 1 do
			local changed = false
			for i = 1, #rects do
				local others = holesAfter(target, rects, i)
				local old = gain(others, rects[i])
				local r, s = place(T, others, info.angles)
				local moved, ms = refine(T, others, rects[i], old)
				if ms > s then r, s = moved, ms end
				if r and s > old + target[1].area * 0.0005 then
					rects[i], changed = r, true
				end
				breathe()
			end
			if not changed then break end
		end
		if #rects < minCount then
			local full = holesAfter({ piece(T) }, rects)
			while #rects < minCount do
				local r, s = place(T, full, info.angles)
				if not r or s < EPS_AREA then break end
				table.insert(rects, r)
				full = subtract(full, r)
			end
		end
		return rects
	end
	local function width(q)
		local p, best = q.p, math.huge
		for i = 1, #p do
			local a, b = p[i], p[i % #p + 1]
			local dx, dy = b[1] - a[1], b[2] - a[2]
			local l = math.sqrt(dx * dx + dy * dy)
			if l > 1e-6 then
				local far = 0
				for _, v in ipairs(p) do
					far = math.max(far, math.abs((v[1] - a[1]) * dy - (v[2] - a[2]) * dx) / l)
				end
				best = math.min(best, far)
			end
		end
		return best
	end
	local function makeRect(th, x0, x1, y0, y1)
		local ux, uy = math.cos(th), math.sin(th)
		local w, d = x1 - x0, y1 - y0
		local mx, my = (x0 + x1) / 2, (y0 + y1) / 2
		return {
			th = th, ux = ux, uy = uy, x0 = x0, x1 = x1, y0 = y0, y1 = y1, w = w, d = d,
			cx = mx * ux - my * uy, cy = mx * uy + my * ux, r = math.sqrt(w * w + d * d) / 2,
		}
	end
	local function inside(T, th, x0, x1, y0, y1)
		local ux, uy = math.cos(th), math.sin(th)
		for i = 1, 3 do
			local a, b = T[i], T[i % 3 + 1]
			local dx, dy = b[1] - a[1], b[2] - a[2]
			local limit = -1e-6 * math.sqrt(dx * dx + dy * dy)
			for _, x in ipairs({ x0, x1 }) do
				for _, y in ipairs({ y0, y1 }) do
					local px, py = x * ux - y * uy, x * uy + y * ux
					if dx * (py - a[2]) - dy * (px - a[1]) < limit then return false end
				end
			end
		end
		return true
	end
	local function grow(T, th, box)
		for side = 1, 4 do
			local sign = (side == 1 or side == 3) and -1 or 1
			local low, high = 0, math.abs(T[2][1]) + math.abs(T[3][1]) + math.abs(T[3][2])
			for _ = 1, 14 do
				local mid = (low + high) / 2
				local try = { box[1], box[2], box[3], box[4] }
				try[side] += sign * mid
				if inside(T, th, try[1], try[2], try[3], try[4]) then low = mid else high = mid end
			end
			box[side] += sign * low
		end
		return makeRect(th, box[1], box[2], box[3], box[4])
	end
	local GAP = 0.004
	local function seal(T, info, rects)
		local inner = inset(T, info, Solver.margin)
		if not inner then return rects end
		local target = { piece(inner) }
		if #target == 0 then return rects end
		for i, r in ipairs(rects) do
			if not r.x0 then
				local mx, my = r.cx * r.ux + r.cy * r.uy, r.cy * r.ux - r.cx * r.uy
				rects[i] = makeRect(math.atan2(r.uy, r.ux), mx - r.w / 2, mx + r.w / 2, my - r.d / 2, my + r.d / 2)
			end
		end
		local holes = holesAfter(target, rects)
		local guard = 0
		while #holes > 0 and guard < 600 do
			guard += 1
			local big = 1
			for i = 2, #holes do
				if holes[i].area > holes[big].area then big = i end
			end
			local q = holes[big]
			if width(q) < GAP then
				table.remove(holes, big)
			else
				local angles = table.clone(info.angles)
				for i = 1, #q.p do
					local a, b = q.p[i], q.p[i % #q.p + 1]
					table.insert(angles, math.atan2(b[2] - a[2], b[1] - a[1]))
				end
				local best, bestGain, bestBox, bestAngle = nil, 0, nil, nil
				for _, th in ipairs(angles) do
					local ux, uy = math.cos(th), math.sin(th)
					local x0, x1, y0, y1 = math.huge, -math.huge, math.huge, -math.huge
					for _, v in ipairs(q.p) do
						local x, y = v[1] * ux + v[2] * uy, v[2] * ux - v[1] * uy
						x0, x1 = math.min(x0, x), math.max(x1, x)
						y0, y1 = math.min(y0, y), math.max(y1, y)
					end
					local pad = math.max(0, MIN_BLOCK_SIZE - (x1 - x0)) / 2
					x0, x1 = x0 - pad, x1 + pad
					pad = math.max(0, MIN_BLOCK_SIZE - (y1 - y0)) / 2
					y0, y1 = y0 - pad, y1 + pad
					if inside(T, th, x0, x1, y0, y1) then
						local r = makeRect(th, x0, x1, y0, y1)
						local g = gain(holes, r)
						if g > bestGain then best, bestGain, bestBox, bestAngle = r, g, { x0, x1, y0, y1 }, th end
					end
				end
				if best then
					best = grow(T, bestAngle, bestBox)
					table.insert(rects, best)
					holes = subtract(holes, best)
				else
					local far, nx, ny, a0 = 0, 1, 0, q.p[1]
					for _, a in ipairs(q.p) do
						for _, b in ipairs(q.p) do
							local l = (a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2
							if l > far then far, nx, ny, a0 = l, b[1] - a[1], b[2] - a[2], a end
						end
					end
					local c = nx * (a0[1] + nx / 2) + ny * (a0[2] + ny / 2)
					table.remove(holes, big)
					local left, right = piece(clip(q.p, nx, ny, c)), piece(clip(q.p, -nx, -ny, -c))
					if left then table.insert(holes, left) end
					if right then table.insert(holes, right) end
				end
				breathe()
			end
		end
		for i = #rects, 1, -1 do
			local open = false
			for _, q in ipairs(holesAfter(target, rects, i)) do
				if width(q) >= GAP then open = true break end
			end
			if not open and #rects > 1 then table.remove(rects, i) end
		end
		return rects
	end
	local function single(T)
		local info = analyze(T)
		local r = 2 * info.area / (info.side[1] + info.side[2] + info.side[3])
		local size = r / (Solver.margin / 0.45)
		if size > 4 then return nil end
		local inner = inset(T, info, Solver.margin)
		local target = { piece(inner or T) }
		if #target == 0 then return {} end
		local best = place(T, target, info.angles)
		if not best then return nil end
		best = grow(T, best.th, { best.x0, best.x1, best.y0, best.y1 })
		for _, q in ipairs(subtract(target, best)) do
			if width(q) >= GAP then return nil end
		end
		return { best }
	end
	local cache, cached = {}, 0
	local FAST = { { 1, 0.5 }, { 2, 0.5 }, { 3, 0.5 }, { 1, 0.22 }, { 2, 0.22 }, { 3, 0.22 } }
	local function fastSolve(T, N)
		local out = {}
		for index = 1, math.min(N, #FAST) do
			local side, t = FAST[index][1], FAST[index][2]
			local A, B, C = T[side], T[side % 3 + 1], T[(side + 1) % 3 + 1]
			local dx, dy = B[1] - A[1], B[2] - A[2]
			local L = math.sqrt(dx * dx + dy * dy)
			local ux, uy = dx / L, dy / L
			local px = (C[1] - A[1]) * ux + (C[2] - A[2]) * uy
			local h = (C[2] - A[2]) * ux - (C[1] - A[1]) * uy
			local x0, x1 = math.max(0, t * px), math.min(L, L - t * (L - px))
			local w, d = x1 - x0, t * math.abs(h)
			if w >= MIN_BLOCK_SIZE and d >= MIN_BLOCK_SIZE then
				local mx, my = (x0 + x1) / 2, (h >= 0 and d or -d) / 2
				table.insert(out, {
					ux = ux, uy = uy, w = w, d = d,
					cx = A[1] + ux * mx - uy * my, cy = A[2] + uy * mx + ux * my,
				})
			end
		end
		return out
	end
	-- Заполнение цельной плоской фигуры (без деления на треугольники).
	-- tris: треугольники фигуры (CCW), loop: контур (CCW). Возвращает прямоугольники или nil.
	function Solver.fillPolygon(tris, loop, maxCount)
		local shape = {}
		for _, t in ipairs(tris) do
			local q = piece(t)
			if q then shape[#shape + 1] = q end
		end
		local n = #loop
		-- полосы у контура уже закрыты блоками рамки, вычитаем их
		local holes = shape
		for i = 1, n do
			local a, b = loop[i], loop[i % n + 1]
			local th = math.atan2(b[2] - a[2], b[1] - a[1])
			local ux, uy = math.cos(th), math.sin(th)
			local x0, x1 = a[1] * ux + a[2] * uy, b[1] * ux + b[2] * uy
			local y = a[2] * ux - a[1] * uy
			holes = subtract(holes, makeRect(th, x0, x1, y, y + Solver.margin))
		end
		local angles, seen = {}, {}
		for i = 1, n do
			local a, b = loop[i], loop[i % n + 1]
			local th = math.atan2(b[2] - a[2], b[1] - a[1]) % (math.pi / 2)
			local key = math.floor(th * 1000 + 0.5) % 1571
			if not seen[key] then
				seen[key] = true
				angles[#angles + 1] = th
			end
		end
		local cuts = n > 24 and {} or n > 12 and { 0.5 } or { 0.25, 0.5, 0.75 }
		-- для каждого угла строим все максимальные вписанные прямоугольники
		local candidates = {}
		for _, th in ipairs(angles) do
			local ux, uy = math.cos(th), math.sin(th)
			local P, base = {}, {}
			for i, p in ipairs(loop) do
				P[i] = { p[1] * ux + p[2] * uy, p[2] * ux - p[1] * uy }
				base[i] = P[i][1]
			end
			table.sort(base)
			local xs = { base[1] }
			for i = 2, n do
				local lo, hi = xs[#xs], base[i]
				if hi - lo > 1e-4 then
					for _, f in ipairs(cuts) do xs[#xs + 1] = lo + (hi - lo) * f end
					xs[#xs + 1] = hi
				end
			end
			for i = 1, #xs - 1 do
				for j = i + 1, #xs do
					local x0, x1 = xs[i], xs[j]
					if x1 - x0 >= MIN_BLOCK_SIZE then
						-- отрезки по Y, которые пересекает контур внутри полосы [x0, x1]
						local blocked, marks = {}, {}
						for k = 1, n do
							local a, b = P[k], P[k % n + 1]
							local dx = b[1] - a[1]
							local lo, hi = math.min(a[1], b[1]), math.max(a[1], b[1])
							if hi > x0 + 1e-7 and lo < x1 - 1e-7 then
								local y0 = a[2] + (b[2] - a[2]) * math.clamp((x0 - a[1]) / dx, 0, 1)
								local y1 = a[2] + (b[2] - a[2]) * math.clamp((x1 - a[1]) / dx, 0, 1)
								blocked[#blocked + 1] = { math.min(y0, y1), math.max(y0, y1) }
								marks[#marks + 1] = { a, b }
							end
						end
						table.sort(blocked, function(p, q) return p[1] < q[1] end)
						local top = blocked[1] and blocked[1][2]
						for k = 2, #blocked do
							local y0, y1 = top, blocked[k][1]
							if y1 - y0 >= MIN_BLOCK_SIZE then
								local mx, my, below = (x0 + x1) / 2, (y0 + y1) / 2, 0
								for _, e in ipairs(marks) do
									local a, b = e[1], e[2]
									if (a[1] > mx) ~= (b[1] > mx)
										and a[2] + (b[2] - a[2]) * (mx - a[1]) / (b[1] - a[1]) < my then
										below += 1
									end
								end
								if below % 2 == 1 then
									candidates[#candidates + 1] = makeRect(th, x0, x1, y0, y1)
								end
							end
							top = math.max(top, blocked[k][2])
						end
					end
				end
				breathe()
			end
		end
		table.sort(candidates, function(p, q) return p.w * p.d > q.w * q.d end)
		local function fits(th, box)
			local r = makeRect(th, box[1], box[2], box[3], box[4])
			return gain(shape, r) >= r.w * r.d - 1e-7
		end
		-- остатки в острых углах: прямоугольник по размеру дырки, растянутый внутри фигуры
		local function corner(holes, index)
			local q = holes[index]
			local list = table.clone(angles)
			for i = 1, #q.p do
				local a, b = q.p[i], q.p[i % #q.p + 1]
				table.insert(list, math.atan2(b[2] - a[2], b[1] - a[1]))
			end
			local best, bestGain = nil, 0
			for _, th in ipairs(list) do
				local ux, uy = math.cos(th), math.sin(th)
				local box = { math.huge, -math.huge, math.huge, -math.huge }
				for _, v in ipairs(q.p) do
					local x, y = v[1] * ux + v[2] * uy, v[2] * ux - v[1] * uy
					box[1], box[2] = math.min(box[1], x), math.max(box[2], x)
					box[3], box[4] = math.min(box[3], y), math.max(box[4], y)
				end
				for k = 1, 3, 2 do
					local pad = math.max(0, MIN_BLOCK_SIZE - (box[k + 1] - box[k])) / 2
					box[k], box[k + 1] = box[k] - pad, box[k + 1] + pad
				end
				if fits(th, box) then
					for side = 1, 4 do
						local sign = (side == 1 or side == 3) and -1 or 1
						local low, high = 0, 64
						for _ = 1, 16 do
							local mid = (low + high) / 2
							local try = table.clone(box)
							try[side] += sign * mid
							if fits(th, try) then low = mid else high = mid end
						end
						box[side] += sign * low
					end
					local r = makeRect(th, box[1], box[2], box[3], box[4])
					local g = gain(holes, r)
					if g > bestGain then best, bestGain = r, g end
				end
			end
			return best
		end
		local start = holes
		local function open(list)
			for _, q in ipairs(list) do
				if width(q) >= GAP then return true end
			end
			return false
		end
		-- убираем лишние блоки, начиная с самых маленьких
		local function prune(rects)
			table.sort(rects, function(p, q) return p.w * p.d < q.w * q.d end)
			local i = 1
			while i <= #rects do
				if open(holesAfter(start, rects, i)) then i += 1 else table.remove(rects, i) end
				breathe()
			end
		end
		-- один блок, закрывающий всё, что открылось после удаления двух
		local function holds(r, need)
			for _, q in ipairs(need) do
				local x, y = q.cx * r.ux + q.cy * r.uy, q.cy * r.ux - q.cx * r.uy
				if x < r.x0 or x > r.x1 or y < r.y0 or y > r.y1 then return false end
			end
			return true
		end
		local function cover(need)
			local area_ = total(need)
			local floor = area_ * 0.97 - 0.01
			for _, r in ipairs(candidates) do
				if r.w * r.d < floor then break end
				if holds(r, need) and gain(need, r) >= floor and not open(subtract(need, r)) then return r end
			end
			return nil
		end
		-- замена пары блоков одним
		local function fuse(rects)
			local again = true
			while again do
				again = false
				for i = 1, #rects - 1 do
					for j = i + 1, #rects do
						if not near(rects[i], rects[j]) then continue end
						local need = start
						for k, r in ipairs(rects) do
							if k ~= i and k ~= j then need = subtract(need, r) end
						end
						local left = {}
						for _, q in ipairs(need) do
							if width(q) >= GAP then left[#left + 1] = q end
						end
						local one = cover(left)
						breathe()
						if one then
							rects[i] = one
							table.remove(rects, j)
							again = true
							break
						end
					end
					if again then break end
				end
			end
		end
		local function greedy(skip)
			local holes, rects, guard = table.clone(start), {}, 0
			while open(holes) do
				guard += 1
				if #rects >= maxCount or guard > 300 then return nil end
				local best, bestGain = nil, EPS_AREA
				for index, r in ipairs(candidates) do
					if r.w * r.d <= bestGain then break end
					local g = gain(holes, r)
					if g > bestGain then best, bestGain = r, g end
					if index % 200 == 0 then breathe() end
				end
				-- другой первый блок даёт другую раскладку
				if guard == 1 and skip > 0 then
					local passed = 0
					for _, r in ipairs(candidates) do
						local g = gain(holes, r)
						if g > EPS_AREA and g < bestGain * 0.99 then
							passed += 1
							best, bestGain = r, g * 0.999
							if passed >= skip then break end
						end
					end
				end
				if not best then
					local big = nil
					for i, q in ipairs(holes) do
						if width(q) >= GAP and (not big or q.area > holes[big].area) then big = i end
					end
					best = corner(holes, big)
					if not best then
						-- не влезает целиком: делим дырку пополам по длинной стороне
						local q = table.remove(holes, big)
						local far, nx, ny, a0 = 0, 1, 0, q.p[1]
						for _, a in ipairs(q.p) do
							for _, b in ipairs(q.p) do
								local l = (a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2
								if l > far then far, nx, ny, a0 = l, b[1] - a[1], b[2] - a[2], a end
							end
						end
						local c = nx * (a0[1] + nx / 2) + ny * (a0[2] + ny / 2)
						for _, half in ipairs({ clip(q.p, nx, ny, c), clip(q.p, -nx, -ny, -c) }) do
							local part = piece(half)
							if part then holes[#holes + 1] = part end
						end
					end
				end
				if best then
					rects[#rects + 1] = best
					holes = subtract(holes, best)
				end
				breathe()
			end
			return rects
		end
		local best = nil
		-- несколько вариантов только для небольших контуров, чтобы не тормозить
		for skip = 0, n > 12 and 0 or 2 do
			local rects = greedy(skip)
			if rects then
				prune(rects)
				if #rects <= 40 then fuse(rects) end
				if not best or #rects < #best then best = rects end
				if #best <= 2 then break end
			end
		end
		return best
	end
	function Solver.fill(a, b, c, N)
		local ab, bc, ca = (b - a).Magnitude, (c - b).Magnitude, (a - c).Magnitude
		if bc > ab and bc >= ca then
			a, b, c = b, c, a
		elseif ca > ab and ca > bc then
			a, b, c = c, a, b
		end
		local L = (b - a).Magnitude
		if L < MIN_BLOCK_SIZE then return {} end
		local U = (b - a) / L
		local px = (c - a):Dot(U)
		local side = (c - a) - U * px
		local h = side.Magnitude
		if h < MIN_BLOCK_SIZE then return {} end
		local V = side / h
		local key = string.format("%d_%.3f_%.3f_%.3f_%.3f", N, L, px, h, Solver.margin)
		local rects
		if Solver.fast then key = "F" .. key end
		rects = cache[key]
		if not rects then
			local T = { { 0, 0 }, { L, 0 }, { px, h } }
			rects = single(T)
			if rects then cache[key], cached = rects, cached + 1 end
		end
		if not rects then
			local T = { { 0, 0 }, { L, 0 }, { px, h } }
			rects = seal(T, analyze(T), Solver.fast and fastSolve(T, N) or solve(T, N))
			cache[key], cached = rects, cached + 1
		end
		if cached > 20000 then
			table.clear(cache)
			cached = 0
		end
		local out = {}
		for _, r in ipairs(rects) do
			table.insert(out, {
				center = a + U * r.cx + V * r.cy,
				x = U * r.ux + V * r.uy,
				y = V * r.ux - U * r.uy,
				w = r.w,
				d = r.d,
			})
		end
		return out
	end
end
MERGE_FLAT = true
local Geo = {}
do
	local function weld(vertices)
		local cells, remap = {}, {}
		for i, v in ipairs(vertices) do
			local x = math.floor(v.X / WELD_EPS)
			local y = math.floor(v.Y / WELD_EPS)
			local z = math.floor(v.Z / WELD_EPS)
			local found = nil
			for dx = -1, 1 do
				for dy = -1, 1 do
					for dz = -1, 1 do
						local list = cells[Vector3.new(x + dx, y + dy, z + dz)]
						if list and not found then
							for _, j in ipairs(list) do
								if (vertices[j] - v).Magnitude <= WELD_EPS then found = j break end
							end
						end
					end
				end
			end
			if not found then
				found = i
				local key = Vector3.new(x, y, z)
				cells[key] = cells[key] or {}
				table.insert(cells[key], i)
			end
			remap[i] = found
			if i % 200 == 0 then breathe() end
		end
		return remap
	end
	local function edgeKey(i, j)
		if i < j then return i .. "_" .. j end
		return j .. "_" .. i
	end
	local function asRect(vertices, list)
		local n = list[1].n
		local points, area = {}, 0
		for _, t in ipairs(list) do
			local a, b, c = vertices[t[1]], vertices[t[2]], vertices[t[3]]
			area += (b - a):Cross(c - a).Magnitude / 2
			table.insert(points, a)
			table.insert(points, b)
			table.insert(points, c)
		end
		local origin = points[1]
		local tried = {}
		for _, t in ipairs(list) do
			for k = 1, 3 do
				local e = vertices[t[k % 3 + 1]] - vertices[t[k]]
				local u = (e - n * e:Dot(n)).Unit
				local v = n:Cross(u)
				local key = string.format("%.3f_%.3f_%.3f", u.X, u.Y, u.Z)
				if not tried[key] then
					tried[key] = true
					local x0, x1, y0, y1 = 0, 0, 0, 0
					for _, p in ipairs(points) do
						local x, y = (p - origin):Dot(u), (p - origin):Dot(v)
						x0, x1 = math.min(x0, x), math.max(x1, x)
						y0, y1 = math.min(y0, y), math.max(y1, y)
					end
					local box = (x1 - x0) * (y1 - y0)
					if math.abs(box - area) <= box * 0.002 and x1 - x0 >= MIN_BLOCK_SIZE and y1 - y0 >= MIN_BLOCK_SIZE then
						local o = origin + u * x0 + v * y0
						local w, h = x1 - x0, y1 - y0
						return {
							n = n, x = u, y = v, w = w, h = h, plane = list[1].plane, plane = list[1].plane,
							center = o + u * (w / 2) + v * (h / 2),
							corners = { o, o + u * w, o + u * w + v * h, o + v * h },
						}
					end
				end
			end
		end
		return nil
	end
	-- Собирает из плоской области одну фигуру с общим контуром
	local function outlineRegion(vertices, region, uses)
		local directed, count = {}, {}
		for _, t in ipairs(region) do
			for k = 1, 3 do
				local i, j = t[k], t[k % 3 + 1]
				local key = i .. ">" .. j
				if directed[key] then return nil end
				directed[key] = { i = i, j = j, c = t[(k + 1) % 3 + 1] }
				count[t[k]] = (count[t[k]] or 0) + 1
			end
		end
		local nextOf, border, start = {}, 0, nil
		for _, t in ipairs(region) do
			for k = 1, 3 do
				local i, j = t[k], t[k % 3 + 1]
				if not directed[j .. ">" .. i] then
					if nextOf[i] then return nil end
					nextOf[i] = directed[i .. ">" .. j]
					border += 1
					start = start or i
				end
			end
		end
		local loop, v = {}, start
		repeat
			local e = nextOf[v]
			if not e then return nil end
			loop[#loop + 1] = v
			v = e.j
		until v == start or #loop > border
		-- только один контур без дыр
		if #loop ~= border then return nil end
		-- убираем точки на прямой, не нужные соседним граням
		local k = 1
		while k <= #loop and #loop > 3 do
			local i, j, l = loop[(k - 2) % #loop + 1], loop[k], loop[k % #loop + 1]
			local a, b = vertices[j] - vertices[i], vertices[l] - vertices[j]
			if (not uses or uses[j] == count[j]) and a:Cross(b).Magnitude <= 1e-5 * a.Magnitude * b.Magnitude and a:Dot(b) > 0 then
				table.remove(loop, k)
			else
				k += 1
			end
		end
		if #loop > 48 then return nil end
		local edges = {}
		for index, i in ipairs(loop) do
			local j = loop[index % #loop + 1]
			local prev = loop[(index - 2) % #loop + 1]
			local nxt = loop[(index + 1) % #loop + 1]
			local e = nextOf[i]
			-- c: третья вершина треугольника у этого ребра (для высоты)
			local c = e.c
			if e.j ~= j then
				for _, t in ipairs(region) do
					for s = 1, 3 do
						if t[s] == i then
							local other = t[(s + 1) % 3 + 1]
							if other ~= j then c = other end
						end
					end
				end
			end
			edges[index] = { i = i, j = j, c = c, prev = prev, nxt = nxt }
		end
		return loop, edges
	end
	local function wholeShape(vertices, region, uses, budget)
		local loop, edges = outlineRegion(vertices, region, uses)
		if not loop then return nil end
		local n = region[1].n
		local origin = vertices[loop[1]]
		local U = vertices[loop[2]] - origin
		U = (U - n * U:Dot(n)).Unit
		local V = n:Cross(U)
		local function flat(i)
			local d = vertices[i] - origin
			return { d:Dot(U), d:Dot(V) }
		end
		-- цена старого способа: заливка каждого треугольника + рамки всех рёбер
		local old, keys = 0, {}
		for _, t in ipairs(region) do
			old += #Solver.fill(vertices[t[1]], vertices[t[2]], vertices[t[3]], budget)
			for k = 1, 3 do
				local key = edgeKey(t[k], t[k % 3 + 1])
				if not keys[key] then
					keys[key] = true
					old += 1
				end
			end
			breathe()
		end
		local flatTris, flatLoop = {}, {}
		for _, t in ipairs(region) do
			flatTris[#flatTris + 1] = { flat(t[1]), flat(t[2]), flat(t[3]) }
		end
		for i, id in ipairs(loop) do flatLoop[i] = flat(id) end
		local rects = Solver.fillPolygon(flatTris, flatLoop, old - #loop - 1)
		if not rects then return nil end
		local fill = {}
		for _, r in ipairs(rects) do
			fill[#fill + 1] = {
				center = origin + U * r.cx + V * r.cy,
				x = U * r.ux + V * r.uy,
				y = V * r.ux - U * r.uy,
				w = r.w,
				d = r.d,
			}
		end
		return { n = n, plane = region[1].plane, loop = loop, edges = edges, fill = fill }
	end
	local function mergeFlat(vertices, tris, budget)
		local byEdge, uses = {}, {}
		for _, t in ipairs(tris) do
			for k = 1, 3 do uses[t[k]] = (uses[t[k]] or 0) + 1 end
		end
		for _, t in ipairs(tris) do
			for k = 1, 3 do
				local key = edgeKey(t[k], t[k % 3 + 1])
				byEdge[key] = byEdge[key] or {}
				table.insert(byEdge[key], t)
			end
		end
		local function neighbours(t, seed)
			local out = {}
			local p0 = vertices[seed[1]]
			for k = 1, 3 do
				for _, o in ipairs(byEdge[edgeKey(t[k], t[k % 3 + 1])]) do
					local flat = o ~= t and o.n:Dot(seed.n) > 0.99995
					for i = 1, 3 do
						if flat and math.abs((vertices[o[i]] - p0):Dot(seed.n)) > 0.005 then flat = false end
					end
					if flat then table.insert(out, o) end
				end
			end
			return out
		end
		local rects, rest, shapes, seen = {}, {}, {}, {}
		local counter = 0
		for _, seed in ipairs(tris) do
			if not seen[seed] then
				seen[seed] = true
				local region, head = { seed }, 1
				while head <= #region do
					for _, o in ipairs(neighbours(region[head], seed)) do
						if not seen[o] then
							seen[o] = true
							table.insert(region, o)
						end
					end
					head += 1
					counter += 1
					if counter % 50 == 0 then breathe() end
				end
				local whole = asRect(vertices, region)
				local shape = not whole and #region > 1 and wholeShape(vertices, region, uses, budget)
				if whole then
					table.insert(rects, whole)
				elseif shape then
					table.insert(shapes, shape)
				else
					local inRegion, used = {}, {}
					for _, t in ipairs(region) do inRegion[t] = true end
					for _, t in ipairs(region) do
						if not used[t] then
							for _, o in ipairs(neighbours(t, seed)) do
								if inRegion[o] and not used[o] then
									local pair = asRect(vertices, { t, o })
									if pair then
										used[t], used[o] = true, true
										table.insert(rects, pair)
										break
									end
								end
							end
							if not used[t] then
								used[t] = true
								table.insert(rest, t)
							end
						end
					end
				end
			end
		end
		local merged = true
		while merged do
			merged = false
			local i = 1
			while i <= #rects do
				local a = rects[i]
				for j = #rects, i + 1, -1 do
					local b = rects[j]
					if a.n:Dot(b.n) > 0.99995 and math.abs((b.center - a.center):Dot(a.n)) <= 0.005
						and (b.center - a.center).Magnitude <= (a.w + a.h + b.w + b.h) / 2 then
						local x0, x1, y0, y1 = math.huge, -math.huge, math.huge, -math.huge
						for _, list in ipairs({ a.corners, b.corners }) do
							for _, p in ipairs(list) do
								local x, y = (p - a.center):Dot(a.x), (p - a.center):Dot(a.y)
								x0, x1 = math.min(x0, x), math.max(x1, x)
								y0, y1 = math.min(y0, y), math.max(y1, y)
							end
						end
						local w, h = x1 - x0, y1 - y0
						if math.abs(w * h - a.w * a.h - b.w * b.h) <= w * h * 0.001 then
							local o = a.center + a.x * x0 + a.y * y0
							a = {
								n = a.n, x = a.x, y = a.y, w = w, h = h, plane = a.plane,
								center = o + a.x * (w / 2) + a.y * (h / 2),
								corners = { o, o + a.x * w, o + a.x * w + a.y * h, o + a.y * h },
							}
							rects[i] = a
							table.remove(rects, j)
							merged = true
						end
					end
				end
				i += 1
				breathe()
			end
		end
		return rects, rest, shapes
	end
	local function triangulate(vertices, ids)
		local out, list = {}, table.clone(ids)
		if #list > 3 then
			local normal = Vector3.zero
			for k = 1, #list do
				normal += vertices[list[k]]:Cross(vertices[list[k % #list + 1]])
			end
			local function turn(a, b, p)
				return (b - a):Cross(p - a):Dot(normal)
			end
			local guard = 0
			while #list > 3 and guard < 2000 do
				guard += 1
				local found = false
				for i = 1, #list do
					local i1, i2, i3 = list[(i - 2) % #list + 1], list[i], list[i % #list + 1]
					local a, b, c = vertices[i1], vertices[i2], vertices[i3]
					local ear = turn(a, b, c) > 1e-9
					if ear then
						for _, j in ipairs(list) do
							local p = vertices[j]
							if j ~= i1 and j ~= i2 and j ~= i3 and turn(a, b, p) > 0 and turn(b, c, p) > 0 and turn(c, a, p) > 0 then
								ear = false
								break
							end
						end
					end
					if ear then
						table.insert(out, { i1, i2, i3 })
						table.remove(list, i)
						found = true
						break
					end
				end
				if not found then break end
			end
		end
		for j = 2, #list - 1 do
			table.insert(out, { list[1], list[j], list[j + 1] })
		end
		return out
	end
	function Geo.solid(vertices, faces, thick, budget, records, newGroup, noFill)
		local remap = weld(vertices)
		local tris = {}
		local skipped = 0
		for faceIndex, face in ipairs(faces) do
			local ids = {}
			for _, i in ipairs(face) do table.insert(ids, remap[i]) end
			for _, triangle in ipairs(triangulate(vertices, ids)) do
				local i1, i2, i3 = triangle[1], triangle[2], triangle[3]
				local a, b, c = vertices[i1], vertices[i2], vertices[i3]
				local cr = (b - a):Cross(c - a)
				if cr.Magnitude > 1e-8 then
					table.insert(tris, { i1, i2, i3, n = cr.Unit, plane = Geo.planes[faceIndex] })
				else
					skipped += 1
				end
			end
		end
		local th = math.max(MIN_BLOCK_SIZE, thick)
		Solver.margin = th * 0.45
		if noFill then
			Geo.edges(vertices, faces, thick, records, newGroup, Geo.planes, false, nil, false)
			return skipped
		end
		local rects, rest, shapes = {}, tris, {}
		if MERGE_FLAT and not Geo.split and not noFill then rects, rest, shapes = mergeFlat(vertices, tris, budget) end
		local points, outline, outlinePlanes, triIds = table.clone(vertices), {}, {}, {}
		for _, t in ipairs(rest) do
			table.insert(outline, { t[1], t[2], t[3] })
			outlinePlanes[#outline] = t.plane
			t.tri = Geo.newTri()
			triIds[#outline] = t.tri
		end
		for _, s in ipairs(shapes) do
			s.tri = Geo.newTri()
			table.insert(outline, s.loop)
			outlinePlanes[#outline] = s.plane
			triIds[#outline] = s.tri
		end
		local reach = Geo.edgesSolid(points, outline, thick, records, newGroup, outlinePlanes, true, triIds)
		local counter = 0
		for _, rect in ipairs(rects) do
			table.insert(records, {
				cf = CFrame.fromMatrix(rect.center - rect.n * (th / 2 - FACE_LIFT), rect.x, rect.y, rect.n),
				size = Vector3.new(rect.w, rect.h, th),
				group = newGroup(),
				plane = rect.plane,
			})
		end
		local firstSide = {}
		local framed = {}
		for _, t in ipairs(rest) do
			local edges = {}
			for k = 1, 3 do
				local c = t[(k + 1) % 3 + 1]
				edges[k] = { i = t[k], j = t[k % 3 + 1], c = c, prev = c, nxt = c }
			end
			framed[#framed + 1] = { n = t.n, plane = t.plane, tri = t.tri, edges = edges }
		end
		for _, s in ipairs(shapes) do framed[#framed + 1] = s end
		for _, t in ipairs(framed) do
			local group = nil
			for _, edge in ipairs(t.edges) do
				local i, j = edge.i, edge.j
				local a, b = vertices[i], vertices[j]
				local length = (b - a).Magnitude
				if length >= MIN_BLOCK_SIZE then
					local dir = (b - a) / length
					local inward = t.n:Cross(dir).Unit
					local key = edgeKey(i, j)
					local first = firstSide[key]
					local need = false
					local c = vertices[edge.c]
					local function trimmed()
						return math.max(MIN_BLOCK_SIZE, length), Vector3.zero
					end
					if not first then
						firstSide[key] = { n = t.n, m = inward }
					else
						local cosT = first.m:Dot(inward)
						local bend = inward - first.m * cosT
						need = bend.Magnitude > 0.02 or cosT > 0
						if cosT > 0.02 and bend.Magnitude > 0.02 and bend:Dot(first.n) <= 0 then
							local fn = first.n
							local back = first.m
							local d1 = back:Cross(fn).Unit
							group = group or newGroup()
							local len, shift = trimmed(th)
							table.insert(records, {
								cf = CFrame.fromMatrix((a + b) / 2 + shift + back * (th / 2) - fn * (th / 2), d1, fn:Cross(d1), fn),
								size = Vector3.new(len, th, th),
								group = group,
								plane = t.plane,
								tri = t.tri,
							})
						end
					end
					if need then
						local height = (b - a):Cross(c - a).Magnitude / length
						local width = math.max(MIN_BLOCK_SIZE, math.min(th, height))
						group = group or newGroup()
						local len, shift = trimmed(width)
						table.insert(records, {
							cf = CFrame.fromMatrix((a + b) / 2 + shift + inward * (width / 2) - t.n * (th / 2 - EDGE_LIFT), dir, inward, t.n),
							size = Vector3.new(len, width, th),
							group = group,
							plane = t.plane,
							tri = t.tri,
						})
					end
				end
			end
		end
		for _, s in ipairs(shapes) do
			local group, n = newGroup(), s.n
			for _, r in ipairs(s.fill) do
				local x = (r.x - n * r.x:Dot(n)).Unit
				table.insert(records, {
					cf = CFrame.fromMatrix(r.center - n * (th / 2 - FACE_LIFT), x, n:Cross(x).Unit, n),
					size = Vector3.new(r.w, r.d, th),
					group = group,
					plane = s.plane,
					tri = s.tri,
				})
			end
		end
		for index, t in ipairs(noFill and {} or rest) do
			if Geo.onProgress then Geo.onProgress(index, #rest) end
			breathe()
			local a, b, c = vertices[t[1]], vertices[t[2]], vertices[t[3]]
			local fill = Solver.fill(a, b, c, budget)
			local group = newGroup()
			local n = t.n
			for _, r in ipairs(fill) do
				local x = (r.x - n * r.x:Dot(n)).Unit
				local y = n:Cross(x).Unit
				table.insert(records, {
					cf = CFrame.fromMatrix(r.center - n * (th / 2 - FACE_LIFT), x, y, n),
					size = Vector3.new(r.w, r.d, th),
					group = group,
					plane = t.plane,
					tri = t.tri,
				})
			end
			counter += 1
			if counter % 50 == 0 then breathe() end
		end
		return skipped
	end
	local function cornerAngle(prev, at, nxt)
		local a, b = prev - at, nxt - at
		if a.Magnitude < 1e-9 or b.Magnitude < 1e-9 then return math.pi / 2 end
		return math.acos(math.clamp(a.Unit:Dot(b.Unit), -1, 1))
	end
	function Geo.edges(vertices, faces, thick, records, newGroup, planes, fromSolid, triIds, sharpOnly, blocks)
		planes = planes or Geo.planes
		local remap = weld(vertices)
		local edges, order = {}, {}
		local counter = 0
		for faceIndex, face in ipairs(faces) do
			local ids = {}
			for _, i in ipairs(face) do
				if ids[#ids] ~= remap[i] then table.insert(ids, remap[i]) end
			end
			if #ids > 1 and ids[1] == ids[#ids] then table.remove(ids) end
			local count = #ids
			if count >= 3 then
				local normal = Vector3.zero
				for k = 1, count do
					normal += (vertices[ids[k]] - vertices[ids[1]]):Cross(vertices[ids[k % count + 1]] - vertices[ids[1]])
				end
				if normal.Magnitude > 1e-9 then
					normal = normal.Unit
					local angles = {}
					for k = 1, count do
						local p, v, q = vertices[ids[(k - 2) % count + 1]], vertices[ids[k]], vertices[ids[k % count + 1]]
						angles[k] = cornerAngle(p, v, q)
						-- вогнутый угол (> 180) не должен укорачивать рамку
						if (v - p):Cross(q - v):Dot(normal) < -1e-9 then angles[k] = 2 * math.pi - angles[k] end
					end
					for k = 1, count do
						local nk = k % count + 1
						local i, j = ids[k], ids[nk]
						local key = edgeKey(i, j)
						if not edges[key] then
							edges[key] = { i = math.min(i, j), j = math.max(i, j), faces = {} }
							table.insert(order, edges[key])
						end
						local dir = (vertices[j] - vertices[i]).Unit
						table.insert(edges[key].faces, {
							tri = triIds and triIds[faceIndex] or nil,
							mate = {
								[i] = edgeKey(ids[(k - 2) % count + 1], i),
								[j] = edgeKey(j, ids[nk % count + 1]),
							},
							plane = planes[faceIndex],
							angles = { [i] = angles[k], [j] = angles[nk] },
							n = normal,
							m = normal:Cross(dir).Unit,
							weight = (angles[k] + angles[nk]) / 2,
						})
					end
				end
			end
			counter += 1
			if counter % 50 == 0 then breathe() end
		end
		if sharpOnly then
			-- диагонали плоских граней не являются рёбрами модели
			local sharp = {}
			for _, edge in ipairs(order) do
				local f1, f2 = edge.faces[1], edge.faces[2]
				if not (#edge.faces == 2 and f1.n:Dot(f2.n) > 0.999) then table.insert(sharp, edge) end
			end
			order = sharp
		end
		local reach, sorted = {}, {}
		for index, edge in ipairs(order) do
			sorted[index] = { edge = edge, index = index, len = (vertices[edge.j] - vertices[edge.i]).Magnitude }
		end
		table.sort(sorted, function(p, q)
			if math.abs(p.len - q.len) > 1e-6 then return p.len > q.len end
			return p.index < q.index
		end)
		for _, item in ipairs(sorted) do
			local edge = item.edge
			local key = edgeKey(edge.i, edge.j)
			reach[key] = {}
			for _, v in ipairs({ edge.i, edge.j }) do
				local free = true
				for _, f in ipairs(edge.faces) do
					local angle = f.angles[v]
					local mate = reach[f.mate[v]]
					if angle and angle < math.pi / 2 - 1e-3 and mate and mate[v] then free = false end
				end
				reach[key][v] = free
			end
		end
		local half = thick / 2
		for _, edge in ipairs(order) do
			local p1, p2 = vertices[edge.i], vertices[edge.j]
			local length = (p2 - p1).Magnitude
			if length > WELD_EPS then
				local dir = (p2 - p1) / length
				local f1, f2 = edge.faces[1], edge.faces[2]
				local weighted = Vector3.zero
				for _, f in ipairs(edge.faces) do weighted += f.n * f.weight end
				if weighted.Magnitude < 1e-6 then weighted = f1.n end
				weighted = (weighted - dir * weighted:Dot(dir)).Unit
				local X, Y, alpha = f1.m, -weighted, half
				if #edge.faces == 1 then
					Y = -f1.n
				elseif #edge.faces == 2 then
					local cosT = math.clamp(f1.m:Dot(f2.m), -1, 1)
					local rest = f2.m - f1.m * cosT
					if rest.Magnitude > 0.02 then
						Y = rest.Unit
						if Y:Dot(f1.n) > 0 then
							Y = -f1.n
						else
							local sinT = math.sqrt(1 - cosT * cosT)
							alpha = half * (sinT + math.abs(cosT) + cosT) / sinT
							alpha = math.min(alpha, half)
						end
					elseif cosT < 0 then
						alpha = 0
					end
				end
				X = (X - Y * X:Dot(Y)).Unit
				local reached = reach[edgeKey(edge.i, edge.j)]
				local function setback(v)
					if reached[v] then return 0 end
					local far = thick * EDGE_GAP
					for _, f in ipairs(edge.faces) do
						local angle = f.angles[v]
						if angle and angle > 1e-3 and angle < math.pi / 2 then
							far = math.max(far, (math.abs(alpha) + half) / math.tan(angle))
						end
					end
					return far
				end
				local t1, t2, width = 0, 0, thick -- блок идёт от вершины до вершины
				if t1 + t2 > length * 0.8 then
					local k = length * 0.8 / (t1 + t2)
					t1, t2, width, alpha = t1 * k, t2 * k, math.max(MIN_BLOCK_SIZE, thick * k), alpha * k
				end
				local size = math.max(MIN_BLOCK_SIZE, length - t1 - t2)
				local center = (p1 + p2) / 2 + dir * ((t1 - t2) / 2) + X * alpha + Y * half
				local side = dir:Cross(Y).Unit
				if fromSolid then center -= Y * EDGE_LIFT end
				if blocks then
					blocks[edgeKey(edge.i, edge.j)] = { center = center, side = side, up = Y, width = width, thick = thick }
				end
				table.insert(records, {
					cf = CFrame.fromMatrix(center, side, Y, side:Cross(Y)),
					size = Vector3.new(width, thick, size),
					group = newGroup(),
					plane = f1.plane,
					tri = f1.tri or (not fromSolid and Geo.newTri()) or nil,
				})
			end
			counter += 1
			if counter % 50 == 0 then breathe() end
		end
		return reach
	end
	function Geo.edgesSolid(vertices, faces, thick, records, newGroup, planes, fromSolid, triIds)
		planes = planes or Geo.planes
		local remap = weld(vertices)
		local edges, order = {}, {}
		local counter = 0
		for faceIndex, face in ipairs(faces) do
			local ids = {}
			for _, i in ipairs(face) do
				if ids[#ids] ~= remap[i] then table.insert(ids, remap[i]) end
			end
			if #ids > 1 and ids[1] == ids[#ids] then table.remove(ids) end
			local count = #ids
			if count >= 3 then
				local normal = Vector3.zero
				for k = 1, count do
					normal += vertices[ids[k]]:Cross(vertices[ids[k % count + 1]])
				end
				if normal.Magnitude > 1e-9 then
					normal = normal.Unit
					local angles = {}
					for k = 1, count do
						local p, v, q = vertices[ids[(k - 2) % count + 1]], vertices[ids[k]], vertices[ids[k % count + 1]]
						angles[k] = cornerAngle(p, v, q)
						-- вогнутый угол (> 180) не должен укорачивать рамку
						if (v - p):Cross(q - v):Dot(normal) < -1e-9 then angles[k] = 2 * math.pi - angles[k] end
					end
					for k = 1, count do
						local nk = k % count + 1
						local i, j = ids[k], ids[nk]
						local key = edgeKey(i, j)
						if not edges[key] then
							edges[key] = { i = math.min(i, j), j = math.max(i, j), faces = {} }
							table.insert(order, edges[key])
						end
						local dir = (vertices[j] - vertices[i]).Unit
						table.insert(edges[key].faces, {
							tri = triIds and triIds[faceIndex] or nil,
							mate = {
								[i] = edgeKey(ids[(k - 2) % count + 1], i),
								[j] = edgeKey(j, ids[nk % count + 1]),
							},
							plane = planes[faceIndex],
							angles = { [i] = angles[k], [j] = angles[nk] },
							n = normal,
							m = normal:Cross(dir).Unit,
							weight = (angles[k] + angles[nk]) / 2,
						})
					end
				end
			end
			counter += 1
			if counter % 50 == 0 then breathe() end
		end
		local reach, sorted = {}, {}
		for index, edge in ipairs(order) do
			sorted[index] = { edge = edge, index = index, len = (vertices[edge.j] - vertices[edge.i]).Magnitude }
		end
		table.sort(sorted, function(p, q)
			if math.abs(p.len - q.len) > 1e-6 then return p.len > q.len end
			return p.index < q.index
		end)
		for _, item in ipairs(sorted) do
			local edge = item.edge
			local key = edgeKey(edge.i, edge.j)
			reach[key] = {}
			for _, v in ipairs({ edge.i, edge.j }) do
				local free = true
				for _, f in ipairs(edge.faces) do
					local angle = f.angles[v]
					local mate = reach[f.mate[v]]
					if angle and angle < math.pi / 2 - 1e-3 and mate and mate[v] then free = false end
				end
				reach[key][v] = free
			end
		end
		local half = thick / 2
		for _, edge in ipairs(order) do
			local p1, p2 = vertices[edge.i], vertices[edge.j]
			local length = (p2 - p1).Magnitude
			if length >= MIN_BLOCK_SIZE then
				local dir = (p2 - p1) / length
				local f1, f2 = edge.faces[1], edge.faces[2]
				local weighted = Vector3.zero
				for _, f in ipairs(edge.faces) do weighted += f.n * f.weight end
				if weighted.Magnitude < 1e-6 then weighted = f1.n end
				weighted = (weighted - dir * weighted:Dot(dir)).Unit
				local X, Y, alpha = f1.m, -weighted, half
				if #edge.faces == 1 then
					Y = -f1.n
				elseif #edge.faces == 2 then
					local cosT = math.clamp(f1.m:Dot(f2.m), -1, 1)
					local rest = f2.m - f1.m * cosT
					if rest.Magnitude > 0.02 then
						Y = rest.Unit
						if Y:Dot(f1.n) > 0 then
							Y = -f1.n
						else
							local sinT = math.sqrt(1 - cosT * cosT)
							alpha = half * (sinT + math.abs(cosT) + cosT) / sinT
							alpha = math.min(alpha, thick * 4)
						end
					elseif cosT < 0 then
						alpha = 0
					end
				end
				X = (X - Y * X:Dot(Y)).Unit
				local reached = reach[edgeKey(edge.i, edge.j)]
				local function setback(v)
					if reached[v] then return 0 end
					local far = thick * EDGE_GAP
					for _, f in ipairs(edge.faces) do
						local angle = f.angles[v]
						if angle and angle > 1e-3 and angle < math.pi / 2 then
							far = math.max(far, (math.abs(alpha) + half) / math.tan(angle))
						end
					end
					return far
				end
				local t1, t2, width = 0, 0, thick
				if t1 + t2 > length * 0.8 then
					local k = length * 0.8 / (t1 + t2)
					t1, t2, width, alpha = t1 * k, t2 * k, math.max(MIN_BLOCK_SIZE, thick * k), alpha * k
				end
				local size = math.max(MIN_BLOCK_SIZE, length - t1 - t2)
				local center = (p1 + p2) / 2 + dir * ((t1 - t2) / 2) + X * alpha + Y * half
				local side = dir:Cross(Y).Unit
				if fromSolid then center -= Y * EDGE_LIFT end
				table.insert(records, {
					cf = CFrame.fromMatrix(center, side, Y, side:Cross(Y)),
					size = Vector3.new(width, thick, size),
					group = newGroup(),
					plane = f1.plane,
					tri = f1.tri or (not fromSolid and Geo.newTri()) or nil,
				})
			end
			counter += 1
			if counter % 50 == 0 then breathe() end
		end
		return reach
	end
	function Geo.findPlanes(vertices, faces, newPlane)
		local remap = weld(vertices)
		local parent, normals, byEdge = {}, {}, {}
		local function find(i)
			while parent[i] ~= i do
				parent[i] = parent[parent[i]]
				i = parent[i]
			end
			return i
		end
		for fi, face in ipairs(faces) do
			parent[fi] = fi
			local normal = Vector3.zero
			for k = 1, #face do
				normal += vertices[face[k]]:Cross(vertices[face[k % #face + 1]])
			end
			normals[fi] = normal.Magnitude > 1e-9 and normal.Unit or Vector3.zero
			for k = 1, #face do
				local key = edgeKey(remap[face[k]], remap[face[k % #face + 1]])
				local list = byEdge[key]
				if not list then
					byEdge[key] = { fi }
				else
					for _, other in ipairs(list) do
						if normals[fi]:Dot(normals[other]) > 0.999 then parent[find(fi)] = find(other) end
					end
					table.insert(list, fi)
				end
			end
			if fi % 50 == 0 then breathe() end
		end
		local ids, result = {}, {}
		for fi = 1, #faces do
			local root = find(fi)
			ids[root] = ids[root] or newPlane()
			result[fi] = ids[root]
		end
		return result
	end
	function Geo.wire(vertices, faces, thick, records, newGroup, seen)
		local remap = weld(vertices)
		local counter = 0
		for faceIndex, face in ipairs(faces) do
			for k = 1, #face do
				local i, j = remap[face[k]], remap[face[k % #face + 1]]
				local key = edgeKey(i, j)
				local a, b = vertices[i], vertices[j]
				if not seen[key] and (b - a).Magnitude >= MIN_BLOCK_SIZE then
					seen[key] = true
					table.insert(records, {
						cf = CFrame.lookAt((a + b) / 2, b),
						size = Vector3.new(thick, thick, (b - a).Magnitude),
						group = newGroup(),
						plane = Geo.planes[faceIndex],
					})
				end
			end
			counter += 1
			if counter % 50 == 0 then breathe() end
		end
	end
	function Geo.face(vertices, faces, thick, records, newGroup)
		local counter = 0
		for faceIndex, face in ipairs(faces) do
			local group = newGroup()
			for j = 2, #face - 1 do
				local p = { vertices[face[1]], vertices[face[j]], vertices[face[j + 1]] }
				local best = nil
				for i = 1, 3 do
					local p1, p2, p3 = p[i], p[i % 3 + 1], p[(i + 1) % 3 + 1]
					local e = p2 - p1
					local cr = e:Cross(p3 - p1)
					if e.Magnitude > 1e-4 and cr.Magnitude > 1e-6 then
						local X, Z = e.Unit, cr.Unit
						local Y = Z:Cross(X)
						local x3 = (p3 - p1):Dot(X)
						local x0, x1 = math.min(0, x3), math.max(e.Magnitude, x3)
						local h = (p3 - p1):Dot(Y)
						local area = (x1 - x0) * h
						if not best or area < best.area then
							best = {
								area = area,
								cf = CFrame.fromMatrix(p1 + X * ((x0 + x1) / 2) + Y * (h / 2), X, Y, Z),
								size = Vector3.new(math.max(MIN_BLOCK_SIZE, x1 - x0), math.max(MIN_BLOCK_SIZE, h), thick),
							}
						end
					end
				end
				if best then
					table.insert(records, { cf = best.cf, size = best.size, group = group, plane = Geo.planes[faceIndex], tri = Geo.newTri() })
				end
			end
			counter += 1
			if counter % 50 == 0 then breathe() end
		end
	end
end
if CoreGui:FindFirstChild("BABFT_ObjUltra") then
	CoreGui.BABFT_ObjUltra:Destroy()
end
local Neon = {
	bg = Color3.fromRGB(10, 10, 18),
	panel = Color3.fromRGB(17, 18, 31),
	panel2 = Color3.fromRGB(24, 25, 44),
	dark = Color3.fromRGB(14, 15, 26),
	input = Color3.fromRGB(25, 26, 43),
	purple = Color3.fromRGB(130, 75, 255),
	blue = Color3.fromRGB(45, 130, 255),
	green = Color3.fromRGB(40, 220, 145),
	white = Color3.fromRGB(235, 235, 250),
	muted = Color3.fromRGB(135, 140, 165),
	stroke = Color3.fromRGB(65, 60, 105),
	soft = Color3.fromRGB(65, 90, 155),
	deep = Color3.fromRGB(45, 65, 115),
	violet = Color3.fromRGB(95, 60, 140),
	ok = Color3.fromRGB(35, 105, 75),
	danger = Color3.fromRGB(105, 38, 65),
	track = Color3.fromRGB(40, 42, 65),
}
function new(class, props, parent)
	local o = Instance.new(class)
	for k, v in pairs(props) do o[k] = v end
	o.Parent = parent
	return o
end
function corner(o, r)
	new("UICorner", { CornerRadius = UDim.new(0, r or 8) }, o)
end
function outline(o)
	new("UIStroke", { Color = Neon.stroke, Transparency = 0.25, Thickness = 1 }, o)
end
function frame(parent, pos, size, color)
	local f = new("Frame", { Position = pos, Size = size, BackgroundColor3 = color or Neon.panel, BorderSizePixel = 0 }, parent)
	corner(f, 6)
	outline(f)
	return f
end
function label(parent, text, pos, size, textSize, color)
	return new("TextLabel", {
		BackgroundTransparency = 1, Position = pos, Size = size, Text = text,
		TextColor3 = color or Neon.white, Font = Enum.Font.GothamBold, TextSize = textSize or 9,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, parent)
end
function button(parent, text, pos, size, color, onClick)
	local b = new("TextButton", {
		Text = text, Position = pos, Size = size, BackgroundColor3 = color or Neon.panel2,
		TextColor3 = Neon.white, Font = Enum.Font.GothamBold, TextSize = 8, BorderSizePixel = 0,
	}, parent)
	corner(b, 6)
	local press = new("UIScale", {}, b)
	local hovered = false
	local function zoom(v, time, style)
		if Neon.anim == false then v = 1 end
		TweenService:Create(press, TweenInfo.new(time or 0.18, style or Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Scale = v }):Play()
	end
	b.MouseButton1Down:Connect(function() zoom(0.94, 0.1) end)
	b.MouseButton1Up:Connect(function() zoom(hovered and 1.03 or 1, 0.25) end)
	b.MouseEnter:Connect(function() hovered = true zoom(1.03) end)
	b.MouseLeave:Connect(function() hovered = false zoom(1, 0.25) end)
	b.InputBegan:Connect(function(i)
		if Neon.anim == false or b.Text == "" or not isPointer(i) then return end
		b.ClipsDescendants = true
		local x, y = i.Position.X - b.AbsolutePosition.X, i.Position.Y - b.AbsolutePosition.Y
		local ripple = new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(0, 0),
			BackgroundColor3 = Color3.new(1, 1, 1), BackgroundTransparency = 0.7, BorderSizePixel = 0, ZIndex = b.ZIndex,
		}, b)
		new("UICorner", { CornerRadius = UDim.new(1, 0) }, ripple)
		local reach = math.max(b.AbsoluteSize.X, b.AbsoluteSize.Y) * 2.2
		local info = TweenInfo.new(0.5, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
		TweenService:Create(ripple, info, { Size = UDim2.fromOffset(reach, reach), BackgroundTransparency = 1 }):Play()
		task.delay(0.55, function() ripple:Destroy() end)
	end)
	if onClick then b.MouseButton1Click:Connect(onClick) end
	return b
end
function input(parent, pos, size, default, placeholder)
	local t = new("TextBox", {
		Position = pos, Size = size, Text = default, PlaceholderText = placeholder,
		BackgroundColor3 = Neon.input, TextColor3 = Neon.white, PlaceholderColor3 = Neon.muted,
		Font = Enum.Font.Gotham, TextSize = 8, BorderSizePixel = 0, ClearTextOnFocus = false,
	}, parent)
	corner(t, 6)
	return t
end
function scroller(parent, pos, size)
	local s = new("ScrollingFrame", {
		Position = pos, Size = size, BackgroundColor3 = Neon.dark, BorderSizePixel = 0,
		ScrollBarThickness = 3, CanvasSize = UDim2.new(0, 0, 0, 0),
	}, parent)
	local layout = new("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }, s)
	layout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
		s.CanvasSize = UDim2.new(0, 0, 0, layout.AbsoluteContentSize.Y + 4)
	end)
	return s
end
function isPointer(i)
	return i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch
end
function slider(parent, text, y, minValue, maxValue, initial, onChange)
	label(parent, text, UDim2.fromOffset(8, y), UDim2.fromOffset(50, 16), 8)
	local left = 24
	if #text > 1 then left = 60 end
	local track = frame(parent, UDim2.fromOffset(left, y + 5), UDim2.new(1, -(left + 36), 0, 6), Neon.track)
	local fill = frame(track, UDim2.fromOffset(0, 0), UDim2.new(0, 0, 1, 0), Neon.purple)
	local handle = button(track, "", UDim2.fromOffset(0, 0), UDim2.fromOffset(12, 12), Neon.white)
	local valueLabel = label(parent, "", UDim2.new(1, -32, 0, y), UDim2.fromOffset(26, 16), 8)
	valueLabel.TextXAlignment = Enum.TextXAlignment.Right
	local value, dragging = initial, false
	local function set(v)
		value = math.clamp(math.floor(v + 0.5), minValue, maxValue)
		local rel = (value - minValue) / (maxValue - minValue)
		fill.Size = UDim2.new(rel, 0, 1, 0)
		handle.Position = UDim2.new(rel, -6, 0.5, -6)
		valueLabel.Text = tostring(value)
	end
	local function fromX(x)
		local rel = math.clamp((x - track.AbsolutePosition.X) / math.max(track.AbsoluteSize.X, 1), 0, 1)
		set(minValue + rel * (maxValue - minValue))
		onChange(value)
	end
	local function began(i)
		if isPointer(i) then dragging = true fromX(i.Position.X) end
	end
	handle.InputBegan:Connect(began)
	track.InputBegan:Connect(began)
	connect(UserInputService.InputChanged, function(i)
		if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
			fromX(i.Position.X)
		end
	end)
	connect(UserInputService.InputEnded, function(i)
		if isPointer(i) then dragging = false end
	end)
	set(initial)
	return { set = set, get = function() return value end }
end
local Mode = "Solid"
local ColorMode = "Static"
local Color1 = Color3.fromRGB(34, 111, 37)
local Color2 = Color3.fromRGB(186, 197, 207)
local materials = {
	"PlasticBlock", "GlassBlock", "MetalBlock", "WoodBlock", "NeonBlock", "FabricBlock",
	"GraniteBlock", "MarbleBlock", "SlateBlock", "BrickBlock", "CobblestoneBlock",
	"GrassBlock", "IceBlock", "SandBlock", "ConcreteBlock", "CorrodedMetalBlock", "PebbleBlock",
}
local defaultMaterial = "MetalBlock"
local selectedFile = nil
local Look = { alpha = 0, stops = nil, dir = "Y" }
local model = nil
local previewFolder = nil
local respawn
local previewOrigin = Vector3.zero
local previewOffset = Vector3.zero
local previewRotation = CFrame.identity
local selected = {}
local ScreenGui = new("ScreenGui", { Name = "BABFT_ObjUltra", DisplayOrder = 999, ZIndexBehavior = Enum.ZIndexBehavior.Sibling }, CoreGui)
local Main = frame(ScreenGui, UDim2.fromScale(0.5, 0.5), UDim2.fromOffset(760, 520), Neon.bg)
Main.AnchorPoint = Vector2.new(0.5, 0.5)
Main.Active = true
Main.Draggable = true
local uiScale = new("UIScale", {}, Main)
local Header = frame(Main, UDim2.fromOffset(8, 8), UDim2.new(1, -16, 0, 40))
label(Header, "♛", UDim2.fromOffset(10, 0), UDim2.fromOffset(28, 40), 18, Neon.purple)
label(Header, "BALKON CONVERTER ++", UDim2.fromOffset(38, 3), UDim2.fromOffset(280, 18), 12)
label(Header, "Build a Boat for Treasure • OBJ Import System", UDim2.fromOffset(39, 21), UDim2.fromOffset(300, 12), 7, Neon.muted)
local StatsFrame = new("Frame", { Position = UDim2.fromOffset(8, 54), Size = UDim2.new(1, -16, 0, 34), BackgroundTransparency = 1 }, Main)
function stat(x, title, accent)
	local f = frame(StatsFrame, UDim2.new(x, 0, 0, 0), UDim2.new(1/4, -5, 1, 0))
	label(f, title, UDim2.fromOffset(7, 2), UDim2.new(1, -14, 0, 10), 7, Neon.muted)
	return label(f, "0", UDim2.fromOffset(7, 13), UDim2.new(1, -14, 0, 17), 11, accent)
end
local StatBlocks = stat(0, "BLOCK COUNT", Neon.blue)
local StatObjects = stat(1/4, "OBJECTS", Neon.purple)
local StatPolygons = stat(2/4, "POLYGONS", Neon.green)
local StatTriangles = stat(3/4, "TRIANGLES", Neon.green)
local Left = new("ScrollingFrame", {
	Position = UDim2.fromOffset(8, 94), Size = UDim2.fromOffset(245, 418), BackgroundColor3 = Neon.panel,
	BorderSizePixel = 0, ScrollBarThickness = 3, CanvasSize = UDim2.fromOffset(0, 646),
}, Main)
corner(Left, 8)
local Right = frame(Main, UDim2.fromOffset(259, 94), UDim2.new(1, -267, 0, 418))
local Build = frame(Right, UDim2.fromOffset(8, 166), UDim2.new(1, -16, 0, 88))
label(Build, "7. BUILD", UDim2.fromOffset(8, 4), UDim2.fromOffset(80, 12))
local Status = label(Build, "Ready", UDim2.fromOffset(10, 18), UDim2.new(1, -20, 0, 14), 8, Neon.green)
local ProgressBG = frame(Build, UDim2.fromOffset(10, 34), UDim2.new(1, -20, 0, 3), Neon.track)
local ProgressBar = frame(ProgressBG, UDim2.fromOffset(0, 0), UDim2.new(0, 0, 1, 0), Neon.purple)
function progress(x)
	TweenService:Create(ProgressBar, TweenInfo.new(0.25, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
		{ Size = UDim2.new(math.clamp(x, 0, 1), 0, 1, 0) }):Play()
end
function updateStats()
	local blocks, objects = 0, 0
	if model then
		objects = #model.objects
		for _, object in ipairs(model.objects) do
			if not object.hidden then blocks += #object.records end
		end
	end
	StatBlocks.Text = tostring(blocks)
	StatObjects.Text = tostring(objects)
	StatPolygons.Text = tostring(model and model.polygons or 0)
	StatTriangles.Text = tostring(model and model.triangles or 0)
end
function alphaFor(record)
	return (record.owner and record.owner.transparency or record.alpha or Look.alpha) / 100
end
function gradientAt(alpha)
	local stops = Look.stops
	if not stops then return Color1:Lerp(Color2, alpha) end
	local x = alpha * (#stops - 1)
	local i = math.min(math.floor(x) + 1, #stops - 1)
	return stops[i]:Lerp(stops[i + 1], x - (i - 1))
end
Look.undo, Look.redo = {}, {}
function Look.snapshot()
	local state = { model = model, offset = previewOffset, rotation = previewRotation, objects = {} }
	for i, object in ipairs(model.objects) do
		state.objects[i] = { object = object, color = object.color, transparency = object.transparency,
			hidden = object.hidden, material = object.material, records = object.records }
	end
	return state
end
function Look.push()
	if not model then return end
	table.insert(Look.undo, Look.snapshot())
	if #Look.undo > 50 then table.remove(Look.undo, 1) end
	table.clear(Look.redo)
end
function colorFor(record)
	if record.paint then return record.paint end
	if record.owner and record.owner.color then return record.owner.color end
	if ColorMode == "Rainbow" then
		if record.tri then return Color3.fromHSV((record.tri * 0.618034) % 1, 0.8, 1) end
		return model.groupColors[record.group]
	elseif ColorMode == "Multi" then
		return Color3.fromHSV((record.index * 0.618034) % 1, 0.75, 1)
	elseif ColorMode == "Gradient" then
		local alpha = 0.5
		local pos = record.cf.Position
		if Look.dir == "RADIAL" then
			local radius = (model.high - model.low).Magnitude / 2
			if radius > 1e-4 then alpha = math.clamp((pos - model.pivot).Magnitude / radius, 0, 1) end
		else
			local range = model.high[Look.dir] - model.low[Look.dir]
			if range > 1e-4 then alpha = math.clamp((pos[Look.dir] - model.low[Look.dir]) / range, 0, 1) end
		end
		return gradientAt(alpha)
	end
	return Color1
end
function worldCF(record)
	local shift = previewOrigin + previewOffset
	return CFrame.new(shift + model.pivot) * previewRotation * CFrame.new(-model.pivot) * record.cf
end
local recoloring, recolorAgain = false, false
function recolor()
	if recoloring then recolorAgain = true return end
	if not model or not previewFolder then return end
	recoloring = true
	task.spawn(function()
		repeat
			recolorAgain = false
			local target = model
			local started = os.clock()
			for _, object in ipairs(target.objects) do
				for i, part in ipairs(object.parts) do
					if model ~= target then break end
					if part and part.Parent then
						part.Color = colorFor(object.records[i])
						part.Transparency = alphaFor(object.records[i])
					end
					if os.clock() - started > FRAME_BUDGET then
						RunService.Heartbeat:Wait()
						started = os.clock()
					end
				end
			end
		until not recolorAgain
		recoloring = false
	end)
end
local FileMenu, MaterialMenu
function heading(text, y)
	label(Left, text, UDim2.fromOffset(8, y), UDim2.new(1, -16, 0, 15))
end
function menuItem(menu, text, onClick)
	local b = button(menu, text, UDim2.fromOffset(0, 0), UDim2.new(1, -4, 0, 18), Neon.panel2, onClick)
	b.ZIndex = 1001
	return b
end
function clearMenu(menu)
	for _, c in ipairs(menu:GetChildren()) do
		if c:IsA("TextButton") then c:Destroy() end
	end
end
heading("1. IMPORT", 4)
local FileBtn
FileBtn = button(Left, "SELECT OBJ FILE", UDim2.fromOffset(8, 21), UDim2.new(1, -16, 0, 22), Neon.purple, function()
	MaterialMenu.Visible = false
	FileMenu.Visible = not FileMenu.Visible
	if not FileMenu.Visible then return end
	clearMenu(FileMenu)
	if not listfiles or not isfile then menuItem(FileMenu, "File browsing unavailable") return end
	local ok, files = pcall(listfiles, "")
	if not ok or type(files) ~= "table" then menuItem(FileMenu, "Cannot read files") return end
	table.sort(files)
	local found = 0
	for _, path in ipairs(files) do
		if type(path) == "string" and (path:lower():match("%.obj$") or path:lower():match("%.glb$") or path:lower():match("%.stl$") or path:lower():match("%.ply$")) and isfile(path) then
			found += 1
			local name = path:match("[^/\\]+$") or path
			menuItem(FileMenu, name, function()
				selectedFile = path
				FileBtn.Text = name
				FileMenu.Visible = false
			end)
		end
	end
	if found == 0 then menuItem(FileMenu, "No OBJ, GLB, STL or PLY files found") end
end)
heading("2. FORMAT", 48)
local modeButtons = {}
function refreshModes()
	for key, b in pairs(modeButtons) do
		b.BackgroundColor3 = key == Mode and Neon.purple or Neon.panel2
	end
end
for i, key in ipairs({ "Wire", "Face", "Solid", "Edges" }) do
	modeButtons[key] = button(Left, key:upper(), UDim2.new((i - 1) * 0.25, 6, 0, 65), UDim2.new(0.25, -8, 0, 20), nil, function()
		Mode = key
		refreshModes()
	end)
end
refreshModes()
local ScaleInput = input(Left, UDim2.fromOffset(8, 89), UDim2.new(0.5, -11, 0, 18), "1", "Scale")
local ThickInput = input(Left, UDim2.new(0.5, 3, 0, 89), UDim2.new(0.5, -11, 0, 18), "0.2", "Thick")
heading("3. MATERIAL", 130)
local MaterialBtn
MaterialBtn = button(Left, "MATERIAL: " .. defaultMaterial, UDim2.fromOffset(8, 147), UDim2.new(1, -16, 0, 20), nil, function()
	FileMenu.Visible = false
	MaterialMenu.Visible = not MaterialMenu.Visible
	if not MaterialMenu.Visible then return end
	clearMenu(MaterialMenu)
	for _, material in ipairs(materials) do
		menuItem(MaterialMenu, material, function()
			Look.push()
			defaultMaterial = material
			MaterialBtn.Text = "MATERIAL: " .. material
			if model then
				for _, object in ipairs(model.objects) do object.material = material end
			end
			MaterialMenu.Visible = false
			respawn()
		end)
	end
end)
heading("4. COLOR MODE", 171)
local colorButtons = {}
local sliders1, sliders2 = {}, {}
local previewGradient, colorInfo
function refreshColorUI()
	for key, b in pairs(colorButtons) do
		b.BackgroundColor3 = key == ColorMode and Neon.purple or Neon.panel2
	end
	local second = ColorMode == "Gradient" and Color2 or Color1
	if ColorMode == "Gradient" and Look.stops then
		local points = {}
		for i, c in ipairs(Look.stops) do
			points[i] = ColorSequenceKeypoint.new((i - 1) / (#Look.stops - 1), c)
		end
		previewGradient.Color = ColorSequence.new(points)
	else
		previewGradient.Color = ColorSequence.new(Color1, second)
	end
	local r, g, b = math.floor(Color1.R * 255 + 0.5), math.floor(Color1.G * 255 + 0.5), math.floor(Color1.B * 255 + 0.5)
	colorInfo.Text = string.format("Current: RGB(%d,%d,%d) %s", r, g, b,
		string.format("#%02X%02X%02X", r, g, b))
	recolor()
end
function setColors(c1, c2)
	Color1, Color2 = c1, c2
	sliders1[1].set(c1.R * 255) sliders1[2].set(c1.G * 255) sliders1[3].set(c1.B * 255)
	sliders2[1].set(c2.R * 255) sliders2[2].set(c2.G * 255) sliders2[3].set(c2.B * 255)
end
for i, key in ipairs({ "Static", "Gradient", "Random", "Rainbow", "Multi" }) do
	colorButtons[key] = button(Left, key, UDim2.new((i - 1) * 0.2, 4, 0, 187), UDim2.new(0.2, -6, 0, 20), nil, function()
		ColorMode = key
		if key == "Random" then
			Look.stops = nil
			setColors(Color3.fromRGB(math.random(0, 255), math.random(0, 255), math.random(0, 255)),
				Color3.fromRGB(math.random(0, 255), math.random(0, 255), math.random(0, 255)))
		end
		refreshColorUI()
	end)
end
function colorPanel(title, y, initial, list, apply)
	local panel = frame(Left, UDim2.fromOffset(8, y), UDim2.new(1, -16, 0, 66), Neon.dark)
	label(panel, title, UDim2.fromOffset(6, 3), UDim2.fromOffset(120, 12), 7, Neon.muted)
	local values = { initial.R * 255, initial.G * 255, initial.B * 255 }
	for i, name in ipairs({ "R", "G", "B" }) do
		list[i] = slider(panel, name, 16 + (i - 1) * 17, 0, 255, values[i], function()
			apply(Color3.fromRGB(list[1].get(), list[2].get(), list[3].get()))
			Look.stops = nil
			refreshColorUI()
		end)
	end
end
colorPanel("COLOR 1 (START)", 211, Color1, sliders1, function(c) Color1 = c end)
colorPanel("COLOR 2 (END)", 281, Color2, sliders2, function(c) Color2 = c end)
local bar = frame(Left, UDim2.fromOffset(8, 353), UDim2.new(1, -16, 0, 9), Color3.new(1, 1, 1))
previewGradient = new("UIGradient", {}, bar)
colorInfo = label(Left, "", UDim2.fromOffset(8, 366), UDim2.new(1, -16, 0, 14), 7, Neon.muted)
local presets = frame(Left, UDim2.fromOffset(8, 384), UDim2.new(1, -16, 0, 58), Neon.dark)
label(presets, "PRESETS", UDim2.fromOffset(6, 2), UDim2.fromOffset(80, 12), 7, Neon.muted)
local presetColors = {
	{ Color3.fromRGB(255, 0, 0), Color3.fromRGB(0, 0, 255) },
	{ Color3.fromRGB(0, 255, 0), Color3.fromRGB(255, 255, 0) },
	{ Color3.fromRGB(255, 165, 0), Color3.fromRGB(128, 0, 128) },
	{ Color3.fromRGB(0, 255, 255), Color3.fromRGB(255, 0, 255) },
	{ Color3.fromRGB(0, 0, 0), Color3.fromRGB(255, 255, 255) },
	{ Color3.fromRGB(255, 255, 255), Color3.fromRGB(0, 0, 0) },
	{ Color3.fromRGB(34, 111, 37), Color3.fromRGB(186, 197, 207) },
	{ Color3.fromRGB(255, 69, 0), Color3.fromRGB(75, 0, 130) },
}
for i, pair in ipairs(presetColors) do
	local col, row = (i - 1) % 4, math.floor((i - 1) / 4)
	local b = button(presets, "", UDim2.fromOffset(6 + col * 54, 16 + row * 20), UDim2.fromOffset(48, 17), Color3.new(1, 1, 1), function()
		ColorMode = "Gradient"
		Look.stops = nil
		setColors(pair[1], pair[2])
		refreshColorUI()
	end)
	new("UIGradient", { Color = ColorSequence.new(pair[1], pair[2]) }, b)
end
do
	local panel = frame(Left, UDim2.fromOffset(8, 448), UDim2.new(1, -16, 0, 24), Neon.dark)
	slider(panel, "ALPHA %", 4, 0, 100, 0, function(v)
		Look.alpha = v
		recolor()
	end)
	local multi = frame(Left, UDim2.fromOffset(8, 476), UDim2.new(1, -16, 0, 58), Neon.dark)
	label(multi, "MULTI GRADIENTS", UDim2.fromOffset(6, 2), UDim2.fromOffset(120, 12), 7, Neon.muted)
	local rgb = Color3.fromRGB
	local list = {
		{ rgb(255, 0, 0), rgb(255, 165, 0), rgb(255, 255, 0), rgb(0, 200, 0), rgb(0, 120, 255), rgb(150, 0, 255) },
		{ rgb(40, 0, 0), rgb(200, 20, 0), rgb(255, 140, 0), rgb(255, 240, 120) },
		{ rgb(0, 10, 60), rgb(0, 90, 180), rgb(0, 200, 210), rgb(220, 255, 250) },
		{ rgb(40, 20, 90), rgb(150, 40, 140), rgb(255, 90, 90), rgb(255, 200, 90) },
		{ rgb(50, 30, 15), rgb(30, 110, 40), rgb(120, 190, 70), rgb(240, 240, 240) },
		{ rgb(0, 20, 40), rgb(0, 255, 150), rgb(60, 160, 255), rgb(170, 70, 255) },
		{ rgb(255, 120, 180), rgb(255, 240, 250), rgb(110, 210, 255) },
		{ rgb(20, 20, 25), rgb(110, 115, 130), rgb(240, 240, 250), rgb(90, 95, 110) },
	}
	for i, stops in ipairs(list) do
		local col, row = (i - 1) % 4, math.floor((i - 1) / 4)
		local b = button(multi, "", UDim2.fromOffset(6 + col * 54, 16 + row * 20), UDim2.fromOffset(48, 17), Color3.new(1, 1, 1), function()
			ColorMode = "Gradient"
			setColors(stops[1], stops[#stops])
			Look.stops = stops
			refreshColorUI()
		end)
		local points = {}
		for k, c in ipairs(stops) do
			points[k] = ColorSequenceKeypoint.new((k - 1) / (#stops - 1), c)
		end
		new("UIGradient", { Color = ColorSequence.new(points) }, b)
	end
end
do
	local names = { Y = "BOTTOM → TOP (Y)", X = "LEFT → RIGHT (X)", Z = "FRONT → BACK (Z)", RADIAL = "CENTER → OUT" }
	local nextDir = { Y = "X", X = "Z", Z = "RADIAL", RADIAL = "Y" }
	local b
	b = button(Left, "DIRECTION: " .. names[Look.dir], UDim2.fromOffset(8, 538), UDim2.new(1, -16, 0, 22), nil, function()
		Look.dir = nextDir[Look.dir]
		b.Text = "DIRECTION: " .. names[Look.dir]
		recolor()
	end)
end
do
	local panel = frame(Left, UDim2.fromOffset(8, 564), UDim2.new(1, -16, 0, 78), Neon.dark)
	local function field(text, x, y, default, hint)
		label(panel, text, UDim2.fromOffset(x, y), UDim2.fromOffset(34, 18), 7, Neon.muted)
		return input(panel, UDim2.fromOffset(x + 34, y), UDim2.fromOffset(38, 18), default, hint)
	end
	Look.detailBox = field("DETAIL%", 6, 4, "100", "%")
	Look.limitBox = field("LIMIT", 82, 4, "", "off")
	Look.sx = field("SIZE X", 6, 28, "1", "X")
	Look.sy = field("Y", 82, 28, "1", "Y")
	Look.sz = field("Z", 158, 28, "1", "Z")
	for i, axis in ipairs({ "x", "y", "z" }) do
		local b
		b = button(panel, "MIRROR " .. axis:upper(), UDim2.fromOffset(6 + (i - 1) * 74, 54), UDim2.fromOffset(68, 18), nil, function()
			Look["m" .. axis] = not Look["m" .. axis]
			b.BackgroundColor3 = Look["m" .. axis] and Neon.purple or Neon.panel2
			Status.Text = "Press PREVIEW to apply"
		end)
	end
end
FileMenu = scroller(Left, UDim2.fromOffset(8, 45), UDim2.new(1, -16, 0, 100))
FileMenu.Visible, FileMenu.ZIndex = false, 1000
MaterialMenu = scroller(Left, UDim2.fromOffset(8, 209), UDim2.new(1, -16, 0, 110))
MaterialMenu.Visible, MaterialMenu.ZIndex = false, 1000
do
	local RAW = "https://raw.githubusercontent.com/"
	local catalog = {}
	for _, name in ipairs({ "cow", "suzanne", "alligator", "teapot", "stanford-bunny", "fandisk", "beetle",
		"beetle-alt", "homer", "cheburashka", "woody", "spot", "rocker-arm" }) do
		table.insert(catalog, { name = name, url = RAW .. "alecjacobson/common-3d-test-models/HEAD/data/" .. name .. ".obj" })
	end
	for _, path in ipairs({ "tree.obj", "male02/male02.obj", "female02/female02.obj", "walt/WaltHead.obj" }) do
		table.insert(catalog, { name = path:match("([^/]+)%.obj$"), url = RAW .. "mrdoob/three.js/HEAD/examples/models/obj/" .. path })
	end
	local panel = frame(Left, UDim2.fromOffset(8, 45), UDim2.new(1, -16, 0, 220), Neon.dark)
	panel.Visible, panel.ZIndex = false, 1100
	local query = input(panel, UDim2.fromOffset(4, 4), UDim2.new(1, -52, 0, 20), "", "name / owner/repo / URL")
	local results = scroller(panel, UDim2.fromOffset(4, 28), UDim2.new(1, -8, 1, -32))
	local function choose(path)
		selectedFile = path
		FileBtn.Text = path
		panel.Visible = false
	end
	local function download(name, url)
		if not writefile then Status.Text = "File functions unavailable!" return end
		Status.Text = "Downloading " .. name .. "..."
		task.spawn(function()
			local ok, data = pcall(function() return game:HttpGet(url) end)
			if not ok or type(data) ~= "string" or not ("\n" .. data):find("\nv ") then
				Status.Text = "Download failed or not an OBJ file"
				return
			end
			local file = name:gsub("[^%w%-_]", "_") .. ".obj"
			writefile(file, data)
			choose(file)
			Status.Text = "Downloaded: " .. file
		end)
	end
	local function search()
		clearMenu(results)
		local text = query.Text:gsub("^%s+", ""):gsub("%s+$", "")
		if text:lower():find("sketchfab.com", 1, true) then
			local uid = Look.sketchfabUid(text)
			if not uid then Status.Text = "Bad Sketchfab model link" return end
			if not writefile or not readfile then Status.Text = "File functions unavailable!" return end
			if activeJob then Status.Text = "Already working..." return end
			currentJob += 1
			local job = currentJob
			activeJob, lastWait = job, os.clock()
			task.spawn(function()
				local ok, err = pcall(function()
					local read, token = pcall(readfile, "balkon_sketchfab.txt")
					if not read or token:gsub("%s", "") == "" then
						error("No API token: enter it in CATALOGS > 3D MODELS", 0)
					end
					progress(0.1)
					local info = Look.sketchfabInfo(uid)
					breathe()
					if not info.isDownloadable then error("The author did not allow downloading this model", 0) end
					local model = Look.sketchfabFetch(uid, token, function(t) breathe() Status.Text = t progress(0.4) end, breathe)
					breathe()
					local file = "sf_" .. uid .. ".obj"
					writefile(file, model.obj)
					choose(file)
					progress(1)
					Status.Text = string.format("Loaded: %d triangles [%s]. Press PREVIEW", model.tris, model.note)
				end)
				if activeJob == job then activeJob = nil end
				if not ok then Status.Text = tostring(err):gsub("^.-:%d+: ", "") end
			end)
			return
		end
		if text:match("^https?://") then
			download(text:match("([^/?]+)%.obj") or "model", text)
			return
		end
		local repo = text:match("^[%w%-_%.]+/[%w%-_%.]+$")
		if repo then
			menuItem(results, "Searching " .. repo .. "...")
			task.spawn(function()
				local ok, data = pcall(function()
					return HttpService:JSONDecode(game:HttpGet("https://api.github.com/repos/" .. repo .. "/git/trees/HEAD?recursive=1"))
				end)
				clearMenu(results)
				if not ok or not data.tree then
					menuItem(results, "Repo not found or GitHub limit, try later")
					return
				end
				local found = 0
				for _, item in ipairs(data.tree) do
					if item.path:lower():match("%.obj$") and (item.size or 0) < 3000000 and found < 60 then
						found += 1
						local name = item.path:match("([^/]+)%.[^.]+$")
						local encoded = item.path:gsub(" ", "%%20")
						menuItem(results, string.format("%s (%d KB)", name, item.size // 1024), function()
							download(name, RAW .. repo .. "/HEAD/" .. encoded)
						end)
					end
				end
				if found == 0 then menuItem(results, "No OBJ files in this repo") end
			end)
			return
		end
		local lower, found = text:lower(), 0
		if listfiles then
			local ok, files = pcall(listfiles, "")
			for _, path in ipairs(ok and files or {}) do
				local name = path:match("[^/\\]+$") or path
				if name:lower():match("%.obj$") and name:lower():find(lower, 1, true) then
					found += 1
					menuItem(results, "[FILE] " .. name, function() choose(path) end)
				end
			end
		end
		for _, item in ipairs(catalog) do
			if item.name:lower():find(lower, 1, true) then
				found += 1
				menuItem(results, "[WEB] " .. item.name, function() download(item.name, item.url) end)
			end
		end
		if found == 0 then menuItem(results, "Nothing found") end
	end
	query.FocusLost:Connect(search)
	FileBtn.Size = UDim2.new(0.68, -10, 0, 22)
	button(Left, "SEARCH", UDim2.new(0.68, 2, 0, 21), UDim2.new(0.32, -10, 0, 22), Neon.blue, function()
		FileMenu.Visible, MaterialMenu.Visible = false, false
		panel.Visible = not panel.Visible
		if panel.Visible then search() end
	end)
end
refreshColorUI()
label(Right, "6. OBJECT EDITOR", UDim2.fromOffset(8, 4), UDim2.new(1, -16, 0, 14))
label(Right, "Select OBJ sections and assign their block material", UDim2.fromOffset(8, 19), UDim2.new(1, -16, 0, 11), 7, Neon.muted)
local Editor = frame(Right, UDim2.fromOffset(8, 34), UDim2.new(1, -16, 0, 126), Neon.panel2)
local ObjectList = scroller(Editor, UDim2.fromOffset(5, 5), UDim2.new(0.5, -8, 1, -32))
local refreshObjects
function showObjects(only)
	if not model or not previewFolder then Status.Text = "Create preview first" return end
	for _, object in ipairs(model.objects) do
		if not only then object.hidden = nil end
		if object.folder then
			object.folder.Parent = (not object.hidden and (not only or only[object])) and previewFolder or nil
		end
	end
	Status.Text = only and "Showing selected objects" or "All parts restored"
	if not only then refreshObjects() updateStats() end
end
local highlights = {}
refreshObjects = function()
	for _, h in ipairs(highlights) do h:Destroy() end
	table.clear(highlights)
	Look.outline = (Look.outline or 0) + 1
	local mine, parts = Look.outline, {}
	for object in pairs(selected) do
		for _, part in ipairs(object.parts) do
			if #parts >= 6000 then break end
			table.insert(parts, part)
		end
	end
	task.spawn(function()
		for i, part in ipairs(parts) do
			if mine ~= Look.outline then return end
			table.insert(highlights, new("SelectionBox", { Adornee = part, LineThickness = 0.01,
				Color3 = Color3.fromRGB(0, 180, 0), SurfaceColor3 = Color3.fromRGB(75, 255, 75),
				SurfaceTransparency = 0.7 }, CoreGui))
			if i % 250 == 0 then task.wait() end
		end
	end)
	for _, c in ipairs(ObjectList:GetChildren()) do
		if c:IsA("Frame") then c:Destroy() end
	end
	if not model then return end
	for index, object in ipairs(model.objects) do
		local row = new("Frame", { Size = UDim2.new(1, -4, 0, 19), BackgroundTransparency = 1, LayoutOrder = index }, ObjectList)
		local mark = (selected[object] and "[✓] " or "[ ] ") .. (object.hidden and "(hidden) " or "")
		button(row, mark .. "[" .. #object.records .. "] " .. object.name, UDim2.fromOffset(0, 0), UDim2.new(1, -38, 1, 0), nil, function()
			selected[object] = not selected[object] or nil
			refreshObjects()
		end).TextTruncate = Enum.TextTruncate.AtEnd
		button(row, "ONLY", UDim2.new(1, -36, 0, 0), UDim2.new(0, 36, 1, 0), Neon.soft, function()
			selected = { [object] = true }
			refreshObjects()
			showObjects(selected)
		end)
	end
end
do
	local armed = 0
	button(Editor, "HIDE / UNHIDE", UDim2.new(0, 5, 0, 103), UDim2.new(0.25, -5, 0, 18), Neon.soft, function()
		if activeJob or not model or not next(selected) then Status.Text = "Select objects first" return end
		Look.push()
		local hide = false
		for object in pairs(selected) do
			if not object.hidden then hide = true end
		end
		for object in pairs(selected) do
			object.hidden = hide or nil
			if object.folder then object.folder.Parent = not hide and previewFolder or nil end
		end
		refreshObjects()
		updateStats()
		Status.Text = hide and "Hidden: not saved to .build" or "Objects visible again"
	end)
	button(Editor, "DELETE OBJ", UDim2.new(0.25, 2, 0, 103), UDim2.new(0.25, -5, 0, 18), Neon.danger, function()
		if activeJob or not model or not next(selected) then Status.Text = "Select objects first" return end
		if os.clock() - armed > 3 then
			armed = os.clock()
			Status.Text = "Press DELETE OBJ again to confirm"
			return
		end
		armed = 0
		Look.push()
		for index = #model.objects, 1, -1 do
			local object = model.objects[index]
			if selected[object] then
				if object.folder then object.folder.Parent = nil end
				model.count -= #object.records
				table.remove(model.objects, index)
			end
		end
		selected = {}
		refreshObjects()
		updateStats()
		Status.Text = "Selected objects deleted"
	end)
end
local partMenu, colorMenu
local partButton
function editorButton(text, y, color, onClick)
	return button(Editor, text, UDim2.new(0.5, 2, 0, y), UDim2.new(0.5, -7, 0, 18), color, onClick)
end
partButton = editorButton("BLOCK FOR SELECTED", 5, Neon.deep, function()
	colorMenu.Visible = false
	partMenu.Visible = not partMenu.Visible
end)
editorButton("COLOR FOR SELECTED", 27, Neon.violet, function()
	partMenu.Visible = false
	colorMenu.Visible = not colorMenu.Visible
end)
editorButton("SHOW SELECTED", 49, Neon.soft, function()
	if not next(selected) then Status.Text = "Select objects first" return end
	showObjects(selected)
end)
editorButton("SHOW ALL PARTS", 71, Neon.ok, function()
	showObjects(nil)
end)
function paintSelected(color)
	colorMenu.Visible = false
	if not next(selected) then Status.Text = "Select objects first" return end
	Look.push()
	for object in pairs(selected) do object.color = color end
	recolor()
	Status.Text = color and "Color applied" or "Color reset"
end
do
	button(Editor, "SET ALPHA", UDim2.new(0.5, 2, 0, 93), UDim2.new(0.25, -5, 0, 18), Neon.deep, function()
		if not next(selected) then Status.Text = "Select objects first" return end
		Look.push()
		for object in pairs(selected) do object.transparency = Look.alpha end
		recolor()
		Status.Text = "Object alpha: " .. Look.alpha .. "% (from ALPHA slider)"
	end)
	button(Editor, "RESET", UDim2.new(0.75, -1, 0, 93), UDim2.new(0.25, -4, 0, 18), nil, function()
		if not next(selected) then Status.Text = "Select objects first" return end
		Look.push()
		for object in pairs(selected) do object.transparency, object.color = nil, nil end
		recolor()
		Status.Text = "Color and alpha reset"
	end)
end
partMenu = scroller(Editor, UDim2.new(0.5, 2, 0, 25), UDim2.new(0.5, -7, 1, -30))
partMenu.Visible, partMenu.ZIndex = false, 1000
for _, material in ipairs(materials) do
	menuItem(partMenu, material, function()
		Look.push()
		for object in pairs(selected) do object.material = material end
		partButton.Text = "BLOCK: " .. material
		partMenu.Visible = false
		respawn()
	end)
end
colorMenu = scroller(Editor, UDim2.new(0.5, 2, 0, 47), UDim2.new(0.5, -7, 1, -52))
colorMenu.Visible, colorMenu.ZIndex = false, 1000
menuItem(colorMenu, "AS COLOR 1 (sliders)", function() paintSelected(Color1) end)
for _, info in ipairs({
	{ "WHITE", 255, 255, 255 }, { "GRAY", 128, 128, 128 }, { "BLACK", 20, 20, 20 },
	{ "RED", 220, 40, 40 }, { "ORANGE", 255, 140, 0 }, { "YELLOW", 255, 220, 0 },
	{ "GREEN", 40, 180, 60 }, { "CYAN", 0, 200, 220 }, { "BLUE", 30, 90, 230 },
	{ "PURPLE", 130, 60, 200 }, { "PINK", 255, 100, 180 }, { "BROWN", 120, 75, 40 },
}) do
	local color = Color3.fromRGB(info[2], info[3], info[4])
	local item = menuItem(colorMenu, info[1], function() paintSelected(color) end)
	item.BackgroundColor3 = color
	item.TextStrokeTransparency = 0
end
function parseOBJ(content, scale)
	local vertices, objects, used = {}, {}, {}
	local current = { name = "Object_1", faces = {} }
	table.insert(objects, current)
	local lines = content:split("\n")
	for number, raw in ipairs(lines) do
		local line = raw:gsub("\r", ""):gsub("^%s+", "")
		local tokens = line:split(" ")
		if line:find("\t") or line:find("  ") then
			tokens = {}
			for token in line:gmatch("%S+") do table.insert(tokens, token) end
		end
		local kind = tokens[1]
		if kind == "v" then
			local x, y, z = tonumber(tokens[2]), tonumber(tokens[3]), tonumber(tokens[4])
			if not (x and y and z) or x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then error("Bad vertex at line " .. number, 0) end
			table.insert(vertices, Vector3.new(x, y, z) * scale)
		elseif kind == "o" or kind == "g" then
			local name = line:match("^%a%s+(.+)$")
			if name then
				if #current.faces == 0 then
					current.name = name
				else
					current = { name = name, faces = {} }
					table.insert(objects, current)
				end
			end
		elseif kind == "usemtl" and tokens[2] and tokens[2]:match("^#%x%x%x%x%x%x$") then
			local name = tokens[2]
			local found
			for _, object in ipairs(objects) do
				if object.name == name then found = object break end
			end
			if not found then
				found = { name = name, faces = {}, color = Color3.fromHex(name) }
				table.insert(objects, found)
			end
			current = found
		elseif kind == "f" then
			local face = {}
			for i = 2, #tokens do
				local index = tonumber(tokens[i]:match("^([^/]+)"))
				if index then
					if index < 0 then index = #vertices + index + 1 end
					if vertices[index] then table.insert(face, index) end
				end
			end
			if #face >= 3 then table.insert(current.faces, face) end
		end
		if number % 100 == 0 then
			progress(number / #lines * 0.15)
			breathe()
		end
	end
	local result = {}
	for _, object in ipairs(objects) do
		if #object.faces > 0 then
			used[object.name] = (used[object.name] or 0) + 1
			if used[object.name] > 1 then object.name = object.name .. " #" .. used[object.name] end
			table.insert(result, object)
		end
	end
	return vertices, result
end
function localMesh(vertices, faces)
	local map, points, newFaces = {}, {}, {}
	for _, face in ipairs(faces) do
		local f = {}
		for _, i in ipairs(face) do
			if not map[i] then
				table.insert(points, vertices[i])
				map[i] = #points
			end
			table.insert(f, map[i])
		end
		table.insert(newFaces, f)
	end
	return points, newFaces
end
function simplify(points, faces, percent)
	local tris = {}
	for _, f in ipairs(faces) do
		for k = 2, #f - 1 do table.insert(tris, { f[1], f[k], f[k + 1] }) end
	end
	if percent >= 100 or #tris <= 4 then return points, faces end
	local target = math.max(4, math.floor(#tris * percent / 100))
	local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
	for _, p in ipairs(points) do low, high = low:Min(p), high:Max(p) end
	local weld = math.max((high - low).Magnitude * 1e-5, 1e-9)
	local ids, P, map = {}, {}, {}
	for i, p in ipairs(points) do
		local key = string.format("%d_%d_%d", math.floor(p.X / weld + 0.5), math.floor(p.Y / weld + 0.5), math.floor(p.Z / weld + 0.5))
		if not ids[key] then
			table.insert(P, p)
			ids[key] = #P
		end
		map[i] = ids[key]
		if i % 2000 == 0 then breathe() end
	end
	local T, around, Q, stamp, alive = {}, {}, {}, {}, 0
	for i = 1, #P do around[i], Q[i], stamp[i] = {}, { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }, 0 end
	local function add(i, n, d, w)
		local q, a, b, c = Q[i], n.X, n.Y, n.Z
		q[1] += w * a * a q[2] += w * a * b q[3] += w * a * c q[4] += w * a * d
		q[5] += w * b * b q[6] += w * b * c q[7] += w * b * d
		q[8] += w * c * c q[9] += w * c * d q[10] += w * d * d
	end
	local edgeUse = {}
	local function edgeKey2(a, b) return math.min(a, b) * 1000000 + math.max(a, b) end
	for _, t in ipairs(tris) do
		local a, b, c = map[t[1]], map[t[2]], map[t[3]]
		if a ~= b and b ~= c and a ~= c then
			local f = { a, b, c }
			table.insert(T, f)
			alive += 1
			local cross = (P[b] - P[a]):Cross(P[c] - P[a])
			local size = cross.Magnitude
			for k = 1, 3 do
				table.insert(around[f[k]], f)
				local key = edgeKey2(f[k], f[k % 3 + 1])
				edgeUse[key] = (edgeUse[key] or 0) + 1
				if size > 1e-12 then add(f[k], cross / size, -(cross / size):Dot(P[a]), size) end
			end
		end
		if #T % 2000 == 0 then breathe() end
	end
	for _, f in ipairs(T) do
		local normal = (P[f[2]] - P[f[1]]):Cross(P[f[3]] - P[f[1]])
		for k = 1, 3 do
			local a, b = f[k], f[k % 3 + 1]
			if edgeUse[edgeKey2(a, b)] == 1 then
				local side = (P[b] - P[a]):Cross(normal)
				local size = side.Magnitude
				if size > 1e-12 then
					local n = side / size
					local w = (P[b] - P[a]).Magnitude ^ 2 * 4
					add(a, n, -n:Dot(P[a]), w)
					add(b, n, -n:Dot(P[a]), w)
				end
			end
		end
	end
	local heap = {}
	local function push(item)
		local i = #heap + 1
		while i > 1 do
			local up = i // 2
			if heap[up].cost <= item.cost then break end
			heap[i] = heap[up]
			i = up
		end
		heap[i] = item
	end
	local function pop()
		local top, last = heap[1], table.remove(heap)
		local n = #heap
		if n == 0 then return top end
		local i = 1
		while i * 2 <= n do
			local c = i * 2
			if c < n and heap[c + 1].cost < heap[c].cost then c += 1 end
			if heap[c].cost >= last.cost then break end
			heap[i] = heap[c]
			i = c
		end
		heap[i] = last
		return top
	end
	local function consider(a, b)
		local q, r = Q[a], Q[b]
		local s = {}
		for k = 1, 10 do s[k] = q[k] + r[k] end
		local function cost(v)
			local x, y, z = v.X, v.Y, v.Z
			return s[1]*x*x + 2*s[2]*x*y + 2*s[3]*x*z + 2*s[4]*x + s[5]*y*y + 2*s[6]*y*z + 2*s[7]*y + s[8]*z*z + 2*s[9]*z + s[10]
		end
		local best, value = nil, math.huge
		for _, v in ipairs({ (P[a] + P[b]) / 2, P[a], P[b] }) do
			local c = cost(v)
			if c < value then best, value = v, c end
		end
		push({ a = a, b = b, v = best, cost = value + (P[a] - P[b]).Magnitude ^ 4 * 1e-6, sa = stamp[a], sb = stamp[b] })
	end
	local seenEdge = {}
	for _, f in ipairs(T) do
		for k = 1, 3 do
			local key = edgeKey2(f[k], f[k % 3 + 1])
			if not seenEdge[key] then
				seenEdge[key] = true
				consider(f[k], f[k % 3 + 1])
			end
		end
		if #heap % 2000 < 3 then breathe() end
	end
	local function flips(from, other, to)
		for _, f in ipairs(around[from]) do
			if not f.dead and f[1] ~= other and f[2] ~= other and f[3] ~= other then
				local a, b, c = P[f[1]], P[f[2]], P[f[3]]
				local before = (b - a):Cross(c - a)
				if f[1] == from then a = to elseif f[2] == from then b = to else c = to end
				local after = (b - a):Cross(c - a)
				if before:Dot(after) < 0.2 * before.Magnitude * after.Magnitude then return true end
			end
		end
		return false
	end
	local steps = 0
	while alive > target and #heap > 0 do
		local e = pop()
		local a, b = e.a, e.b
		steps += 1
		if steps % 300 == 0 then breathe() end
		if stamp[a] == e.sa and stamp[b] == e.sb and not flips(a, b, e.v) and not flips(b, a, e.v) then
			P[a] = e.v
			for k = 1, 10 do Q[a][k] += Q[b][k] end
			stamp[a] += 1
			stamp[b] = -1
			local kept = {}
			for _, f in ipairs(around[a]) do
				if not f.dead then
					if f[1] == b or f[2] == b or f[3] == b then
						f.dead = true
						alive -= 1
					else
						table.insert(kept, f)
					end
				end
			end
			for _, f in ipairs(around[b]) do
				if not f.dead then
					for k = 1, 3 do if f[k] == b then f[k] = a end end
					table.insert(kept, f)
				end
			end
			around[a], around[b] = kept, {}
			local done = {}
			for _, f in ipairs(kept) do
				for k = 1, 3 do
					local v = f[k]
					if v ~= a and not done[v] then
						done[v] = true
						consider(a, v)
					end
				end
			end
		end
	end
	local outPoints, outFaces, renumber = {}, {}, {}
	for _, f in ipairs(T) do
		if not f.dead then
			local face = {}
			for k = 1, 3 do
				local v = f[k]
				if not renumber[v] then
					table.insert(outPoints, P[v])
					renumber[v] = #outPoints
				end
				face[k] = renumber[v]
			end
			table.insert(outFaces, face)
		end
	end
	return outPoints, outFaces
end
function compute(content, key, scale, thick)
	if model and model.key == key and model.content == content then return model end
	local vertices, objects = parseOBJ(content, scale)
	if #objects == 0 then error("No OBJ faces found", 0) end
	local shape = Look.shape
	for i, v in ipairs(vertices) do vertices[i] = v * shape end
	if shape.X * shape.Y * shape.Z < 0 then
		for _, object in ipairs(objects) do
			for _, face in ipairs(object.faces) do
				for i = 1, math.floor(#face / 2) do
					face[i], face[#face - i + 1] = face[#face - i + 1], face[i]
				end
			end
		end
	end
	local result = { key = key, content = content, objects = {}, count = 0, skipped = 0, groupColors = {}, planeColors = {}, polygons = 0, triangles = 0 }
	local function newGroup()
		table.insert(result.groupColors, Color3.fromRGB(math.random(0, 255), math.random(0, 255), math.random(0, 255)))
		return #result.groupColors
	end
	local function newPlane()
		local n = #result.planeColors + 1
		table.insert(result.planeColors, Color3.fromHSV((n * 0.618034) % 1, 0.8, 1))
		return n
	end
	local triCount = 0
	Geo.newTri = function()
		triCount += 1
		return triCount
	end
	local oldMaterials, oldColors, oldAlpha, oldHidden = {}, {}, {}, {}
	if model and model.content == content then
		for _, object in ipairs(model.objects) do
			oldMaterials[object.name] = object.material
			oldColors[object.name] = object.color
			oldAlpha[object.name] = object.transparency
			oldHidden[object.name] = object.hidden
		end
	end
	local seen = {}
	for index, object in ipairs(objects) do
		Status.Text = "Computing: " .. object.name
		Geo.onProgress = function(i, n)
			Status.Text = string.format("%s: triangle %d/%d", object.name, i, n)
		end
		local points, faces = localMesh(vertices, object.faces)
		if Mode ~= "Edges" then points, faces = simplify(points, faces, Look.detail) end
		local records = {}
		for _, face in ipairs(faces) do
			result.polygons += 1
			result.triangles += #face - 2
		end
		Geo.planes = Geo.findPlanes(points, faces, newPlane)
		if Mode == "Solid" then
			result.skipped += Geo.solid(points, faces, thick, Look.budget, records, newGroup)
		elseif Mode == "Edges" then
			result.skipped += Geo.solid(points, faces, thick, Look.budget, records, newGroup, true)
		elseif Look.formats[Mode] then
			Look.formats[Mode](points, faces, thick, records, newGroup)
		elseif Mode == "Wire" then
			table.clear(seen)
			Geo.wire(points, faces, thick, records, newGroup, seen)
		else
			Geo.face(points, faces, thick, records, newGroup)
		end
		for i, record in ipairs(records) do record.index = result.count + i end
		result.count += #records
		local entry = {
			name = object.name, records = records, parts = {},
			material = oldMaterials[object.name] or defaultMaterial,
			color = oldColors[object.name] or object.color,
			transparency = oldAlpha[object.name],
			hidden = oldHidden[object.name],
		}
		for _, record in ipairs(records) do record.owner = entry end
		table.insert(result.objects, entry)
		progress(0.15 + 0.55 * index / #objects)
	end
	local minY, maxY = math.huge, -math.huge
	for _, object in ipairs(result.objects) do
		for _, record in ipairs(object.records) do
			local y = record.cf.Position.Y
			minY, maxY = math.min(minY, y), math.max(maxY, y)
		end
	end
	result.minY, result.maxY = minY, maxY
	local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
	for _, object in ipairs(result.objects) do
		for _, record in ipairs(object.records) do
			low, high = low:Min(record.cf.Position), high:Max(record.cf.Position)
		end
	end
	result.low, result.high = low, high
	result.pivot = result.count > 0 and (low + high) / 2 or Vector3.zero
	return result
end
function makeTemplate()
	local p = Instance.new("Part")
	p.Anchored = true
	p.CastShadow = false
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = true
	pcall(function() p.AudioCanCollide = false end)
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	return p
end
local pendingFolder = nil
local missingBlocks = {}
function gameTemplate(material)
	local folder = game:GetService("ReplicatedStorage"):FindFirstChild("BuildingParts")
	local source = folder and folder:FindFirstChild(material)
	if not source then return nil end
	local part = nil
	if source:IsA("BasePart") then
		part = source
	else
		part = source:IsA("Model") and source.PrimaryPart or nil
		if not part then
			local biggest = 0
			for _, d in ipairs(source:GetDescendants()) do
				if d:IsA("BasePart") then
					local volume = d.Size.X * d.Size.Y * d.Size.Z
					if volume > biggest then part, biggest = d, volume end
				end
			end
		end
	end
	if not part then return nil end
	local archivable = part.Archivable
	part.Archivable = true
	local clone = part:Clone()
	part.Archivable = archivable
	for _, child in ipairs(clone:GetChildren()) do
		if not (child:IsA("Texture") or child:IsA("Decal") or child:IsA("SurfaceAppearance") or child:IsA("DataModelMesh")) then
			child:Destroy()
		elseif child:IsA("SpecialMesh") and child.MeshType == Enum.MeshType.FileMesh then
			child:Destroy()
		end
	end
	clone.Anchored = true
	clone.CanCollide = false
	clone.CanTouch = false
	clone.CanQuery = true
	clone.CastShadow = false
	return clone
end
function spawnPreview()
	local templates = {}
	table.clear(missingBlocks)
	pendingFolder = Instance.new("Model")
	pendingFolder.Name = "OBJ_Preview"
	local done = 0
	for _, object in ipairs(model.objects) do
		object.folder = Instance.new("Model")
		object.folder.Name = object.name
		object.folder.Parent = not object.hidden and pendingFolder or nil
		table.clear(object.parts)
		local template = templates[object.material]
		if not template then
			template = gameTemplate(object.material)
			if not template then
				template = makeTemplate()
				table.insert(missingBlocks, object.material)
			end
			templates[object.material] = template
		end
		for i, record in ipairs(object.records) do
			local p = template:Clone()
			p.Size = record.size
			p.CFrame = worldCF(record)
			p.Color = colorFor(record)
			p.Transparency = alphaFor(record)
			p.Parent = object.folder
			object.parts[i] = p
			done += 1
			if done % 25 == 0 then
				progress(0.7 + 0.3 * done / model.count)
				Status.Text = "Spawning: " .. done .. "/" .. model.count
				breathe()
			end
		end
	end
	for _, template in pairs(templates) do template:Destroy() end
	previewFolder = pendingFolder
	pendingFolder = nil
	previewFolder.Parent = workspace
end
function removePreview()
	if previewFolder then previewFolder:Destroy() previewFolder = nil end
	if pendingFolder then pendingFolder:Destroy() pendingFolder = nil end
end
function missingText()
	if #missingBlocks == 0 then return "" end
	return " | нет модели: " .. table.concat(missingBlocks, ", ")
end
respawn = function()
	if activeJob or not model or not previewFolder then return end
	currentJob += 1
	activeJob = currentJob
	local success, err = pcall(function()
		removePreview()
		spawnPreview()
	end)
	activeJob = nil
	if success then
		progress(1)
		Status.Text = "Preview updated" .. missingText()
	else
		warn("[BALKON] " .. tostring(err))
		Status.Text = "Error: " .. tostring(err)
	end
end
function preview()
	if activeJob then Status.Text = "Already working..." return end
	local character = LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root then Status.Text = "No Character!" return end
	if not isfile or not readfile then Status.Text = "File functions unavailable!" return end
	if not selectedFile or not isfile(selectedFile) then Status.Text = "Select an OBJ file!" return end
	local scale = tonumber(ScaleInput.Text)
	local thick = tonumber(ThickInput.Text)
	if not scale or scale <= 0 or not thick or thick < MIN_BLOCK_SIZE then
		Status.Text = "Scale > 0, Thick >= 0.05"
		return
	end
	local ok, content = pcall(readfile, selectedFile)
	if not ok or type(content) ~= "string" then Status.Text = "Could not read OBJ file!" return end
	currentJob += 1
	activeJob = currentJob
	lastWait = os.clock()
	Status.Text = "Reading file..."
	local converted, result = pcall(Formats.toOBJ, selectedFile, content, breathe)
	if not converted then
		activeJob = nil
		Status.Text = "File error: " .. tostring(result)
		return
	end
	content = result
	local started = os.clock()
	local sx, sy, sz = tonumber(Look.sx.Text), tonumber(Look.sy.Text), tonumber(Look.sz.Text)
	local detail, limit = tonumber(Look.detailBox.Text), tonumber(Look.limitBox.Text)
	if not (sx and sy and sz and sx > 0 and sy > 0 and sz > 0) then
		activeJob = nil
		Status.Text = "Stretch X/Y/Z must be > 0"
		return
	end
	detail = math.clamp(detail or 100, 5, 100)
	local shape = Vector3.new(Look.mx and -sx or sx, Look.my and -sy or sy, Look.mz and -sz or sz)
	Geo.split = ColorMode == "Rainbow"
	local tooMany = false
	local success, err = pcall(function()
		local limited = limit and limit > 0 and Mode ~= "Edges"
		local budget, percent, thickness = MAX_FILL, detail, 1
		local result
		for n = 1, 8 do
			Look.shape, Look.budget, Look.detail = shape, budget, percent
			local key = table.concat({ selectedFile, scale, thick * thickness, Mode, tostring(Solver.level),
				tostring(Geo.split), tostring(shape), Look.budget, Look.detail }, "|")
			result = compute(content, key, scale, thick * thickness)
			tooMany = limit ~= nil and limit > 0 and result.count > limit
			if not tooMany or not limited then break end
			Status.Text = string.format("Limit: %d > %d, try %d", result.count, limit, n + 1)
			budget = 4
			if percent > 5 then
				percent = math.max(5, percent * math.clamp(limit / result.count * 0.9, 0.05, 0.85))
			elseif thickness < 2.5 then
				thickness += 0.5
			else
				break
			end
		end
		table.clear(Look.undo)
		table.clear(Look.redo)
		removePreview()
		model = result
		selected = {}
		previewRotation = CFrame.identity
		previewOrigin = root.Position + Vector3.new(0, 20, 0)
		spawnPreview()
	end)
	activeJob = nil
	if success then
		refreshObjects()
		recolor()
		progress(1)
		Status.Text = string.format("Ready: %d parts, %d skipped, %.1fs", model.count, model.skipped, os.clock() - started) .. missingText()
		if tooMany then Status.Text = string.format("Over limit: %d parts (minimum reached)", model.count) end
	else
		if pendingFolder then pendingFolder:Destroy() pendingFolder = nil end
		progress(0)
		warn("[BALKON] " .. tostring(err))
		Status.Text = err == "cancelled" and "Cancelled" or ("Error: " .. tostring(err))
	end
	updateStats()
end
function findZone()
	local team = LocalPlayer.TeamColor.Name:lower()
	for _, obj in ipairs(workspace:GetChildren()) do
		if obj:IsA("BasePart") and obj.Name:find("Zone") and obj.Name:lower():find(team, 1, true) then
			return obj
		end
	end
	return nil
end
local SaveNameInput = input(Build, UDim2.fromOffset(10, 65), UDim2.new(1, -20, 0, 18), "", "Save name...")
function save()
	if activeJob then Status.Text = "Wait for preview..." return end
	local zone = findZone()
	if not zone then Status.Text = "Zone not found!" return end
	if not model or not previewFolder then Status.Text = "Create preview before saving!" return end
	if not writefile then Status.Text = "File functions unavailable!" return end
	local name = SaveNameInput.Text:gsub("^%s+", ""):gsub("%s+$", "")
	if name == "" then Status.Text = "Enter a model name before saving!" return end
	name = name:gsub('[<>:"/\\|%?%*]', "_")
	currentJob += 1
	activeJob = currentJob
	local success, err = pcall(function()
		local order, groups = {}, {}
		for _, object in ipairs(model.objects) do
			if object.hidden then continue end
			local list = groups[object.material]
			if not list then
				list = {}
				groups[object.material] = list
				table.insert(order, object.material)
			end
			for _, record in ipairs(object.records) do
				local cf = zone.CFrame:ToObjectSpace(worldCF(record))
				local rx, ry, rz = cf:ToEulerAnglesXYZ()
				local color = colorFor(record)
				local p, s = cf.Position, record.size
				table.insert(list, {
					ShowShadow = true,
					CanCollide = true,
					Anchored = true,
					Rotation = string.format("%.3f, %.3f, %.3f", math.deg(rx), math.deg(ry), math.deg(rz)),
					Position = string.format("%.6f, %.6f, %.6f", p.X, p.Y, p.Z),
					Size = string.format("%.6f, %.6f, %.6f", s.X, s.Y, s.Z),
					ID = #list + 1,
					Transparency = alphaFor(record),
					Col = string.format("%.4f,%.4f,%.4f", color.R, color.G, color.B),
				})
				if #list % 100 == 0 then breathe() end
			end
		end
		writefile(name .. ".build", HttpService:JSONEncode({ order, groups }))
	end)
	activeJob = nil
	updateStats()
	Status.Text = success and ("Saved! Parts: " .. StatBlocks.Text) or ("Save failed: " .. tostring(err))
end
local FastBtn
FastBtn = button(Build, "SOLID: PRECISE", UDim2.new(1, -92, 0, 3), UDim2.fromOffset(82, 14), nil, function()
	Solver.level = (Solver.level + 1) % 2
	Solver.fast = Solver.level > 0
	FastBtn.Text = ({ [0] = "SOLID: PRECISE", "SOLID: FAST" })[Solver.level]
end)
button(Build, "PREVIEW", UDim2.fromOffset(10, 42), UDim2.new(0.25, -8, 0, 20), Neon.purple, preview)
button(Build, "BUILD NOW", UDim2.new(0.25, 6, 0, 42), UDim2.new(0.25, -8, 0, 20), Neon.ok, function() Look.buildNow() end)
button(Build, "SAVE .BUILD", UDim2.new(0.5, 2, 0, 42), UDim2.new(0.25, -8, 0, 20), Neon.blue, save)
button(Build, "DELETE", UDim2.new(0.75, -2, 0, 42), UDim2.new(0.25, -8, 0, 20), nil, function()
	currentJob += 1
	removePreview()
	model = nil
	selected = {}
	previewOffset = Vector3.zero
	previewRotation = CFrame.identity
	refreshObjects()
	updateStats()
	progress(0)
	Status.Text = "Cleared"
end)
local Move = frame(Right, UDim2.fromOffset(8, 260), UDim2.new(0.55, -12, 0, 96))
label(Move, "8. MOVE MODEL", UDim2.fromOffset(8, 4), UDim2.fromOffset(100, 14))
local StepInput = input(Move, UDim2.new(1, -48, 0, 2), UDim2.fromOffset(40, 17), "1", "STEP")
function applyTransform()
	local base = CFrame.new(previewOrigin + previewOffset + model.pivot) * previewRotation * CFrame.new(-model.pivot)
	local parts, frames = {}, {}
	for _, object in ipairs(model.objects) do
		local shown = object.folder and object.folder:IsDescendantOf(workspace)
		for i, part in ipairs(object.parts) do
			local cf = base * object.records[i].cf
			if shown then
				table.insert(parts, part)
				table.insert(frames, cf)
			else
				part.CFrame = cf
			end
		end
	end
	workspace:BulkMoveTo(parts, frames, Enum.BulkMoveMode.FireCFrameChanged)
end
function move(direction)
	if activeJob or not model or not previewFolder then Status.Text = "Preview first!" return end
	local step = tonumber(StepInput.Text)
	if not step or step <= 0 then Status.Text = "Invalid STEP!" return end
	Look.push()
	previewOffset += direction * step
	applyTransform()
	Status.Text = "Model moved!"
end
local moves = {
	{ "LEFT", Vector3.new(-1, 0, 0) }, { "UP", Vector3.new(0, 1, 0) }, { "RIGHT", Vector3.new(1, 0, 0) },
	{ "BACK", Vector3.new(0, 0, 1) }, { "DOWN", Vector3.new(0, -1, 0) }, { "FORWARD", Vector3.new(0, 0, -1) },
}
for i, info in ipairs(moves) do
	local col, row = (i - 1) % 3, math.floor((i - 1) / 3)
	button(Move, info[1], UDim2.new(col / 3, 4, 0, 24 + row * 30), UDim2.new(1/3, -8, 0, 24), nil, function()
		move(info[2])
	end)
end
local Rotate = frame(Right, UDim2.new(0.55, 2, 0, 260), UDim2.new(0.45, -10, 0, 96))
label(Rotate, "9. ROTATE", UDim2.fromOffset(8, 4), UDim2.fromOffset(70, 14))
local AngleInput = input(Rotate, UDim2.new(1, -88, 0, 2), UDim2.fromOffset(34, 17), "90", "DEG")
function rotate(rotation)
	if activeJob or not model or not previewFolder then Status.Text = "Preview first!" return end
	Look.push()
	previewRotation = rotation and rotation * previewRotation or CFrame.identity
	applyTransform()
	Status.Text = rotation and "Model rotated!" or "Rotation reset"
end
button(Rotate, "RESET", UDim2.new(1, -50, 0, 2), UDim2.fromOffset(44, 17), nil, function() rotate(nil) end)
for row, axis in ipairs({ "X", "Y", "Z" }) do
	for col, sign in ipairs({ -1, 1 }) do
		button(Rotate, axis .. (sign > 0 and " +" or " −"), UDim2.new((col - 1) * 0.5, 4, 0, 23 + (row - 1) * 24),
			UDim2.new(0.5, -8, 0, 21), nil, function()
				local degrees = tonumber(AngleInput.Text)
				if not degrees then Status.Text = "Invalid angle!" return end
				local a = math.rad(degrees) * sign
				rotate(CFrame.Angles(axis == "X" and a or 0, axis == "Y" and a or 0, axis == "Z" and a or 0))
			end)
	end
end
do
	local function getTool(name)
		local backpack = LocalPlayer:FindFirstChild("Backpack")
		local character = LocalPlayer.Character
		local tool = (backpack and backpack:FindFirstChild(name)) or (character and character:FindFirstChild(name))
		return tool and tool:FindFirstChild("RF")
	end
	local function blocksFolder()
		local owner = LocalPlayer.Name
		pcall(function()
			if LocalPlayer.Settings.ShareBlocks.Value then
				owner = game:GetService("Teams")[LocalPlayer.Team.Name].TeamLeader.Value
			end
		end)
		local blocks = workspace:FindFirstChild("Blocks")
		return blocks and blocks:FindFirstChild(owner)
	end
	local function owned(material)
		local data = LocalPlayer:FindFirstChild("Data")
		local value = data and data:FindFirstChild(material)
		return value and value.Value or 0
	end
	local function needed()
		local need = {}
		for _, object in ipairs(model.objects) do
			if not object.hidden then
				for _, record in ipairs(object.records) do
					local s = record.size
					need[object.material] = (need[object.material] or 0) + math.max(s.X * s.Y * s.Z, 8) / 8
				end
			end
		end
		return need
	end
	local function run(job)
		local zone = findZone()
		if not zone then error("Zone not found!", 0) end
		local build, scaling, painting = getTool("BuildingTool"), getTool("ScalingTool"), getTool("PaintingTool")
		if not (build and scaling and painting) then error("Need Building, Scaling and Painting tools", 0) end
		local folder = blocksFolder()
		if not folder then error("Blocks folder not found", 0) end
		local list, need = {}, needed()
		for _, object in ipairs(model.objects) do
			if not object.hidden then
				for _, record in ipairs(object.records) do
					local cf, s = worldCF(record), record.size
					local offset = zone.CFrame:PointToObjectSpace(cf.Position)
					if math.abs(offset.X) > zone.Size.X / 2 or math.abs(offset.Z) > zone.Size.Z / 2 then
						error("Model is outside your zone: move it", 0)
					end
					table.insert(list, { cf = cf, size = s, material = object.material, color = colorFor(record), alpha = alphaFor(record) })
					if #list % 200 == 0 then breathe() end
				end
			end
		end
		local missing = {}
		for material, amount in pairs(need) do
			local lack = math.ceil(amount) - owned(material)
			if lack > 0 then table.insert(missing, material .. " -" .. lack) end
		end
		if #missing > 0 then error("Not enough: " .. table.concat(missing, ", "), 0) end
		local groups = {}
		for index, item in ipairs(list) do
			local group = groups[item.material]
			if not group then group = {} groups[item.material] = group end
			local cf = zone.CFrame:ToObjectSpace(item.cf)
			local rx, ry, rz = cf:ToEulerAnglesXYZ()
			local p, size, color = cf.Position, item.size, item.color
			table.insert(group, {
				ID = index, Anchored = true, CanCollide = true, ShowShadow = true,
				Position = string.format("%.6f, %.6f, %.6f", p.X, p.Y, p.Z),
				Rotation = string.format("%.3f, %.3f, %.3f", math.deg(rx), math.deg(ry), math.deg(rz)),
				Size = string.format("%.6f, %.6f, %.6f", size.X, size.Y, size.Z),
				Col = string.format("%.4f,%.4f,%.4f", color.R, color.G, color.B),
				Transparency = item.alpha,
			})
			if index % 200 == 0 then breathe() end
		end
		local loader = Look.getLoader()
		if currentJob ~= job then return false end
		return loader.build(groups, zone, function(message, percent)
			Status.Text = message
			progress((percent or 0) / 100)
		end)
	end
	Look.buildNow = function()
		if activeJob then Status.Text = "Already working..." return end
		if not model or not previewFolder then Status.Text = "Create preview first" return end
		currentJob += 1
		local job = currentJob
		activeJob, lastWait = job, os.clock()
		local ok, result = pcall(run, job)
		activeJob = nil
		if not ok and result ~= "cancelled" then
			warn("[BALKON] " .. tostring(result))
			Status.Text = tostring(result)
		elseif currentJob ~= job then
			Status.Text = "Stopped"
		elseif result then
			Status.Text = "Done!"
		else
			Status.Text = "Nothing built (zone or blocks missing)"
		end
	end
	local row = new("Frame", { Position = UDim2.fromOffset(8, 360), Size = UDim2.new(1, -16, 0, 24), BackgroundTransparency = 1 }, Right)
	button(row, "STOP", UDim2.fromOffset(0, 0), UDim2.new(0.44, -4, 1, 0), Neon.danger, function()
		currentJob += 1
		if Look.loader then Look.loader.stop() end
	end)
	button(row, "CHECK BLOCKS", UDim2.new(0.44, 0, 0, 0), UDim2.new(0.24, -4, 1, 0), Neon.blue, function()
		if not model then Status.Text = "Create preview first" return end
		local parts = {}
		for material, amount in pairs(needed()) do
			local need, have = math.ceil(amount), owned(material)
			table.insert(parts, string.format("%s %d/%d%s", material, have, need,
				have < need and " (-" .. (need - have) .. ")" or " OK"))
		end
		Status.Text = table.concat(parts, ", ")
		print("[BALKON] " .. Status.Text)
	end)
	local function restore(from, to)
		if activeJob or not model or not previewFolder then Status.Text = "Preview first!" return end
		local state = table.remove(from)
		if not state or state.model ~= model then Status.Text = "Nothing to restore" return end
		table.insert(to, Look.snapshot())
		local rebuild = #state.objects ~= #model.objects
		local objects, count = {}, 0
		for i, item in ipairs(state.objects) do
			local object = item.object
			if object.material ~= item.material or object.records ~= item.records then rebuild = true end
			object.records = item.records
			object.color, object.transparency = item.color, item.transparency
			object.hidden, object.material = item.hidden, item.material
			objects[i] = object
			count += #object.records
		end
		model.objects, model.count = objects, count
		previewOffset, previewRotation = state.offset, state.rotation
		selected = {}
		if rebuild then
			respawn()
		else
			for _, object in ipairs(model.objects) do
				object.folder.Parent = not object.hidden and previewFolder or nil
			end
			applyTransform()
		end
		refreshObjects()
		recolor()
		updateStats()
		Status.Text = "Restored"
	end
	Look.restore = restore
	button(row, "UNDO", UDim2.new(0.68, 0, 0, 0), UDim2.new(0.16, -4, 1, 0), nil, function() restore(Look.undo, Look.redo) end)
	button(row, "REDO", UDim2.new(0.84, 0, 0, 0), UDim2.new(0.16, 0, 1, 0), nil, function() restore(Look.redo, Look.undo) end)
end
do
	local row = new("Frame", { Position = UDim2.fromOffset(8, 388), Size = UDim2.new(1, -144, 0, 24), BackgroundTransparency = 1 }, Right)
	button(row, "TO ZONE", UDim2.fromOffset(0, 0), UDim2.new(0.5, -4, 1, 0), Neon.soft, function()
		if activeJob or not model or not previewFolder then Status.Text = "Create preview first" return end
		local zone = findZone()
		if not zone then Status.Text = "Zone not found!" return end
		local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
		for _, object in ipairs(model.objects) do
			if not object.hidden then
				for _, record in ipairs(object.records) do
					local cf, h = worldCF(record), record.size / 2
					local x, y, z = cf.RightVector * h.X, cf.UpVector * h.Y, cf.LookVector * h.Z
					local reach = Vector3.new(math.abs(x.X) + math.abs(y.X) + math.abs(z.X),
						math.abs(x.Y) + math.abs(y.Y) + math.abs(z.Y), math.abs(x.Z) + math.abs(y.Z) + math.abs(z.Z))
					low, high = low:Min(cf.Position - reach), high:Max(cf.Position + reach)
				end
			end
		end
		if low.X > high.X then return end
		Look.push()
		local middle = (low + high) / 2
		previewOffset += Vector3.new(zone.Position.X - middle.X, zone.Position.Y + zone.Size.Y / 2 - low.Y, zone.Position.Z - middle.Z)
		applyTransform()
		local size = high - low
		Status.Text = string.format("Placed in zone. Size: %.1f x %.1f x %.1f", size.X, size.Y, size.Z)
	end)

	local spinning, start, passed = nil, nil, 0
	local spin
	local function stopSpin()
		if spinning and spinning == model then
			previewRotation = start
			if previewFolder then applyTransform() end
		end
		spinning, spin.Text = nil, "SPIN"
	end
	spin = button(row, "SPIN", UDim2.new(0.5, 0, 0, 0), UDim2.new(0.5, -4, 1, 0), Neon.violet, function()
		if spinning then stopSpin() return end
		if activeJob or not model or not previewFolder then Status.Text = "Create preview first" return end
		if model.count > 3000 then Status.Text = "Too many parts to spin (max 3000)" return end
		spinning, start, spin.Text = model, previewRotation, "STOP SPIN"
	end)
	connect(RunService.Heartbeat, function(dt)
		if not spinning then return end
		if activeJob or spinning ~= model or not previewFolder then stopSpin() return end
		passed += dt
		if passed < 0.05 then return end
		previewRotation = CFrame.Angles(0, passed * 0.8, 0) * previewRotation
		passed = 0
		applyTransform()
	end)
end

do
	local TOOL, ANCHOR = "BALKON TOOL", "BALKON_Anchor"
	for _, place in ipairs({ LocalPlayer:FindFirstChild("Backpack"), LocalPlayer.Character, workspace, CoreGui }) do
		for _, child in ipairs(place:GetChildren()) do
			if child.Name == TOOL or child.Name == ANCHOR then child:Destroy() end
		end
	end
	local anchor = new("Part", {
		Name = ANCHOR, Anchored = true, CanCollide = false, CanTouch = false, CanQuery = false,
		Transparency = 1, Size = Vector3.new(4, 4, 4),
	}, workspace)
	local moveHandles = new("Handles", { Name = TOOL, Style = Enum.HandlesStyle.Movement, Color3 = Neon.green, Visible = false }, CoreGui)
	local rotateHandles = new("ArcHandles", { Name = TOOL, Visible = false }, CoreGui)
	local equipped, mode = false, "MOVE"
	local low, lastGesture = nil, 0
	local tool
	local function give()
		if tool then tool:Destroy() end
		tool = new("Tool", { Name = TOOL, RequiresHandle = false, CanBeDropped = false }, LocalPlayer:WaitForChild("Backpack"))
		equipped = false
		tool.Activated:Connect(function()
			if (mode ~= "SELECT" and mode ~= "BLOCKS") or activeJob or not model or low or os.clock() - lastGesture < 0.5 then return end
			local target = LocalPlayer:GetMouse().Target
			if not target then return end
			if mode == "BLOCKS" then
				Look.tapBlock(target)
				return
			end
			for _, object in ipairs(model.objects) do
				if object.folder and target.Parent == object.folder then
					selected[object] = not selected[object] or nil
					refreshObjects()
					Status.Text = (selected[object] and "Selected: " or "Unselected: ") .. object.name
					return
				end
			end
		end)
		tool.Equipped:Connect(function() equipped = true end)
		tool.Unequipped:Connect(function() equipped = false end)
	end
	give()
	connect(LocalPlayer.CharacterAdded, function() task.wait(0.5) give() end)
	local savedCamera = nil
	local function lockCamera(on)
		local camera = workspace.CurrentCamera
		if on and not savedCamera then
			savedCamera = camera.CameraType
			camera.CameraType = Enum.CameraType.Scriptable
		elseif not on and savedCamera then
			camera.CameraType = savedCamera
			savedCamera = nil
		end
	end
	moveHandles.MouseButton1Down:Connect(function() lockCamera(true) end)
	rotateHandles.MouseButton1Down:Connect(function() lockCamera(true) end)
	connect(UserInputService.InputEnded, function(i)
		if isPointer(i) then lockCamera(false) end
	end)
	local pad = new("Frame", { Name = "Pad", Position = UDim2.new(1, -176, 0.5, -44), Size = UDim2.fromOffset(168, 76),
		BackgroundTransparency = 1, Visible = false }, ScreenGui)
	local moveNames = { "LEFT", "UP", "FWD", "RIGHT", "DOWN", "BACK" }
	local moveDirs = { Vector3.new(-1, 0, 0), Vector3.new(0, 1, 0), Vector3.new(0, 0, -1),
		Vector3.new(1, 0, 0), Vector3.new(0, -1, 0), Vector3.new(0, 0, 1) }
	local turnNames = { "X −", "Y −", "Z −", "X +", "Y +", "Z +" }
	local padButtons = {}
	for i = 1, 6 do
		local col, row = (i - 1) % 3, math.floor((i - 1) / 3)
		padButtons[i] = button(pad, "", UDim2.fromOffset(col * 57, row * 39), UDim2.fromOffset(53, 36), Neon.panel2, function()
			if mode == "MOVE" then
				move(moveDirs[i])
			elseif mode == "ROTATE" then
				local angle = math.rad(tonumber(AngleInput.Text) or 90) * (row == 0 and -1 or 1)
				rotate(CFrame.fromAxisAngle(Vector3.fromAxis(({ Enum.Axis.X, Enum.Axis.Y, Enum.Axis.Z })[col + 1]), angle))
			end
		end)
	end
	local blockSel, marks, halfStep = {}, {}, 0
	local function markBlocks()
		for _, m in ipairs(marks) do m:Destroy() end
		table.clear(marks)
		local count = 0
		if model then
			for _, object in ipairs(model.objects) do
				for i, record in ipairs(object.records) do
					if blockSel[record] and object.parts[i] then
						count += 1
						if count <= 1500 then
							table.insert(marks, new("SelectionBox", { Adornee = object.parts[i], LineThickness = 0.02,
								Color3 = Color3.fromRGB(255, 60, 80), SurfaceColor3 = Color3.fromRGB(255, 60, 80), SurfaceTransparency = 0.6 }, CoreGui))
						end
					end
				end
			end
		end
		Status.Text = "Selected blocks: " .. count
	end
	local function eachBlock(fn)
		for _, object in ipairs(model.objects) do
			if not object.hidden then
				for i, record in ipairs(object.records) do fn(record, object.parts[i], object) end
			end
		end
	end
	local function ready()
		if activeJob or not model or not previewFolder then Status.Text = "Preview first!" return false end
		return true
	end
	-- change = nil удаляет блок, иначе возвращает его новую копию
	local function editBlocks(change)
		if not ready() then return end
		if mode ~= "BLOCKS" then Status.Text = "Switch to BLOCKS first" return end
		local any = false
		eachBlock(function(record) if blockSel[record] then any = true end end)
		if not any then Status.Text = "Select blocks first" return end
		Look.push()
		for _, object in ipairs(model.objects) do
			local records, parts = {}, {}
			for i, record in ipairs(object.records) do
				local part = object.parts[i]
				if blockSel[record] and not object.hidden then
					if change then
						record = change(record)
						part.Color = colorFor(record)
					else
						part:Destroy()
						part, record = nil, nil
						model.count -= 1
					end
				end
				if record then
					table.insert(records, record)
					table.insert(parts, part)
				end
			end
			object.records, object.parts = records, parts
		end
		blockSel = {}
		markBlocks()
		refreshObjects()
		updateStats()
		Status.Text = change and "Blocks painted" or "Blocks deleted (UNDO to restore)"
	end

	local menu = frame(ScreenGui, UDim2.new(0, UserInputService.TouchEnabled and 190 or 10, 1, -244),
		UDim2.fromOffset(300, 198), Neon.bg)
	menu.Visible = false
	local modeButtons2 = {}
	local function setMode(name)
		mode = name
		for key, b in pairs(modeButtons2) do b.BackgroundColor3 = key == mode and Neon.purple or Neon.panel2 end
		if mode ~= "BLOCKS" and next(blockSel) then
			blockSel = {}
			markBlocks()
		end
	end
	local function item(text, index, color, fn)
		local col, row = (index - 1) % 3, (index - 1) // 3
		return button(menu, text, UDim2.fromOffset(6 + col * 98, 6 + row * 32), UDim2.fromOffset(94, 28), color, fn)
	end
	for i, name in ipairs({ "MOVE", "ROTATE", "SELECT", "BLOCKS" }) do
		modeButtons2[name] = item(name, i, nil, function() setMode(name) end)
	end
	item("ALL", 5, Neon.soft, function()
		if not ready() then return end
		if mode == "BLOCKS" then
			eachBlock(function(record) blockSel[record] = true end)
			markBlocks()
		else
			for _, object in ipairs(model.objects) do selected[object] = not object.hidden or nil end
			refreshObjects()
		end
	end)
	item("INVERT", 6, Neon.soft, function()
		if not ready() then return end
		if mode == "BLOCKS" then
			eachBlock(function(record) blockSel[record] = not blockSel[record] or nil end)
			markBlocks()
		else
			for _, object in ipairs(model.objects) do selected[object] = (not object.hidden and not selected[object]) or nil end
			refreshObjects()
		end
	end)
	item("CLEAR", 7, Neon.soft, function()
		blockSel, selected = {}, {}
		markBlocks()
		refreshObjects()
	end)
	item("SELECT HALF", 8, Neon.violet, function()
		if not ready() then return end
		setMode("BLOCKS")
		halfStep = halfStep % 4 + 1
		local axis, sign = halfStep <= 2 and "X" or "Z", halfStep % 2 == 1 and -1 or 1
		blockSel = {}
		eachBlock(function(record)
			if (record.cf.Position[axis] - model.pivot[axis]) * sign > 0.001 then blockSel[record] = true end
		end)
		markBlocks()
		Status.Text ..= " (half " .. axis .. (sign < 0 and "−" or "+") .. ")"
	end)
	Look.toolDelete = item("DELETE", 9, Neon.danger, nil)
	local function deleteChosen()
		if mode == "BLOCKS" then editBlocks(nil) return end
		if not ready() or not next(selected) then Status.Text = "Select objects first" return end
		Look.push()
		for i = #model.objects, 1, -1 do
			local object = model.objects[i]
			if selected[object] then
				if object.folder then object.folder.Parent = nil end
				model.count -= #object.records
				table.remove(model.objects, i)
			end
		end
		selected = {}
		refreshObjects()
		updateStats()
	end
	Look.toolDelete.MouseButton1Click:Connect(deleteChosen)
	connect(UserInputService.InputBegan, function(i, processed)
		if processed then return end
		local ctrl = UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) or UserInputService:IsKeyDown(Enum.KeyCode.RightControl)
		if ctrl and i.KeyCode == Enum.KeyCode.Z and Look.restore then
			blockSel = {}
			markBlocks()
			Look.restore(Look.undo, Look.redo)
		elseif ctrl and i.KeyCode == Enum.KeyCode.Y and Look.restore then
			blockSel = {}
			markBlocks()
			Look.restore(Look.redo, Look.undo)
		elseif i.KeyCode == Enum.KeyCode.Delete and equipped then
			deleteChosen()
		end
	end)
	item("PAINT", 10, Neon.deep, function()
		if mode ~= "BLOCKS" then paintSelected(Color1) return end
		local color = Color1
		editBlocks(function(record)
			local copy = table.clone(record)
			copy.paint = color
			return copy
		end)
	end)
	local function history(from, to)
		blockSel = {}
		markBlocks()
		Look.restore(from, to)
	end
	item("UNDO", 11, nil, function() history(Look.undo, Look.redo) end)
	item("REDO", 12, nil, function() history(Look.redo, Look.undo) end)
	-- change(records of one object) дописывает или заменяет блоки, затем всё пересоздаётся
	local function reshape(change, message)
		if not ready() then return end
		Look.push()
		local count, low, high = 0, Vector3.one * math.huge, -Vector3.one * math.huge
		for _, object in ipairs(model.objects) do
			if not object.hidden then object.records = change(object.records) end
			for _, record in ipairs(object.records) do
				count += 1
				record.index = record.index or count
				low, high = low:Min(record.cf.Position), high:Max(record.cf.Position)
			end
		end
		model.count, model.low, model.high = count, low, high
		blockSel = {}
		markBlocks()
		respawn()
		updateStats()
		Status.Text = message
	end
	local function picked()
		for _ in pairs(blockSel) do return true end
		return false
	end
	item("COPY UP", 13, Neon.deep, function()
		if not picked() then Status.Text = "Select blocks first (BLOCKS)" return end
		local low, high = math.huge, -math.huge
		for record in pairs(blockSel) do
			local y, half = record.cf.Position.Y, record.size.Magnitude / 2
			low, high = math.min(low, y - half), math.max(high, y + half)
		end
		reshape(function(records)
			local out = table.clone(records)
			for _, record in ipairs(records) do
				if blockSel[record] then
					local copy = table.clone(record)
					copy.cf += Vector3.new(0, high - low, 0)
					table.insert(out, copy)
				end
			end
			return out
		end, "Copied up (UNDO to restore)")
	end)
	item("MIRROR", 14, Neon.deep, function()
		if not ready() then return end
		local size, pivot = model.high - model.low, model.pivot
		local axis = size.X <= size.Z and "X" or "Z"
		local flip = axis == "X" and Vector3.new(-1, 1, 1) or Vector3.new(1, 1, -1)
		local any = picked()
		reshape(function(records)
			local out = table.clone(records)
			for _, record in ipairs(records) do
				if (not any or blockSel[record]) and math.abs(record.cf.Position[axis] - pivot[axis]) > 0.01 then
					local cf = record.cf
					local p = (cf.Position - pivot) * flip + pivot
					local right, up, back = cf.RightVector * flip, cf.UpVector * flip, -cf.LookVector * flip
					local copy = table.clone(record)
					copy.cf = CFrame.fromMatrix(p, -right, up, back)
					table.insert(out, copy)
				end
			end
			return out
		end, "Mirrored (UNDO to restore)")
	end)
	local function resize(k)
		reshape(function(records)
			local out = {}
			for i, record in ipairs(records) do
				local copy = table.clone(record)
				local p = model.pivot + (record.cf.Position - model.pivot) * k
				copy.cf = record.cf.Rotation + p
				copy.size = (record.size * k):Max(Vector3.one * MIN_BLOCK_SIZE)
				out[i] = copy
			end
			return out
		end, "Size x" .. string.format("%.2f", k))
	end
	item("BIGGER", 15, Neon.soft, function() resize(1.25) end)
	item("SMALLER", 16, Neon.soft, function() resize(0.8) end)
	item("HELP", 17, Neon.dark, function()
		Status.Text = "BLOCKS: tap a block, or drag with 2 fingers to select an area"
	end)
	setMode("MOVE")

	local box = new("Frame", { BackgroundColor3 = Neon.green, BackgroundTransparency = 0.8, Visible = false }, ScreenGui)
	new("UIStroke", { Color = Neon.green, Thickness = 2 }, box)
	local touches, high = {}, nil
	local function fingers()
		local n = 0
		for _ in pairs(touches) do n += 1 end
		return n
	end
	local function grow()
		for touch in pairs(touches) do
			local p = Vector2.new(touch.Position.X, touch.Position.Y)
			low = low and low:Min(p) or p
			high = high and high:Max(p) or p
		end
		box.Position = UDim2.fromOffset(low.X, low.Y)
		box.Size = UDim2.fromOffset(high.X - low.X, high.Y - low.Y)
		box.Visible = true
	end
	local function pick()
		if activeJob or not model or not previewFolder then return end
		if (high - low).Magnitude < 20 then return end
		local camera = workspace.CurrentCamera
		if mode == "BLOCKS" then
			eachBlock(function(record, part)
				local v = part and camera:WorldToScreenPoint(part.Position)
				if v and v.Z > 0 and v.X >= low.X and v.X <= high.X and v.Y >= low.Y and v.Y <= high.Y then blockSel[record] = true end
			end)
			markBlocks()
			return
		end
		local found, count = {}, 0
		for _, object in ipairs(model.objects) do
			if not object.hidden then
				for _, part in ipairs(object.parts) do
					local v = camera:WorldToScreenPoint(part.Position)
					if v.Z > 0 and v.X >= low.X and v.X <= high.X and v.Y >= low.Y and v.Y <= high.Y then
						found[object] = true
						count += 1
						break
					end
				end
			end
		end
		selected = found
		refreshObjects()
		Status.Text = "Selected objects: " .. count
	end
	connect(UserInputService.TouchStarted, function(touch, processed)
		if processed or not equipped or (mode ~= "SELECT" and mode ~= "BLOCKS") then return end
		touches[touch] = true
		if fingers() == 2 then
			low, high = nil, nil
			lockCamera(true)
			grow()
		end
	end)
	connect(UserInputService.TouchMoved, function(touch)
		if touches[touch] and low and fingers() >= 2 then grow() end
	end)
	connect(UserInputService.TouchEnded, function(touch)
		if not touches[touch] then return end
		touches[touch] = nil
		if low and box.Visible then
			box.Visible = false
			lastGesture = os.clock()
			pick()
		end
		if fingers() == 0 then
			low, high = nil, nil
			lockCamera(false)
		end
	end)
	Look.tapBlock = function(target)
		eachBlock(function(record, part)
			if part == target then
				blockSel[record] = not blockSel[record] or nil
				markBlocks()
			end
		end)
	end
	local dragFrom = nil
	connect(UserInputService.InputBegan, function(i, processed)
		if processed or i.UserInputType ~= Enum.UserInputType.MouseButton1 or not equipped then return end
		if mode == "SELECT" or mode == "BLOCKS" then dragFrom = Vector2.new(i.Position.X, i.Position.Y) end
	end)
	connect(UserInputService.InputChanged, function(i)
		if not dragFrom or i.UserInputType ~= Enum.UserInputType.MouseMovement then return end
		local p = Vector2.new(i.Position.X, i.Position.Y)
		if (p - dragFrom).Magnitude < 20 then return end
		low, high = dragFrom:Min(p), dragFrom:Max(p)
		box.Position = UDim2.fromOffset(low.X, low.Y)
		box.Size = UDim2.fromOffset(high.X - low.X, high.Y - low.Y)
		box.Visible = true
	end)
	connect(UserInputService.InputEnded, function(i)
		if i.UserInputType ~= Enum.UserInputType.MouseButton1 or not dragFrom then return end
		dragFrom = nil
		if low and box.Visible then
			box.Visible = false
			lastGesture = os.clock()
			pick()
			low, high = nil, nil
		end
	end)
	local baseOffset, baseRotation = previewOffset, previewRotation
	moveHandles.MouseButton1Down:Connect(function() Look.push() baseOffset = previewOffset end)
	moveHandles.MouseDrag:Connect(function(face, distance)
		if activeJob or not model or not previewFolder then return end
		local step = tonumber(StepInput.Text)
		if step and step > 0 then distance = math.floor(distance / step + 0.5) * step end
		local target = baseOffset + Vector3.fromNormalId(face) * distance
		if target ~= previewOffset then
			previewOffset = target
			applyTransform()
		end
	end)
	local lastAngle = 0
	rotateHandles.MouseButton1Down:Connect(function() Look.push() baseRotation, lastAngle = previewRotation, 0 end)
	rotateHandles.MouseDrag:Connect(function(axis, angle)
		if activeJob or not model or not previewFolder then return end
		angle = math.rad(math.floor(math.deg(angle) / 5 + 0.5) * 5)
		if angle ~= lastAngle then
			lastAngle = angle
			previewRotation = CFrame.fromAxisAngle(Vector3.fromAxis(axis), angle) * baseRotation
			applyTransform()
		end
	end)
	connect(RunService.Heartbeat, function()
		local ready = equipped and model ~= nil and previewFolder ~= nil and not activeJob
		menu.Visible = equipped
		pad.Visible = equipped and (mode == "MOVE" or mode == "ROTATE")
		if not equipped and #marks > 0 then
			blockSel = {}
			markBlocks()
		end
		for i, b in ipairs(padButtons) do
			b.Text = mode == "MOVE" and moveNames[i] or turnNames[i]
		end
		if not equipped then
			table.clear(touches)
			low, high = nil, nil
			box.Visible = false
			lockCamera(false)
		end
		if ready then
			local extent = model.high - model.low
			local side = math.max(4, extent.X, extent.Y, extent.Z)
			anchor.Size = Vector3.new(side, side, side)
			anchor.CFrame = CFrame.new(previewOrigin + previewOffset + model.pivot)
		end
		moveHandles.Adornee = ready and anchor or nil
		rotateHandles.Adornee = ready and anchor or nil
		moveHandles.Visible = ready and mode == "MOVE"
		rotateHandles.Visible = ready and mode == "ROTATE"
	end)
	Look.cleanup = function()
		lockCamera(false)
		tool:Destroy()
		anchor:Destroy()
		moveHandles:Destroy()
		rotateHandles:Destroy()
		for _, h in ipairs(highlights) do h:Destroy() end
		for _, m in ipairs(marks) do m:Destroy() end
	end
end
function tween(object, time, goal, style, direction)
	local t = TweenService:Create(object, TweenInfo.new(time, style or Enum.EasingStyle.Back, direction or Enum.EasingDirection.Out), goal)
	t:Play()
	return t
end
local busy = false
local Bubble = new("TextButton", {
	AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0, 60, 0.5, 0), Size = UDim2.fromOffset(0, 0),
	BackgroundColor3 = Color3.new(1, 1, 1), Text = "♛", TextColor3 = Neon.white, TextSize = 24,
	Font = Enum.Font.GothamBold, BorderSizePixel = 0, Visible = false, Active = true, Draggable = true,
	AutoButtonColor = false,
}, ScreenGui)
new("UICorner", { CornerRadius = UDim.new(1, 0) }, Bubble)
new("UIGradient", { Rotation = 90, Color = ColorSequence.new(Color3.fromRGB(130, 75, 255), Color3.fromRGB(255, 90, 20)) }, Bubble)
new("UIStroke", { Color = Color3.fromRGB(255, 170, 40), Thickness = 2, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, Bubble)
local pressedAt = Vector2.zero
Bubble.MouseButton1Down:Connect(function() pressedAt = Bubble.AbsolutePosition end)
do -- анимации окна: окно -> звезда -> круглая кнопка и обратно
	local conf = { anim = true, speed = 1, glow = 1, spin = 2, sparks = 24 }
	Look.win = conf
	local layer = new("Frame", { Name = "FX", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ZIndex = 5000 }, ScreenGui)
	local RED, DEEP, HOT = Color3.fromRGB(225, 232, 255), Color3.fromRGB(150, 160, 190), Color3.new(1, 1, 1)
	local WHITE = Color3.new(1, 1, 1)
	local WHITE_SPARK = Color3.fromRGB(170, 195, 255)
	local HALF = UDim2.fromScale(0.5, 0.5)
	local BUBBLE = UDim2.fromOffset(52, 52)

	local function box(parent, props, round)
		props.BorderSizePixel = 0
		props.AnchorPoint = props.AnchorPoint or Vector2.new(0.5, 0.5)
		local f = new("Frame", props, parent)
		if round then new("UICorner", { CornerRadius = UDim.new(1, 0) }, f) end
		return f
	end
	local function center(o)
		local p = o.AbsolutePosition + o.AbsoluteSize / 2 - layer.AbsolutePosition
		return Vector2.new(p.X, p.Y)
	end
	local function ease(a, style, direction)
		return TweenService:GetValue(math.clamp(a, 0, 1), style or Enum.EasingStyle.Quad, direction or Enum.EasingDirection.InOut)
	end
	-- плавный прогресс 0..1 через TweenService
	local function animate(duration, step)
		local value = new("NumberValue", { Value = 0 }, layer)
		value.Changed:Connect(step)
		local t = TweenService:Create(value, TweenInfo.new(duration / conf.speed, Enum.EasingStyle.Linear), { Value = 1 })
		t:Play()
		t.Completed:Wait()
		step(1)
		value:Destroy()
	end

	-- четырёхлучевая звезда в тонком круге (без картинок)
	local function makeStar(parent)
		local holder = box(parent, { BackgroundTransparency = 1, Size = UDim2.fromOffset(0, 0), ZIndex = 5 })
		if conf.glow > 0 then
			for i = 1, 14 do
				local k = 0.08 + i * 0.052
				box(holder, { BackgroundColor3 = WHITE, BackgroundTransparency = math.clamp(1 - 0.055 * conf.glow, 0, 1),
					Size = UDim2.fromScale(k, k), Position = HALF, ZIndex = 1 }, true)
			end
		end
		-- лучи: длинные, гаснут к концам
		for _, turn in ipairs({ 0, 90 }) do
			for _, look in ipairs({ { 1, 1 }, { 0.62, 2 }, { 0.36, 3 } }) do
				local ray = box(holder, { BackgroundColor3 = WHITE, Position = HALF, Rotation = turn, ZIndex = 3,
					Size = UDim2.new(look[1], 0, 0, look[2]) })
				new("UIGradient", { Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.45),
					NumberSequenceKeypoint.new(0.5, 0), NumberSequenceKeypoint.new(1, 0.45) }) }, ray)
			end
		end
		-- вогнутое ядро: полосы по кривой астроиды
		local R, rows = 0.17, 34
		local h = R * 2 / rows
		for row = 0, rows - 1 do
			local y = -R + (row + 0.5) * h
			local half = R * (1 - math.sqrt(math.abs(y) / R)) ^ 2
			box(holder, { BackgroundColor3 = WHITE, Position = UDim2.fromScale(0.5, 0.5 + y),
				Size = UDim2.new(half * 2, 1, h, 1), ZIndex = 4 })
		end
		local ring = box(holder, { BackgroundTransparency = 1, Position = HALF, Size = UDim2.fromScale(0.42, 0.42), ZIndex = 4 }, true)
		new("UIStroke", { Color = WHITE, Thickness = 1.5, Transparency = 0.05 }, ring)
		return holder
	end

	-- лёгкая копия окна: настоящее окно не вращается, поэтому списки и фон не «вылезают»
	local function makeGhost(parent)
		local origin, size = Main.AbsolutePosition, Main.AbsoluteSize
		local ghost = box(parent, { BackgroundColor3 = Neon.bg, Position = UDim2.fromOffset(center(Main).X, center(Main).Y),
			Size = UDim2.fromOffset(size.X, size.Y), ZIndex = 4 })
		local round = new("UICorner", { CornerRadius = UDim.new(0, 8) }, ghost)
		local stroke = new("UIStroke", { Color = Neon.purple, Thickness = 2 }, ghost)
		local parts = {}
		for _, child in ipairs(Main:GetChildren()) do
			if child:IsA("GuiObject") and child.Visible and child.Name ~= "FX" and child.BackgroundTransparency < 1 then
				local p, s = child.AbsolutePosition - origin, child.AbsoluteSize
				local f = box(ghost, { AnchorPoint = Vector2.zero, BackgroundColor3 = child.BackgroundColor3, BackgroundTransparency = child.BackgroundTransparency,
					Position = UDim2.fromScale(p.X / size.X, p.Y / size.Y), Size = UDim2.fromScale(s.X / size.X, s.Y / size.Y) })
				new("UICorner", { CornerRadius = UDim.new(0, 6) }, f)
				table.insert(parts, { f = f, base = child.BackgroundTransparency })
			end
		end
		local title = new("TextLabel", { BackgroundTransparency = 1, Position = UDim2.fromScale(0.06, 0.025), Size = UDim2.fromScale(0.4, 0.05),
			Text = "BALKON CONVERTER ++", Font = Enum.Font.GothamBold, TextScaled = true, TextColor3 = Neon.white }, ghost)
		-- a: 0 = окно, 1 = маленькое красное ядро под звездой
		local function morph(a, dir)
			local s = size:Lerp(Vector2.new(34, 34), a)
			ghost.Size = UDim2.fromOffset(s.X, s.Y)
			ghost.Rotation = 180 * a * dir * math.min(conf.spin, 2)
			ghost.BackgroundColor3 = Neon.bg:Lerp(RED, a)
			ghost.BackgroundTransparency = ease((a - 0.6) / 0.4)
			round.CornerRadius = UDim.new(a * 0.5, 8 * (1 - a))
			stroke.Color = Neon.purple:Lerp(RED, math.min(1, a * 2))
			stroke.Thickness = 2 + 6 * conf.glow * math.sin(a * math.pi)
			stroke.Transparency = ease((a - 0.6) / 0.4)
			title.TextTransparency = math.min(1, a * 2.5)
			for _, part in ipairs(parts) do part.f.BackgroundTransparency = part.base + (1 - part.base) * ease(a / 0.75) end
		end
		return ghost, morph
	end

	local function makeTrail(parent)
		local pool, index, last = {}, 0, nil
		for i = 1, conf.sparks do
			local f = box(parent, { BackgroundTransparency = 1, Size = UDim2.fromOffset(0, 0), ZIndex = 2 }, true)
			local core = box(f, { BackgroundColor3 = HOT, Size = UDim2.fromScale(0.4, 0.4), Position = HALF }, true)
			pool[i] = { f = f, core = core }
		end
		return function(pos, size)
			if #pool == 0 or (last and (pos - last).Magnitude < 7) then return end
			last = pos
			index = index % #pool + 1
			local p = pool[index]
			local jitter = Vector2.new(math.random() - 0.5, math.random() - 0.5) * size * 0.12
			local d = size * (0.3 + math.random() * 0.35)
			p.f.Position = UDim2.fromOffset(pos.X + jitter.X, pos.Y + jitter.Y)
			p.f.Size = UDim2.fromOffset(d, d)
			p.f.BackgroundColor3 = RED:Lerp(WHITE_SPARK, (index % 6) / 5)
			p.f.BackgroundTransparency = math.clamp(1 - 0.65 * math.max(conf.glow, 0.4), 0, 1)
			p.core.BackgroundTransparency = 0.1
			local info = TweenInfo.new(0.5 / conf.speed, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
			TweenService:Create(p.f, info, { Size = UDim2.fromOffset(0, 0), BackgroundTransparency = 1 }):Play()
			TweenService:Create(p.core, info, { BackgroundTransparency = 1 }):Play()
		end
	end

	local function flash(parent, pos)
		local info = TweenInfo.new(0.45 / conf.speed, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
		local at = UDim2.fromOffset(pos.X, pos.Y)
		local power = math.clamp(conf.glow, 0.3, 2)
		for i, look in ipairs({ { RED, 150, 0.55 }, { Color3.fromRGB(185, 200, 255), 95, 0.35 }, { WHITE, 52, 0.05 } }) do
			local f = box(parent, { BackgroundColor3 = look[1], BackgroundTransparency = look[3], Position = at, Size = UDim2.fromOffset(16, 16), ZIndex = 6 + i }, true)
			TweenService:Create(f, info, { Size = UDim2.fromOffset(look[2] * power, look[2] * power), BackgroundTransparency = 1 }):Play()
		end
		local ring = box(parent, { BackgroundTransparency = 1, Position = at, Size = UDim2.fromOffset(30, 30), ZIndex = 10 }, true)
		local stroke = new("UIStroke", { Color = HOT, Thickness = 4 }, ring)
		TweenService:Create(ring, info, { Size = UDim2.fromOffset(130, 130) }):Play()
		TweenService:Create(stroke, info, { Transparency = 1, Thickness = 1 }):Play()
		for i = 0, 9 do
			local a = i / 10 * math.pi * 2
			local dir = Vector2.new(math.cos(a), math.sin(a))
			local ray = box(parent, { BackgroundColor3 = HOT, Position = UDim2.fromOffset(pos.X + dir.X * 18, pos.Y + dir.Y * 18),
				Size = UDim2.fromOffset(22, 3), Rotation = math.deg(a), ZIndex = 10 }, true)
			TweenService:Create(ray, info, { Position = UDim2.fromOffset(pos.X + dir.X * 80, pos.Y + dir.Y * 80),
				Size = UDim2.fromOffset(4, 1), BackgroundTransparency = 1 }):Play()
		end
	end

	-- полёт по дуге (квадратичная кривая Безье); концы считаются каждый кадр
	local function fly(star, from, to, sizeFrom, sizeTo, spinFrom, spinTurns, trail)
		animate(0.85, function(a)
			local p0, p2 = from(), to()
			local d = p2 - p0
			local normal = Vector2.new(-d.Y, d.X)
			if normal.Y > 0 then normal = -normal end
			local mid = (p0 + p2) / 2 + normal * 0.35
			local view = layer.AbsoluteSize
			mid = Vector2.new(math.clamp(mid.X, 30, math.max(30, view.X - 30)), math.clamp(mid.Y, 30, math.max(30, view.Y - 30)))
			local u = ease(a, Enum.EasingStyle.Sine)
			local pos = p0:Lerp(mid, u):Lerp(mid:Lerp(p2, u), u)
			local size = sizeFrom + (sizeTo - sizeFrom) * u
			star.Position = UDim2.fromOffset(pos.X, pos.Y)
			star.Size = UDim2.fromOffset(size, size)
			star.Rotation = spinFrom + spinTurns * 360 * u
			if a < 1 then trail(pos, size) end
		end)
	end

	local function starSize()
		return math.clamp(math.min(layer.AbsoluteSize.X, layer.AbsoluteSize.Y) * 0.4, 130, 240)
	end

	local function minimize()
		local run = box(layer, { AnchorPoint = Vector2.zero, BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })
		local ghost, morph = makeGhost(run)
		local trail = makeTrail(run)
		local star = makeStar(run)
		local home, big = center(Main), starSize()
		local dir = center(Bubble).X < home.X and -1 or 1
		star.Position = UDim2.fromOffset(home.X, home.Y)
		Main.Visible = false
		animate(0.6, function(a)
			morph(ease(a, Enum.EasingStyle.Cubic), dir)
			local s = big * ease((a - 0.35) / 0.65, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
			star.Size = UDim2.fromOffset(s, s)
			star.Rotation = 200 * ease(a, Enum.EasingStyle.Quad, Enum.EasingDirection.In) * dir
		end)
		ghost:Destroy()
		Bubble.Size, Bubble.Visible = UDim2.fromOffset(0, 0), true
		TweenService:Create(Bubble, TweenInfo.new(0.35 / conf.speed, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Size = BUBBLE }):Play()
		fly(star, function() return home end, function() return center(Bubble) end, big, 44, 200 * dir, conf.spin * dir, trail)
		local target = center(Bubble)
		star:Destroy()
		flash(run, target)
		Bubble.Size = UDim2.fromOffset(66, 66)
		TweenService:Create(Bubble, TweenInfo.new(0.4 / conf.speed, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Size = BUBBLE }):Play()
		task.delay(0.6 / conf.speed, function() run:Destroy() end)
	end

	local function restore()
		local run = box(layer, { AnchorPoint = Vector2.zero, BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })
		local trail = makeTrail(run)
		local star = makeStar(run)
		local start, big = center(Bubble), starSize()
		local dir = start.X < center(Main).X and 1 or -1
		flash(run, start)
		TweenService:Create(Bubble, TweenInfo.new(0.3 / conf.speed, Enum.EasingStyle.Back, Enum.EasingDirection.In), { Size = UDim2.fromOffset(0, 0) }):Play()
		fly(star, function() return start end, function() return center(Main) end, 44, big, 0, conf.spin * dir, trail)
		Bubble.Visible = false
		local ghost, morph = makeGhost(run)
		morph(1, dir)
		local turned = star.Rotation
		animate(0.6, function(a)
			morph(1 - ease(a, Enum.EasingStyle.Cubic), dir)
			local s = big * (1 - ease(a / 0.65))
			star.Size = UDim2.fromOffset(s, s)
			star.Rotation = turned + 200 * a * dir
		end)
		Main.Visible = true
		ghost:Destroy()
		star:Destroy()
		task.delay(0.6 / conf.speed, function() run:Destroy() end)
	end

	local function play(toBubble)
		if busy then return end
		busy = true
		local ok, err = true, nil
		if conf.anim then ok, err = pcall(toBubble and minimize or restore) end
		if not ok then
			warn("[BALKON] window animation: " .. tostring(err))
			layer:ClearAllChildren()
		end
		Main.Visible = not toBubble
		Bubble.Visible = toBubble
		if toBubble and (not ok or not conf.anim) then Bubble.Size = BUBBLE end
		busy = false
	end

	Bubble.MouseButton1Click:Connect(function()
		if (Bubble.AbsolutePosition - pressedAt).Magnitude > 6 then return end
		play(false)
	end)
	button(Header, "—", UDim2.new(1, -54, 0, 9), UDim2.fromOffset(22, 22), nil, function() play(true) end)

	-- полное закрытие: отключить всё и удалить созданные объекты (без звезды)
	local dead = false
	local function cleanup()
		if dead then return end
		dead = true
		currentJob += 1
		if Look.loader then Look.loader.stop() end
		removePreview()
		for _, c in ipairs(connections) do c:Disconnect() end
		table.clear(connections)
		if Look.cleanup then Look.cleanup() end
		if Look.asset then Look.asset:Destroy() end
	end
	ScreenGui.Destroying:Connect(cleanup)
	button(Header, "X", UDim2.new(1, -28, 0, 9), UDim2.fromOffset(22, 22), Neon.danger, function()
		if busy then return end
		busy = true
		if conf.anim then tween(uiScale, 0.2, { Scale = 0 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In).Completed:Wait() end
		if Look.saveFX then Look.saveFX() end
		cleanup()
		ScreenGui:Destroy()
	end)
end
local ScalePanel = frame(Main, UDim2.new(1, -128, 1, -34), UDim2.fromOffset(120, 26))
ScalePanel.ZIndex = 500
local autoScale = true
local ScaleLabel = label(ScalePanel, "100%", UDim2.fromOffset(28, 2), UDim2.fromOffset(64, 22))
ScaleLabel.TextXAlignment = Enum.TextXAlignment.Center
function setUIScale(v)
	uiScale.Scale = v
	ScaleLabel.Text = math.floor(v * 100 + 0.5) .. "%"
end
function fitUI()
	local camera = workspace.CurrentCamera
	if not autoScale or not camera then return end
	local size = camera.ViewportSize
	setUIScale(math.clamp(math.min(size.X * 0.94 / 760, size.Y * 0.86 / 520), 0.55, 1))
end
button(ScalePanel, "−", UDim2.fromOffset(2, 2), UDim2.fromOffset(24, 22), nil, function()
	autoScale = false
	setUIScale(math.clamp(uiScale.Scale - 0.05, 0.55, 1.4))
end)
button(ScalePanel, "+", UDim2.fromOffset(94, 2), UDim2.fromOffset(24, 22), nil, function()
	autoScale = false
	setUIScale(math.clamp(uiScale.Scale + 0.05, 0.55, 1.4))
end)
connect(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"), fitUI)
fitUI()
updateStats()
for _, object in ipairs(Main:GetDescendants()) do
	if object:IsA("Frame") or object:IsA("ScrollingFrame") then
		if object.BackgroundColor3 == Neon.panel or object.BackgroundColor3 == Neon.panel2 then
			object.BackgroundTransparency = math.max(object.BackgroundTransparency, 0.35)
		end
	end
end
local FX = { glow = { Color3.fromRGB(110, 50, 180), Color3.fromRGB(130, 75, 255), Color3.fromRGB(200, 120, 255) } }
do
	local FILE = "balkon_backgrounds.json"
	local random, sin, cos, pi, floor, min, max, clamp = math.random, math.sin, math.cos, math.pi, math.floor, math.min, math.max, math.clamp
	local rgb, hsv = Color3.fromRGB, Color3.fromHSV
	local TAU = pi * 2
	local build = {}
	FX.list = {
		{ "galaxy", "Galaxy", "✦" }, { "fire", "Fire", "♨" }, { "water", "Water", "≈" }, { "matrix", "Matrix", "01" },
		{ "neon", "Neon Particles", "•" }, { "aurora", "Aurora", "≋" }, { "lava", "Lava", "▲" }, { "grid", "Cyber Grid", "#" },
		{ "smoke", "Smoke", "☁" }, { "geometry", "Geometry", "△" }, { "snow", "Snowfall", "❄" }, { "petals", "Petals", "✿" },
		{ "lightning", "Lightning", "⚡" }, { "waves", "Waves", "~" }, { "dust", "Golden Dust", "✧" }, { "holo", "Holographic", "◈" },
		{ "bubbles", "Glass Bubbles", "○" }, { "fluid", "Fluid Gradient", "◐" }, { "hexagon", "Hexagon", "⬡" }, { "blackhole", "Black Hole", "◉" },
		{ "magic", "Magic flame", "♦" }, { "blood", "Blood", "▼" }, { "pulsar", "Pulsar", "◎" }, { "fireflies", "Fireflies", "*" }, { "meteors", "Meteors", "☄" },
	}
	local known = {}
	for _, item in ipairs(FX.list) do known[item[1]] = item[2] end
	function FX.title(id) return known[id] or "No effect" end
	FX.limits = {
		speed = { 0, 200, 100 }, amount = { 10, 200, 100 }, size = { 40, 250, 100 }, glow = { 0, 200, 100 },
		opacity = { 0, 100, 90 }, blur = { 0, 100, 30 }, bright = { 30, 170, 100 }, color = { 0, 200, 100 }, smooth = { 0, 100, 50 },
	}
	FX.directions = { "AUTO", "UP", "DOWN", "LEFT", "RIGHT" }
	FX.qualities = { "LOW", "MEDIUM", "HIGH" }
	local QUALITY = { LOW = 0.55, MEDIUM = 1, HIGH = 1.35 }
	local VECTORS = { UP = { 0, -1 }, DOWN = { 0, 1 }, LEFT = { -1, 0 }, RIGHT = { 1, 0 } }

	function FX.defaults(id)
		local t = { direction = "AUTO", quality = "MEDIUM" }
		for k, v in pairs(FX.limits) do t[k] = v[3] end
		return t
	end

	function FX.sanitize(data)
		local s = { enabled = true, anim = true, perf = "AUTO", slots = {}, fx = {}, fav = {}, profiles = {} }
		if type(data) ~= "table" then data = {} end
		if data.enabled == false then s.enabled = false end
		if data.anim == false then s.anim = false end
		if data.perf == "ON" or data.perf == "OFF" then s.perf = data.perf end
		for _, slot in ipairs(type(data.slots) == "table" and data.slots or {}) do
			if #s.slots < 3 and type(slot) == "table" and known[slot.id] then
				table.insert(s.slots, { id = slot.id, power = clamp(tonumber(slot.power) or 100, 0, 100) })
			end
		end
		if #s.slots == 0 then s.slots[1] = { id = "fire", power = 100 } end
		for id, values in pairs(type(data.fx) == "table" and data.fx or {}) do
			if known[id] and type(values) == "table" then
				local t = FX.defaults()
				for k, range in pairs(FX.limits) do t[k] = clamp(tonumber(values[k]) or range[3], range[1], range[2]) end
				if table.find(FX.directions, values.direction) then t.direction = values.direction end
				if QUALITY[values.quality] then t.quality = values.quality end
				s.fx[id] = t
			end
		end
		for id, v in pairs(type(data.fav) == "table" and data.fav or {}) do
			if known[id] and v == true then s.fav[id] = true end
		end
		for name, profile in pairs(type(data.profiles) == "table" and data.profiles or {}) do
			if type(name) == "string" and type(profile) == "table" then s.profiles[name] = profile end
		end
		return s
	end

	local function context(layer, W, H, o, factor, power)
		local c = { W = W, H = H }
		c.layersCount = o.quality == "LOW" and 2 or o.quality == "HIGH" and 4 or 3
		c.glowPower = o.quality == "LOW" and 0 or o.glow / 100
		local alpha = o.opacity / 100 * power
		local amount = o.amount / 100 * QUALITY[o.quality] * factor * (0.35 + 0.65 * power)
		local scale = o.size / 100 * clamp(W / 500, 0.45, 1)
		local glow, blur = o.glow / 100, o.blur / 100
		c.direction = VECTORS[o.direction]
		c.sign = (o.direction == "UP" or o.direction == "LEFT") and -1 or 1
		c.scale = scale
		function c.count(n, cap) return clamp(floor(n * amount + 0.5), 1, cap or 160) end
		function c.col(color)
			local h, s, v = color:ToHSV()
			return hsv(h, clamp(s * o.color / 100, 0, 1), clamp(v * o.bright / 100, 0, 1))
		end
		function c.a(t) return clamp(1 - (1 - t) * alpha, 0, 1) end
		function c.box(color, t, w, h, x, y, round, parent)
			local f = new("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5), BorderSizePixel = 0, ZIndex = layer.ZIndex,
				BackgroundColor3 = c.col(color), BackgroundTransparency = c.a(t),
				Size = UDim2.fromOffset(w, h), Position = UDim2.fromOffset(x or -99, y or -99),
			}, parent or layer)
			if round then new("UICorner", { CornerRadius = UDim.new(1, 0) }, f) end
			return f
		end
		local function halo(f, color, spread, t)
			local h = c.box(color, t, 0, 0, 0, 0, true, f)
			h.Size, h.Position = UDim2.fromScale(spread, spread), UDim2.fromScale(0.5, 0.5)
		end
		function c.dot(color, t, size)
			local f = c.box(color, t, size * scale, size * scale, nil, nil, true)
			if glow > 0 and o.quality ~= "LOW" then halo(f, color, 2 + blur * 2, clamp(1 - 0.18 * glow / (1 + blur), t, 1)) end
			return f
		end
		function c.blob(color, t, size)
			local f = c.box(color, t, size * scale, size * scale, nil, nil, true)
			local edge = clamp(t + (1 - t) * 0.45, 0, 1)
			halo(f, color, 1.25 + blur * 0.6, edge)
			if o.quality ~= "LOW" then halo(f, color, 1.55 + blur, clamp(edge + (1 - edge) * (0.6 - 0.3 * min(glow, 1)), 0, 1)) end
			return f
		end
		function c.line(color, t, thick)
			return c.box(color, t, 1, thick)
		end
		function c.join(f, x1, y1, x2, y2, thick)
			local dx, dy = x2 - x1, y2 - y1
			f.Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2)
			f.Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy) + 1, thick)
			f.Rotation = math.deg(math.atan2(dy, dx))
		end
		function c.move(f, x, y) f.Position = UDim2.fromOffset(x, y) end
		return c
	end

	local function field(c, o)
		local items = {}
		local vx, vy = o.vx or 0, o.vy or 0
		if c.direction then
			local m = max(math.sqrt(vx * vx + vy * vy), 18)
			vx, vy = c.direction[1] * m, c.direction[2] * m
		end
		for i = 1, c.count(o.n, o.cap) do
			local size = o.min + random() * (o.max - o.min)
			local f = o.make(size, i)
			local depthK = 0.55 + 0.85 * (size - o.min) / max(o.max - o.min, 0.001)
			items[i] = { f = f, x = random() * c.W, y = random() * c.H, k = depthK, p = random() * TAU, base = f.BackgroundTransparency }
		end
		return function(dt, t)
			for _, it in ipairs(items) do
				it.x = (it.x + vx * it.k * dt + 20) % (c.W + 40) - 20
				it.y = (it.y + vy * it.k * dt + 20) % (c.H + 40) - 20
				local sway = o.sway and sin(t * it.k + it.p) * o.sway or 0
				c.move(it.f, it.x + (vy ~= 0 and sway or 0), it.y + (vy == 0 and sway or 0))
				if o.twinkle then it.f.BackgroundTransparency = clamp(it.base + (1 - it.base) * (0.5 + 0.5 * sin(t * 1.1 * it.k + it.p)) * o.twinkle * 0.7, 0, 1) end
				if o.spin then it.f.Rotation = (t * 50 * it.k + it.p * 57) % 360 end
			end
		end
	end
	local function both(...)
		local list = { ... }
		return function(dt, t) for _, f in ipairs(list) do f(dt, t) end end
	end
	local function rise(c, n, colors, size, height, speed, spread)
		local items = {}
		local dir = c.direction or { 0, -1 }
		for i = 1, c.count(n) do
			items[i] = { f = c.dot(colors[1], 0.35, size), x = random(), life = random(), k = 0.6 + random() * 0.8, p = random() * TAU }
		end
		return function(dt, t)
			for _, it in ipairs(items) do
				it.life += dt * speed * it.k
				if it.life > 1 then it.life, it.x = it.life % 1, random() end
				local l = it.life
				local x = it.x * c.W + sin(t * 3 + it.p) * spread * l + dir[1] * l * c.W * height
				local y = (dir[2] > 0 and 0 or c.H) + dir[2] * l * c.H * height
				c.move(it.f, x, y)
				it.f.BackgroundColor3 = c.col(colors[min(#colors, floor(l * #colors) + 1)])
				it.f.BackgroundTransparency = c.a(1 - 0.7 * (1 - l) * min(l * 6, 1))
				local s = size * c.scale * (1 - l * 0.7)
				it.f.Size = UDim2.fromOffset(s, s)
			end
		end
	end

	build.magic = function(c) return rise(c, 80, { FX.glow[3], FX.glow[2], FX.glow[1] }, 40, 0.6, 0.6, 34) end
	build.blood = function(c)
		return field(c, { n = 35, min = 3, max = 9, vy = 70, make = function(s)
			local f = c.box(rgb(170, 5, 15), 0.15, s * c.scale, s * 2.2 * c.scale)
			new("UICorner", { CornerRadius = UDim.new(0.5, 0) }, f)
			return f
		end })
	end
	build.pulsar = function(c)
		local rings = {}
		for i = 1, c.count(6, 10) do
			local f = c.box(rgb(0, 0, 0), 1, 1, 1, c.W / 2, c.H / 2, true)
			rings[i] = { f = f, s = new("UIStroke", { Color = c.col(rgb(120, 190, 255)), Thickness = 2 * c.scale }, f) }
		end
		local core = c.blob(rgb(200, 230, 255), 0.3, 34)
		c.move(core, c.W / 2, c.H / 2)
		return function(_, t)
			for i, r in ipairs(rings) do
				local d = (i / #rings + t * 0.25 * c.sign) % 1
				r.f.Size = UDim2.fromOffset(d * c.W, d * c.W)
				r.s.Transparency = c.a(d)
			end
		end
	end
	build.fireflies = function(c)
		return field(c, { n = 35, min = 3, max = 7, vx = 9, vy = -5, sway = 40, twinkle = 1, make = function(s) return c.dot(rgb(200, 255, 90), 0.05, s) end })
	end
	build.meteors = function(c)
		return field(c, { n = 14, cap = 28, min = 30, max = 90, vx = -190, vy = 120, make = function(s)
			local f = c.box(rgb(255, 210, 150), 0.1, s * c.scale, 2 * c.scale)
			new("UIGradient", { Transparency = NumberSequence.new(0, 1) }, f)
			f.Rotation = -32
			return f
		end })
	end

	do -- HD-фоны: общие помощники
		local V = Vector2.new
		local function gradient(f, rotation, transparency, color)
			return new("UIGradient", { Rotation = rotation or 0, Transparency = transparency or NumberSequence.new(0), Color = color or ColorSequence.new(Color3.new(1, 1, 1)) }, f)
		end
		local function seq(a, m, b)
			return NumberSequence.new({ NumberSequenceKeypoint.new(0, a), NumberSequenceKeypoint.new(0.5, m), NumberSequenceKeypoint.new(1, b) })
		end
		local function tail() return NumberSequence.new(1, 0) end
		local function rect(c, z, color, t, w, h, x, y, round, parent)
			local f = c.box(color, t, w, h, x, y, round, parent)
			f.ZIndex = z
			return f
		end
		local function line(c, z, color, t, thick)
			return rect(c, z, color, t, 1, thick or 1, nil, nil, true)
		end
		-- мягкое свечение из нескольких прозрачных кругов
		local function glow(c, z, color, t, size, x, y)
			local root = rect(c, z, color, 1, size, size, x, y, true)
			local layers = c.layersCount
			local each = (1 - clamp(t, 0, 0.99)) * 1.25 / layers
			for i = 1, layers do
				local k = 1 - (i - 1) / (layers + 0.35)
				local f = rect(c, z, color, 1 - each, 0, 0, nil, nil, true, root)
				f.Size, f.Position = UDim2.fromScale(k, k), UDim2.fromScale(0.5, 0.5)
			end
			return root
		end
		local function tint(root, color)
			for _, f in ipairs(root:GetChildren()) do
				if f:IsA("Frame") then f.BackgroundColor3 = color end
			end
		end
		local function orb(c, z, color, t, size, haloSize)
			local f = rect(c, z, color, t, size, size, nil, nil, true)
			if c.glowPower > 0 then
				local h = rect(c, z, color, clamp(1 - 0.22 * c.glowPower, t, 1), 0, 0, nil, nil, true, f)
				h.Size, h.Position = UDim2.fromScale(haloSize or 2.8, haloSize or 2.8), UDim2.fromScale(0.5, 0.5)
			end
			return f
		end
		local function sky(c, top, bottom, t)
			local f = rect(c, 0, Color3.new(1, 1, 1), t, c.W, c.H, c.W / 2, c.H / 2)
			gradient(f, 90, nil, ColorSequence.new(c.col(top), c.col(bottom)))
			return f
		end
		-- звёздочка-блик из двух лучей
		local function flare(c, z, color, size)
			local a, b = rect(c, z, color, 0.15, size, 1.2), rect(c, z, color, 0.15, 1.2, size)
			gradient(a, 0, seq(1, 0, 1))
			gradient(b, 90, seq(1, 0, 1))
			return function(x, y, power)
				c.move(a, x, y) c.move(b, x, y)
				a.Size, b.Size = UDim2.fromOffset(size * power, 1.2), UDim2.fromOffset(1.2, size * power)
			end
		end
		local function stars(c, n, z, maxY)
			local list = {}
			for i = 1, c.count(n) do
				local s = (0.8 + random() * 1.6)
				local f = rect(c, z, rgb(225, 232, 255), 0.3, s, s, random() * c.W, random() * c.H * (maxY or 1), true)
				list[i] = { f = f, p = random() * TAU, k = 0.6 + random() * 2.4 }
			end
			return function(t)
				for _, s in ipairs(list) do s.f.BackgroundTransparency = c.a(0.45 + 0.28 * sin(t * s.k * 0.5 + s.p)) end
			end
		end
		-- слой из столбиков: сплошная поверхность волны с гребнем
		local function surface(c, z, n, top, bottom, t, shape, crest)
			local items, count = {}, c.count(n, 64)
			count = max(count, 24)
			for i = 1, count do
				local x0, x1 = floor((i - 1) * c.W / count), floor(i * c.W / count)
				local f = rect(c, z, Color3.new(1, 1, 1), t, x1 - x0, 10)
				f.AnchorPoint = V(0, 1)
				gradient(f, 90, nil, ColorSequence.new(c.col(top), c.col(bottom)))
				items[i] = { f = f, x = x0, w = x1 - x0, mid = (x0 + x1) / 2 / c.W }
				if crest then items[i].edge = line(c, z, crest, 0.3, 2) end
			end
			return function(time)
				local px, py
				for _, it in ipairs(items) do
					local h = shape(it.mid, time)
					it.f.Position = UDim2.fromOffset(it.x, c.H)
					it.f.Size = UDim2.fromOffset(it.w, h)
					if it.edge then
						local x, y = it.x + it.w / 2, c.H - h
						c.join(it.edge, px or x - it.w, py or y, x, y, 2 * c.scale)
						px, py = x, y
					end
				end
			end
		end
		local function wrap(v, size, pad) return (v + pad) % (size + pad * 2) - pad end
		local function flowDir(c, dx, dy)
			if c.direction then
				local m = math.sqrt(dx * dx + dy * dy)
				return c.direction[1] * m, c.direction[2] * m
			end
			return dx, dy
		end

		build.galaxy = function(c)
			sky(c, rgb(8, 6, 30), rgb(24, 8, 44), 0.35)
			local W, H = c.W, c.H
			local clouds = {}
			for i, col in ipairs({ rgb(100, 45, 200), rgb(30, 90, 220), rgb(200, 55, 150), rgb(30, 160, 200) }) do
				clouds[i] = { f = glow(c, 1, col, 0.74, W * (0.3 + random() * 0.2)), x = 0.15 + random() * 0.7, y = 0.2 + random() * 0.6, p = i * 1.7 }
			end
			local twinkle = stars(c, 70, 2)
			local core = glow(c, 3, rgb(255, 210, 170), 0.45, W * 0.17, W / 2, H / 2)
			local heart = glow(c, 4, rgb(255, 250, 240), 0.15, W * 0.055, W / 2, H / 2)
			local arms = {}
			local palette = { rgb(255, 240, 220), rgb(170, 195, 255), rgb(120, 150, 255), rgb(210, 130, 255) }
			local total = c.count(150, 220)
			for i = 1, total do
				local r = 0.08 + 0.92 * random() ^ 0.8
				local arm = i % 3
				local s = (1 + random() * 2.2) * (1.25 - r * 0.5)
				arms[i] = { f = orb(c, 3, palette[min(4, floor(r * 4) + 1)], 0.1 + r * 0.35, s, 3.2), r = r,
					a = arm * TAU / 3 + r * 5.2 + (random() - 0.5) * 0.55 }
			end
			local bright = {}
			for i = 1, c.count(5, 8) do bright[i] = { f = flare(c, 5, rgb(220, 230, 255), 18 * c.scale), x = random() * W, y = random() * H, p = random() * TAU } end
			local comet = line(c, 5, rgb(210, 230, 255), 1, 2)
			gradient(comet, 0, tail())
			local cometT, cx, cy = 2, 0, 0
			local tilt = -0.32
			return function(dt, t)
				twinkle(t)
				for _, n in ipairs(clouds) do c.move(n.f, W * n.x + sin(t * 0.09 + n.p) * 34, H * n.y + cos(t * 0.07 + n.p) * 22) end
				local pulse = 1 + 0.07 * sin(t * 1.4)
				core.Size = UDim2.fromOffset(W * 0.17 * pulse, W * 0.17 * pulse)
				heart.Size = UDim2.fromOffset(W * 0.055 / pulse, W * 0.055 / pulse)
				for _, s in ipairs(arms) do
					local a = s.a + t * c.sign * 0.09 / (s.r + 0.35)
					local x, y = cos(a) * s.r * W * 0.46, sin(a) * s.r * W * 0.21
					c.move(s.f, W / 2 + x * cos(tilt) - y * sin(tilt), H / 2 + x * sin(tilt) + y * cos(tilt))
				end
				for _, b in ipairs(bright) do b.f(b.x, b.y, 0.35 + 0.65 * max(0, sin(t * 0.9 + b.p)) ^ 3) end
				cometT += dt
				if cometT > 5 then cometT, cx, cy = 0, W * (0.1 + random() * 0.5), H * random() * 0.35 end
				if cometT < 1 then
					local x, y = cx + cometT * W * 0.45, cy + cometT * H * 0.3
					c.join(comet, x - 70 * c.scale, y - 34 * c.scale, x, y, 2)
					comet.BackgroundTransparency = c.a(cometT ^ 2)
				else
					comet.BackgroundTransparency = 1
				end
			end
		end

		build.fire = function(c)
			if getcustomasset and isfile and isfile("fire.jpg") then
				local ok, asset = pcall(getcustomasset, "fire.jpg")
				if ok then new("ImageLabel", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Image = asset, ImageTransparency = c.a(0.6), ScaleType = Enum.ScaleType.Crop, ZIndex = 0 }, c.layer) end
			end
			local W, H = c.W, c.H
			local up = not (c.direction and c.direction[2] > 0)
			local function Y(v) return up and v or H - v end
			local bed = rect(c, 1, rgb(255, 80, 0), 0.25, W, H * 0.5, W / 2, Y(H * 0.75))
			gradient(bed, up and 90 or -90, NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.6, 0.65), NumberSequenceKeypoint.new(1, 0) }))
			local embers = {}
			for i = 1, c.count(7, 10) do embers[i] = { f = glow(c, 2, rgb(255, 110, 10), 0.55, W * 0.16), x = (i - 0.5) / c.count(7, 10), p = random() * TAU } end
			local tongues = {}
			local looks = { { rgb(170, 20, 5), 0.4, 46, 0.62, 3 }, { rgb(255, 105, 5), 0.3, 30, 0.46, 4 }, { rgb(255, 215, 80), 0.2, 16, 0.3, 5 } }
			for layer, look in ipairs(looks) do
				for i = 1, c.count(layer == 1 and 20 or 17, 30) do
					local f = rect(c, look[5], look[1], look[2], 10, 10, nil, nil, true)
					f.AnchorPoint = V(0.5, 0.5)
					gradient(f, up and 90 or -90, NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.45, 0.5), NumberSequenceKeypoint.new(1, 0) }))
					table.insert(tongues, { f = f, w = look[3], h = look[4], x = random(), life = random(), k = 0.6 + random() * 0.8, p = random() * TAU })
				end
			end
			local sparks = {}
			for i = 1, c.count(34) do sparks[i] = { f = line(c, 6, rgb(255, 190, 70), 0.1, 2), life = random(), x = random(), k = 0.6 + random(), p = random() * TAU } end
			local smoke = {}
			for i = 1, c.count(6, 10) do smoke[i] = { f = glow(c, 1, rgb(90, 55, 55), 0.75, W * 0.14), life = random(), x = random() } end
			return function(dt, t)
				for _, e in ipairs(embers) do
					c.move(e.f, e.x * W + sin(t * 0.7 + e.p) * 20, Y(H - 4))
					local s = W * 0.16 * (0.85 + 0.2 * sin(t * 5 + e.p) * sin(t * 3.1 + e.p))
					e.f.Size = UDim2.fromOffset(s, s * 0.7)
				end
				for _, f in ipairs(tongues) do
					f.life += dt * f.k * 0.85
					if f.life > 1 then f.life, f.x = f.life % 1, random() end
					local l = f.life
					local grow = sin(l * pi) ^ 0.7
					local height = H * f.h * grow * f.k
					local sway = sin(t * 3.2 + f.p + l * 5) * 16 * l
					local w = f.w * c.scale * (1 - l * 0.55) * (0.85 + 0.15 * sin(t * 11 + f.p))
					f.f.Size = UDim2.fromOffset(w, height)
					f.f.Position = UDim2.fromOffset(f.x * W + sway, Y(H - height / 2 + 14 - l * H * 0.08))
					f.f.Rotation = sin(t * 2.6 + f.p) * 9 * (up and 1 or -1)
				end
				for _, s in ipairs(sparks) do
					s.life += dt * 0.42 * s.k
					if s.life > 1 then s.life, s.x = s.life % 1, random() end
					local function at(l) return s.x * W + sin(l * 9 + s.p) * 30 * l, Y(H - l * H * 0.95) end
					local x1, y1 = at(max(s.life - 0.035, 0))
					local x2, y2 = at(s.life)
					c.join(s.f, x1, y1, x2, y2, 2 * c.scale)
					s.f.BackgroundTransparency = c.a(s.life ^ 1.5)
				end
				for _, s in ipairs(smoke) do
					s.life += dt * 0.12
					if s.life > 1 then s.life, s.x = s.life % 1, random() end
					local size = W * (0.08 + s.life * 0.14)
					s.f.Size = UDim2.fromOffset(size, size)
					c.move(s.f, s.x * W + s.life * 40, Y(H * (0.55 - s.life * 0.6)))
				end
			end
		end

		build.water = function(c)
			local W, H = c.W, c.H
			sky(c, rgb(30, 150, 200), rgb(2, 20, 60), 0.4)
			local rays = {}
			for i = 1, c.count(6, 9) do
				local f = rect(c, 1, rgb(170, 240, 255), 0.72, (20 + random() * 40) * c.scale, H * 1.3)
				gradient(f, 90, NumberSequence.new(0, 1))
				f.Rotation = 18
				rays[i] = { f = f, p = random() * TAU }
			end
			local caustics = {}
			for i = 1, c.count(22, 34) do caustics[i] = { f = line(c, 2, rgb(160, 245, 255), 0.7, 2), x = random() * W, y = H * (0.25 + random() * 0.7), p = random() * TAU } end
			local waves = {}
			for i, look in ipairs({ { rgb(40, 130, 210), rgb(8, 40, 110), 0.55, 0.34 }, { rgb(30, 165, 225), rgb(5, 55, 130), 0.55, 0.26 }, { rgb(90, 215, 240), rgb(10, 80, 160), 0.6, 0.17 } }) do
				waves[i] = surface(c, 2 + i, 36, look[1], look[2], look[3], function(x, t)
					return H * (look[4] + 0.035 * sin(x * (9 + i * 3) + t * (1 + i * 0.35) * (i % 2 == 0 and -1 or 1)) + 0.018 * sin(x * 27 - t * 2.1 + i))
				end, rgb(190, 250, 255))
			end
			local bubbles = {}
			for i = 1, c.count(26) do
				local s = (4 + random() ^ 2 * 14) * c.scale
				local f = rect(c, 6, rgb(170, 230, 255), 0.86, s, s, nil, nil, true)
				new("UIStroke", { Color = c.col(rgb(200, 245, 255)), Transparency = c.a(0.35), Thickness = 1 }, f)
				local shine = rect(c, 1, rgb(255, 255, 255), 0.1, s * 0.25, s * 0.25, nil, nil, true, f)
				shine.Position = UDim2.fromScale(0.3, 0.3)
				bubbles[i] = { f = f, x = random() * W, y = random() * H, v = 14 + s * 2.4, p = random() * TAU }
			end
			return function(dt, t)
				for i, r in ipairs(rays) do c.move(r.f, W * (i - 0.5) / #rays + sin(t * 0.35 + r.p) * 50, H * 0.45) r.f.BackgroundTransparency = c.a(0.72 + 0.14 * sin(t * 0.9 + r.p)) end
				for _, k in ipairs(caustics) do
					local x, y = k.x + sin(t * 0.8 + k.p) * 24, k.y + cos(t * 0.6 + k.p) * 9
					local len, a = (14 + 9 * sin(t * 1.7 + k.p)) * c.scale, sin(t * 0.7 + k.p) * 0.5
					c.join(k.f, x - cos(a) * len, y - sin(a) * len, x + cos(a) * len, y + sin(a) * len, 2)
					k.f.BackgroundTransparency = c.a(0.72 + 0.25 * sin(t * 1.9 + k.p))
				end
				for _, w in ipairs(waves) do w(t * c.sign) end
				for _, b in ipairs(bubbles) do
					b.y -= b.v * dt
					if b.y < -20 then b.y, b.x = H + 20, random() * W end
					c.move(b.f, b.x + sin(t * 2 + b.p) * 7, b.y)
				end
			end
		end

		build.matrix = function(c)
			local W, H = c.W, c.H
			sky(c, rgb(0, 14, 8), rgb(0, 30, 16), 0.45)
			local glyphs = { "0", "1", "7", "Z", "X", "+", "=", "ア", "カ", "サ", "タ", "ナ", "ハ", "マ", "ラ", "ミ", "ウ", "ネ" }
			local down = not (c.direction and c.direction[2] < 0)
			local drops = {}
			for layer, look in ipairs({ { 9, 18, 8, 0.55, 45 }, { 13, 14, 10, 0.25, 80 }, { 17, 8, 12, 0, 125 } }) do
				local size = max(7, floor(look[1] * c.scale))
				for i = 1, c.count(look[2], 30) do
					local x = random() * W
					local head = layer > 1 and glow(c, layer, rgb(80, 255, 150), 0.7, size * 2.4) or nil
					local cells = {}
					for k = 1, look[3] do
						cells[k] = new("TextLabel", { BackgroundTransparency = 1, Size = UDim2.fromOffset(size, size), AnchorPoint = V(0.5, 0.5),
							Font = Enum.Font.Code, TextSize = size, Text = glyphs[random(#glyphs)], ZIndex = layer,
							TextColor3 = c.col(k == 1 and rgb(230, 255, 235) or k < 4 and rgb(60, 255, 130) or rgb(15, 175, 80)),
							TextTransparency = c.a(look[4] + (1 - look[4]) * ((k - 1) / look[3]) ^ 1.2) }, c.layer)
					end
					table.insert(drops, { cells = cells, head = head, size = size, x = x, y = random() * H, v = look[5] * (0.7 + random() * 0.7) })
				end
			end
			local scan = rect(c, 4, rgb(80, 255, 160), 0.85, W, 40 * c.scale)
			gradient(scan, 90, seq(1, 0, 1))
			return function(dt, t)
				for _, d in ipairs(drops) do
					d.y = (d.y + d.v * dt) % (H + d.size * #d.cells)
					for k, cell in ipairs(d.cells) do
						local y = d.y - (k - 1) * d.size
						cell.Position = UDim2.fromOffset(d.x, down and y or H - y)
					end
					if d.head then c.move(d.head, d.x, down and d.y or H - d.y) end
					if random() < 0.18 then d.cells[random(#d.cells)].Text = glyphs[random(#glyphs)] end
				end
				c.move(scan, W / 2, (t * 70) % (H + 80) - 40)
			end
		end

		build.neon = function(c)
			local W, H = c.W, c.H
			local hues = { rgb(0, 225, 255), rgb(255, 50, 200), rgb(140, 80, 255), rgb(60, 255, 170) }
			local bokeh = {}
			for i = 1, c.count(10, 16) do bokeh[i] = { f = glow(c, 1, hues[i % 4 + 1], 0.8, (40 + random() * 70) * c.scale), x = random() * W, y = random() * H, p = random() * TAU } end
			local nodes = {}
			for i = 1, c.count(40, 60) do
				local col = hues[i % 4 + 1]
				local trail = line(c, 2, col, 0.45, 2)
				gradient(trail, 0, tail())
				nodes[i] = { f = orb(c, 4, col, 0.05, (3 + random() * 4) * c.scale, 3), trail = trail, col = c.col(col),
					x = random() * W, y = random() * H, vx = (random() - 0.5) * 50, vy = (random() - 0.5) * 50, p = random() * TAU }
			end
			local links = {}
			for i = 1, c.count(34, 48) do links[i] = line(c, 3, rgb(130, 150, 255), 1, 1) end
			local reach = 92 * c.scale
			return function(dt, t)
				for _, b in ipairs(bokeh) do c.move(b.f, b.x + sin(t * 0.2 + b.p) * 40, b.y + cos(t * 0.16 + b.p) * 30) end
				local fx, fy = flowDir(c, 8, -10)
				for _, n in ipairs(nodes) do
					local vx, vy = n.vx + fx + sin(t * 0.9 + n.p) * 18, n.vy + fy + cos(t * 0.7 + n.p) * 18
					n.x, n.y = wrap(n.x + vx * dt, W, 20), wrap(n.y + vy * dt, H, 20)
					c.move(n.f, n.x, n.y)
					c.join(n.trail, n.x - vx * 0.45, n.y - vy * 0.45, n.x, n.y, 2 * c.scale)
				end
				local used = 0
				for i = 1, #nodes do
					local a = nodes[i]
					for j = i + 1, #nodes do
						if used >= #links then break end
						local b = nodes[j]
						local dx, dy = a.x - b.x, a.y - b.y
						local d = dx * dx + dy * dy
						if d < reach * reach then
							used += 1
							local f = links[used]
							c.join(f, a.x, a.y, b.x, b.y, 1)
							f.BackgroundColor3 = a.col
							f.BackgroundTransparency = c.a(0.35 + 0.65 * math.sqrt(d) / reach)
						end
					end
				end
				for i = used + 1, #links do links[i].BackgroundTransparency = 1 end
			end
		end

		build.aurora = function(c)
			local W, H = c.W, c.H
			sky(c, rgb(2, 8, 30), rgb(8, 32, 48), 0.4)
			local twinkle = stars(c, 80, 1, 0.8)
			local curtains = {}
			for layer = 1, 3 do
				local cols, n = {}, max(c.count(36, 52), 24)
				for i = 1, n do
					local f = rect(c, 1 + layer, rgb(255, 255, 255), 0.5 + layer * 0.06, W / n * 1.5, 100)
					local g = gradient(f, 90, NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.3, 0.55),
						NumberSequenceKeypoint.new(0.72, 0), NumberSequenceKeypoint.new(1, 1) }))
					cols[i] = { f = f, g = g, x = (i - 0.5) / n }
				end
				curtains[layer] = cols
			end
			for i = 1, 9 do -- силуэт гор
				local s = (90 + random() * 90) * c.scale
				local m = rect(c, 5, rgb(4, 10, 20), 0.1, s, s, (i - 1) * W / 8, H + s * 0.22)
				m.Rotation = 45
			end
			return function(_, t)
				twinkle(t)
				local tm = t * c.sign
				for layer, cols in ipairs(curtains) do
					for _, col in ipairs(cols) do
						local x = col.x
						local base = H * (0.26 + layer * 0.12) + H * 0.09 * sin(x * (5 + layer) + tm * 0.45 + layer) + H * 0.045 * sin(x * 14 - tm * 0.7)
						local h = H * (0.34 + 0.16 * sin(x * 11 + tm * 0.8 + layer * 2)) * (0.8 + 0.2 * sin(x * 37 + tm * 2.2))
						col.f.Position = UDim2.fromOffset(x * W + sin(tm * 0.6 + x * 9) * 8, base)
						col.f.Size = UDim2.fromOffset(W / #cols * 1.5, h)
						local hue = 0.4 + 0.11 * sin(x * 3 + tm * 0.22 + layer)
						col.g.Color = ColorSequence.new({ ColorSequenceKeypoint.new(0, c.col(hsv((hue + 0.38) % 1, 0.75, 1))),
							ColorSequenceKeypoint.new(0.7, c.col(hsv(hue, 0.75, 1))), ColorSequenceKeypoint.new(1, c.col(hsv(hue - 0.04, 0.4, 1))) })
					end
				end
			end
		end

		build.lava = function(c)
			local W, H = c.W, c.H
			sky(c, rgb(30, 4, 2), rgb(120, 22, 0), 0.3)
			local blobs = {}
			for i = 1, c.count(10, 16) do
				blobs[i] = { f = glow(c, 1, ({ rgb(255, 60, 0), rgb(255, 140, 0), rgb(180, 20, 0) })[i % 3 + 1], 0.55, W * (0.12 + random() * 0.14)),
					x = random() * W, y = random() * H, p = random() * TAU }
			end
			local cracks = {}
			for i = 1, c.count(8, 13) do
				local x, y = random() * W, random() * H
				for k = 1, 7 do
					local nx, ny = x + (random() - 0.35) * 62, y + (random() - 0.5) * 46
					local outer, inner = line(c, 2, rgb(255, 80, 0), 0.7, 8), line(c, 3, rgb(255, 210, 80), 0.2, 2)
					c.join(outer, x, y, nx, ny, 9 * c.scale)
					c.join(inner, x, y, nx, ny, max(1, (3.6 - k * 0.38) * c.scale))
					table.insert(cracks, { o = outer, i = inner, p = i * 1.3 + k * 0.45 })
					x, y = nx, ny
				end
			end
			local magma = surface(c, 4, 34, rgb(255, 165, 25), rgb(150, 20, 0), 0.25, function(x, t)
				return H * (0.11 + 0.028 * sin(x * 9 + t * 0.9) + 0.016 * sin(x * 21 - t * 1.4))
			end, rgb(255, 235, 130))
			local bursts = {}
			for i = 1, c.count(10, 16) do
				local f = rect(c, 5, rgb(255, 170, 40), 0.3, 10, 10, nil, nil, true)
				bursts[i] = { f = f, s = new("UIStroke", { Color = c.col(rgb(255, 230, 120)), Thickness = 1.5 }, f), x = random() * W, life = random(), size = 10 + random() * 22 }
			end
			local embers = {}
			for i = 1, c.count(30) do embers[i] = { f = orb(c, 6, rgb(255, 150, 30), 0.1, (1.5 + random() * 2.5) * c.scale, 3), x = random() * W, y = random() * H, v = 18 + random() * 40, p = random() * TAU } end
			return function(dt, t)
				for _, b in ipairs(blobs) do c.move(b.f, b.x + sin(t * 0.25 * c.sign + b.p) * 55, b.y + cos(t * 0.19 + b.p) * 40) end
				for _, k in ipairs(cracks) do
					local heat = 0.5 + 0.5 * sin(t * 1.8 * c.sign - k.p)
					k.i.BackgroundColor3 = c.col(rgb(200, 45, 0):Lerp(rgb(255, 240, 150), heat))
					k.i.BackgroundTransparency = c.a(0.45 - heat * 0.4)
					k.o.BackgroundTransparency = c.a(0.92 - heat * 0.3)
				end
				magma(t)
				for _, b in ipairs(bursts) do
					b.life += dt * 0.45
					if b.life > 1 then b.life, b.x = b.life % 1, random() * W end
					local s = b.size * c.scale * (0.3 + b.life)
					b.f.Size = UDim2.fromOffset(s, s)
					c.move(b.f, b.x, H * 0.9 - sin(b.life * pi * 0.5) * 16)
					b.f.BackgroundTransparency = c.a(0.3 + b.life ^ 3 * 0.7)
					b.s.Transparency = c.a(b.life ^ 2)
				end
				for _, e in ipairs(embers) do
					e.y -= e.v * dt
					if e.y < -10 then e.y, e.x = H + 10, random() * W end
					c.move(e.f, e.x + sin(t * 1.4 + e.p) * 16, e.y)
					e.f.BackgroundTransparency = c.a(clamp(1 - e.y / H, 0.05, 1))
				end
			end
		end

		build.grid = function(c)
			local W, H = c.W, c.H
			local horizon = H * 0.48
			sky(c, rgb(10, 4, 34), rgb(48, 6, 60), 0.35)
			local twinkle = stars(c, 45, 1, 0.42)
			local R = 120 * c.scale
			local sun = glow(c, 1, rgb(255, 50, 150), 0.55, R * 1.9, W / 2, horizon - R * 0.4)
			local disc = rect(c, 2, rgb(255, 255, 255), 0.05, R, R, W / 2, horizon - R * 0.42, true)
			gradient(disc, 90, nil, ColorSequence.new(c.col(rgb(255, 230, 90)), c.col(rgb(255, 30, 140))))
			local stripes = {}
			for i = 1, 5 do stripes[i] = rect(c, 3, rgb(35, 6, 55), 0.05, R * 1.05, 2) end
			local px, py = 0, horizon
			for i = 1, 14 do
				local x = i * W / 14
				local side = math.abs(x / W - 0.5) * 2
				local y = i == 14 and horizon or horizon - (8 + random() * 55) * side * c.scale
				local ridge = line(c, 4, rgb(80, 220, 255), 0.25, 1.5)
				c.join(ridge, px, py, x, y, 1.5)
				px, py = x, y
			end
			local floorBg = rect(c, 4, rgb(12, 2, 28), 0.25, W, H - horizon, W / 2, (H + horizon) / 2)
			gradient(floorBg, 90, NumberSequence.new(0.15, 0.6))
			local n = c.count(9, 13)
			local lanes = {}
			for i = -n, n do
				local f = line(c, 5, rgb(100, 110, 255), 0.4, 1)
				local x1, x2 = W / 2 + i * W * 0.025, W / 2 + i * W * 0.15
				c.join(f, x1, horizon, x2, H, 1.3)
				table.insert(lanes, { x1 = x1, x2 = x2 })
			end
			local rows = {}
			for i = 1, c.count(13, 18) do rows[i] = { f = rect(c, 5, rgb(225, 80, 255), 0.3, W, 2), g = rect(c, 5, rgb(225, 80, 255), 0.8, W, 8) } end
			local pulses = {}
			for i = 1, c.count(8, 12) do
				local f = line(c, 6, rgb(120, 255, 255), 0.05, 2.5)
				gradient(f, 0, tail())
				pulses[i] = { f = f, lane = random(#lanes), d = random() }
			end
			local edge = rect(c, 6, rgb(255, 120, 230), 0.1, W, 2, W / 2, horizon)
			local bloom = rect(c, 6, rgb(255, 60, 200), 0.6, W, 26, W / 2, horizon)
			gradient(bloom, 90, seq(1, 0, 1))
			return function(dt, t)
				twinkle(t)
				local s = R * 1.9 * (1 + 0.05 * sin(t * 1.3))
				sun.Size = UDim2.fromOffset(s, s)
				for i, f in ipairs(stripes) do
					local d = ((i / 5) + t * 0.08) % 1
					c.move(f, W / 2, horizon - R * 0.42 + d * R * 0.5)
					f.Size = UDim2.fromOffset(R * 1.02 * math.sqrt(max(0.05, 1 - d * d)), 1 + d * 4)
				end
				for i, row in ipairs(rows) do
					local d = (i / #rows + t * 0.2 * c.sign) % 1
					local y = horizon + d * d * (H - horizon)
					c.move(row.f, W / 2, y) c.move(row.g, W / 2, y)
					row.f.BackgroundTransparency = c.a(0.95 - d * 0.75)
					row.g.BackgroundTransparency = c.a(1 - d * 0.18)
				end
				for _, p in ipairs(pulses) do
					p.d += dt * 0.55
					if p.d > 1 then p.d, p.lane = 0, random(#lanes) end
					local lane = lanes[p.lane]
					local a, b = max(p.d - 0.16, 0) ^ 2, p.d ^ 2
					c.join(p.f, lane.x1 + (lane.x2 - lane.x1) * a, horizon + (H - horizon) * a, lane.x1 + (lane.x2 - lane.x1) * b, horizon + (H - horizon) * b, 1 + p.d * 2)
				end
				edge.BackgroundTransparency = c.a(0.1 + 0.12 * sin(t * 3))
			end
		end

		build.smoke = function(c)
			local W, H = c.W, c.H
			local hues = { rgb(120, 95, 190), rgb(90, 140, 200), rgb(170, 120, 170) }
			local puffs = {}
			local n = c.count(20, 28)
			for i = 1, n do
				local depth = 1 + i % 3
				local parts = {}
				for k = 1, 3 do
					local s = (55 + depth * 18) * c.scale * (0.65 + random() * 0.5)
					parts[k] = { f = glow(c, depth, hues[depth]:Lerp(rgb(230, 230, 245), (k - 1) * 0.16), 0.82, s), s = s,
						ox = (random() - 0.5) * s * 0.8, oy = (random() - 0.5) * s * 0.5, p = random() * TAU }
				end
				puffs[i] = { parts = parts, x = random() * W, life = i / n, depth = depth }
			end
			return function(dt, t)
				local dx, dy = flowDir(c, 0.12, -1)
				for _, p in ipairs(puffs) do
					p.life += dt * (0.045 + p.depth * 0.012)
					if p.life > 1 then p.life, p.x = p.life % 1, random() * W end
					local l = p.life
					local x = p.x + dx * l * H + sin(t * 0.45 + p.x) * 34 * l
					local y = (dy > 0 and -40 or H + 40) + dy * l * (H + 80) + (dy == 0 and (p.x % H) - H - 40 or 0)
					local grow, fade = 0.55 + l * 1.15, sin(l * pi)
					for _, part in ipairs(p.parts) do
						local a = t * 0.25 + part.p
						c.move(part.f, x + part.ox * grow + cos(a) * 12, y + part.oy * grow + sin(a) * 9)
						local s = part.s * grow
						part.f.Size = UDim2.fromOffset(s, s * 0.82)
						for _, ring in ipairs(part.f:GetChildren()) do ring.BackgroundTransparency = c.a(1 - fade * 0.13) end
					end
				end
			end
		end

		build.geometry = function(c)
			local W, H = c.W, c.H
			local phi = 1.618
			local models = {
				{ v = { { 1.5, 0, 0 }, { -1.5, 0, 0 }, { 0, 1.5, 0 }, { 0, -1.5, 0 }, { 0, 0, 1.5 }, { 0, 0, -1.5 } }, limit = 4.6 },
				{ v = { { -1, -1, -1 }, { 1, -1, -1 }, { 1, 1, -1 }, { -1, 1, -1 }, { -1, -1, 1 }, { 1, -1, 1 }, { 1, 1, 1 }, { -1, 1, 1 } }, limit = 4.1 },
				{ v = { { 1, 1, 1 }, { 1, -1, -1 }, { -1, 1, -1 }, { -1, -1, 1 } }, limit = 8.1 },
				{ v = { { 0, 1, phi }, { 0, -1, phi }, { 0, 1, -phi }, { 0, -1, -phi }, { 1, phi, 0 }, { -1, phi, 0 }, { 1, -phi, 0 }, { -1, -phi, 0 },
					{ phi, 0, 1 }, { -phi, 0, 1 }, { phi, 0, -1 }, { -phi, 0, -1 } }, limit = 4.1 },
			}
			for _, m in ipairs(models) do
				m.e = {}
				for i = 1, #m.v do
					for j = i + 1, #m.v do
						local a, b = m.v[i], m.v[j]
						if (a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2 < m.limit then table.insert(m.e, { i, j }) end
					end
				end
			end
			local backs = {}
			for i = 1, c.count(5, 8) do backs[i] = { f = glow(c, 1, hsv(0.55 + random() * 0.3, 0.8, 1), 0.82, W * 0.22), x = random() * W, y = random() * H, p = random() * TAU } end
			local shapes = {}
			for i = 1, c.count(7, 10) do
				local m = models[(i - 1) % #models + 1]
				local color = hsv(0.52 + random() * 0.33, 0.65, 1)
				local depth = 0.55 + random() * 0.65
				local s = { m = m, lines = {}, dots = {}, x = random() * W, y = random() * H, r = 26 * depth * c.scale, depth = depth,
					a = random() * TAU, b = random() * TAU, va = (random() - 0.5) * 1.1, vb = 0.25 + random() * 0.6 }
				for k = 1, #m.e do s.lines[k] = line(c, 3, color, 0.3, 1.5) end
				for k = 1, #m.v do s.dots[k] = orb(c, 4, color:Lerp(rgb(255, 255, 255), 0.5), 0.1, 4 * depth * c.scale, 2.8) end
				shapes[i] = s
			end
			return function(dt, t)
				for _, b in ipairs(backs) do c.move(b.f, b.x + sin(t * 0.2 + b.p) * 35, b.y + cos(t * 0.15 + b.p) * 25) end
				local dx, dy = flowDir(c, 0.3, -1)
				for _, s in ipairs(shapes) do
					s.x, s.y = wrap(s.x + dx * s.depth * 13 * dt, W, 60), wrap(s.y + dy * s.depth * 13 * dt, H, 60)
					s.a += dt * s.va * c.sign
					s.b += dt * s.vb * c.sign
					local pts = {}
					for k, v in ipairs(s.m.v) do
						local x, z = v[1] * cos(s.b) - v[3] * sin(s.b), v[1] * sin(s.b) + v[3] * cos(s.b)
						local y, z2 = v[2] * cos(s.a) - z * sin(s.a), v[2] * sin(s.a) + z * cos(s.a)
						local p = 4.5 / (4.5 + z2)
						pts[k] = { s.x + x * s.r * p, s.y + y * s.r * p, z2 }
						c.move(s.dots[k], pts[k][1], pts[k][2])
						s.dots[k].BackgroundTransparency = c.a(clamp(0.35 + z2 * 0.25, 0, 0.85))
					end
					for k, e in ipairs(s.m.e) do
						local a, b = pts[e[1]], pts[e[2]]
						c.join(s.lines[k], a[1], a[2], b[1], b[2], 1.4)
						s.lines[k].BackgroundTransparency = c.a(clamp(0.4 + (a[3] + b[3]) * 0.14, 0.05, 0.85))
					end
				end
			end
		end

		build.snow = function(c)
			local W, H = c.W, c.H
			sky(c, rgb(14, 26, 60), rgb(60, 90, 140), 0.55)
			glow(c, 1, rgb(200, 220, 255), 0.6, W * 0.2, W * 0.82, H * 0.14) -- луна
			local flakes = {}
			for layer, look in ipairs({ { 80, 1.5, 3, 18, 0.45 }, { 40, 3, 5, 32, 0.2 } }) do
				for _ = 1, c.count(look[1]) do
					local s = (look[2] + random() * (look[3] - look[2])) * c.scale
					table.insert(flakes, { f = orb(c, layer + 1, rgb(235, 245, 255), look[5], s, 2.4), x = random() * W, y = random() * H, v = look[4] * (0.7 + random() * 0.6), p = random() * TAU })
				end
			end
			for _ = 1, c.count(14, 22) do
				local s = (9 + random() * 11) * c.scale
				local root = rect(c, 5, rgb(255, 255, 255), 1, s, s)
				for k = 0, 2 do
					local arm = rect(c, 1, rgb(240, 248, 255), 0.1, s, 1.3, nil, nil, true, root)
					arm.Position, arm.Rotation = UDim2.fromScale(0.5, 0.5), k * 60
					for _, at in ipairs({ 0.2, 0.8 }) do
						local twig = rect(c, 1, rgb(240, 248, 255), 0.2, 1, s * 0.26, nil, nil, true, arm)
						twig.Position = UDim2.fromScale(at, 0.5)
					end
				end
				table.insert(flakes, { f = root, x = random() * W, y = random() * H, v = 42 + random() * 26, p = random() * TAU, spin = (random() - 0.5) * 90 })
			end
			local drift = surface(c, 6, 36, rgb(245, 250, 255), rgb(150, 180, 225), 0.25, function(x, t)
				return H * (0.055 + 0.022 * sin(x * 8 + 1) + 0.012 * sin(x * 19) + 0.002 * sin(t))
			end)
			drift(0)
			return function(dt, t)
				local wind = sin(t * 0.23) * 22 + sin(t * 0.71) * 9
				local dx, dy = flowDir(c, 0, 1)
				for _, f in ipairs(flakes) do
					f.x = wrap(f.x + (dx + wind / 45) * f.v * dt, W, 16)
					f.y = wrap(f.y + dy * f.v * dt, H, 16)
					c.move(f.f, f.x + sin(t * 1.2 + f.p) * 9, f.y)
					if f.spin then f.f.Rotation = t * f.spin % 360 end
				end
			end
		end

		build.petals = function(c)
			local W, H = c.W, c.H
			local bokeh = {}
			for i = 1, c.count(11, 16) do bokeh[i] = { f = glow(c, 1, i % 2 == 0 and rgb(255, 120, 180) or rgb(255, 205, 225), 0.8, (35 + random() * 75) * c.scale), x = random() * W, y = random() * H, p = random() * TAU } end
			local petals = {}
			for layer, look in ipairs({ { 24, 9, 22, 0.5 }, { 18, 14, 34, 0.2 }, { 9, 21, 52, 0.05 } }) do
				for i = 1, c.count(look[1]) do
					local s = look[2] * c.scale * (0.75 + random() * 0.5)
					local f = rect(c, layer + 1, rgb(255, 255, 255), look[4], s, s * 0.68)
					new("UICorner", { CornerRadius = UDim.new(0.5, 0) }, f)
					gradient(f, 25, nil, ColorSequence.new(c.col(rgb(255, 245, 248)), c.col(i % 3 == 0 and rgb(255, 160, 200) or rgb(255, 105, 165))))
					local notch = rect(c, 1, rgb(255, 80, 140), 0.45, 0, 0, nil, nil, true, f)
					notch.Size, notch.Position = UDim2.fromScale(0.52, 0.08), UDim2.fromScale(0.64, 0.5)
					table.insert(petals, { f = f, s = s, x = random() * W, y = random() * H, v = look[3] * (0.75 + random() * 0.5), p = random() * TAU, k = 0.7 + random() })
				end
			end
			return function(dt, t)
				for _, b in ipairs(bokeh) do c.move(b.f, b.x + sin(t * 0.18 + b.p) * 30, b.y + cos(t * 0.14 + b.p) * 22) end
				local gust = 14 + 22 * max(0, sin(t * 0.31)) ^ 2
				local dx, dy = flowDir(c, 0.45, 0.9)
				for _, p in ipairs(petals) do
					p.x = wrap(p.x + (dx * p.v + gust) * dt, W, 24)
					p.y = wrap(p.y + dy * p.v * dt, H, 24)
					c.move(p.f, p.x + sin(t * p.k + p.p) * 22, p.y + cos(t * p.k * 1.4 + p.p) * 6)
					local flip = math.abs(cos(t * p.k * 1.7 + p.p))
					p.f.Size = UDim2.fromOffset(p.s, p.s * (0.16 + 0.56 * flip))
					p.f.Rotation = (t * 40 * p.k + p.p * 57) % 360
				end
			end
		end

		build.lightning = function(c)
			local W, H = c.W, c.H
			sky(c, rgb(8, 8, 28), rgb(28, 24, 62), 0.3)
			local clouds = {}
			for i = 1, c.count(12, 18) do clouds[i] = { f = glow(c, 2, i % 2 == 0 and rgb(70, 65, 120) or rgb(40, 42, 85), 0.45, W * (0.15 + random() * 0.14)), x = random() * W, y = random() * H * 0.2, v = 5 + random() * 10 } end
			local flash = rect(c, 1, rgb(160, 175, 255), 1, W, H, W / 2, H / 2)
			local rain = {}
			for i = 1, c.count(55, 90) do
				local f = line(c, 3, rgb(150, 180, 240), 0.55 + random() * 0.25, 1)
				gradient(f, 0, tail())
				rain[i] = { f = f, x = random() * W, y = random() * H, v = 380 + random() * 260 }
			end
			local function segment(z, color, thick) return line(c, z, color, 1, thick) end
			local bolts = {}
			for i = 1, c.count(2, 3) do
				local b = { main = {}, branch = {}, wait = (i - 1) * 1.1 + random() * 0.5, life = 0, lines = {} }
				for k = 1, 16 do b.main[k] = { segment(4, rgb(130, 150, 255), 9), segment(5, rgb(240, 246, 255), 2) } end
				for k = 1, 10 do b.branch[k] = { segment(4, rgb(130, 150, 255), 5), segment(5, rgb(200, 215, 255), 1) } end
				b.impact = glow(c, 4, rgb(150, 170, 255), 0.35, 90 * c.scale)
				bolts[i] = b
			end
			local function path(x1, y1, x2, y2)
				local pts = { { x1, y1 }, { x2, y2 } }
				local offset = 80 * c.scale
				for _ = 1, 4 do
					local out = { pts[1] }
					for i = 2, #pts do
						local a, b = pts[i - 1], pts[i]
						table.insert(out, { (a[1] + b[1]) / 2 + (random() - 0.5) * offset, (a[2] + b[2]) / 2 + (random() - 0.5) * offset * 0.3 })
						table.insert(out, b)
					end
					pts, offset = out, offset * 0.55
				end
				return pts
			end
			local function strike(b)
				local x = W * (0.12 + random() * 0.76)
				local pts = path(x, 0, x + (random() - 0.5) * W * 0.35, H * (0.65 + random() * 0.33))
				for k, pair in ipairs(b.main) do
					local a, d = pts[k], pts[k + 1]
					c.join(pair[1], a[1], a[2], d[1], d[2], 10 * c.scale * (1 - k / 24))
					c.join(pair[2], a[1], a[2], d[1], d[2], max(1, 3 * c.scale * (1 - k / 22)))
				end
				local from = pts[random(4, 9)]
				local side = path(from[1], from[2], from[1] + (random() < 0.5 and -1 or 1) * (50 + random() * 90) * c.scale, from[2] + H * 0.24)
				for k, pair in ipairs(b.branch) do
					local a, d = side[k], side[k + 1]
					c.join(pair[1], a[1], a[2], d[1], d[2], 5 * c.scale)
					c.join(pair[2], a[1], a[2], d[1], d[2], 1)
				end
				c.move(b.impact, pts[#pts][1], pts[#pts][2])
			end
			return function(dt, t)
				for _, cloud in ipairs(clouds) do
					cloud.x = wrap(cloud.x + cloud.v * c.sign * dt, W, 80)
					c.move(cloud.f, cloud.x, cloud.y)
				end
				for _, r in ipairs(rain) do
					r.y += r.v * dt
					r.x += r.v * 0.18 * c.sign * dt
					if r.y > H + 20 then r.y, r.x = -20, random() * W end
					r.x = wrap(r.x, W, 20)
					c.join(r.f, r.x - 3 * c.sign, r.y - 17, r.x, r.y, 1)
				end
				local light = 0
				for _, b in ipairs(bolts) do
					b.wait -= dt
					if b.wait <= 0 then
						b.wait, b.life = 1.2 + random() * 2.8, 1
						strike(b)
					end
					b.life = max(0, b.life - dt * 2.4)
					local v = b.life * (b.life > 0.55 and b.life < 0.72 and 0.25 or 1)
					light = max(light, v)
					for _, list in ipairs({ b.main, b.branch }) do
						for _, pair in ipairs(list) do
							pair[1].BackgroundTransparency = c.a(1 - v * 0.35)
							pair[2].BackgroundTransparency = c.a(1 - v)
						end
					end
					for _, ring in ipairs(b.impact:GetChildren()) do ring.BackgroundTransparency = c.a(1 - v * 0.3) end
				end
				flash.BackgroundTransparency = c.a(1 - light * light * 0.28)
			end
		end

		build.waves = function(c)
			local W, H = c.W, c.H
			sky(c, rgb(14, 6, 44), rgb(40, 20, 100), 0.45)
			local moon = glow(c, 1, rgb(190, 160, 255), 0.45, W * 0.24, W * 0.72, H * 0.24)
			rect(c, 2, rgb(240, 232, 255), 0.15, W * 0.075, W * 0.075, W * 0.72, H * 0.24, true)
			local twinkle = stars(c, 40, 1, 0.45)
			local layers = {}
			for i, look in ipairs({ { rgb(125, 70, 230), rgb(40, 15, 110), 0.62 }, { rgb(80, 100, 255), rgb(30, 25, 130), 0.53 },
				{ rgb(50, 150, 255), rgb(20, 40, 140), 0.43 }, { rgb(70, 215, 240), rgb(10, 55, 130), 0.32 } }) do
				layers[i] = surface(c, 2 + i, 32, look[1], look[2], 0.4, function(x, t)
					local dir = i % 2 == 0 and -1 or 1
					return H * (look[3] - 0.08 + 0.06 * sin(x * (4 + i * 1.4) + t * (0.55 + i * 0.22) * dir + i) + 0.022 * sin(x * (13 + i) - t * 1.6 * dir))
				end, rgb(195, 225, 255))
			end
			local glints = {}
			for i = 1, c.count(28) do glints[i] = { f = line(c, 8, rgb(225, 240, 255), 0.4, 2), x = random() * W, y = H * (0.6 + random() * 0.38), p = random() * TAU } end
			return function(_, t)
				twinkle(t)
				local s = W * 0.24 * (1 + 0.05 * sin(t))
				moon.Size = UDim2.fromOffset(s, s)
				for _, layer in ipairs(layers) do layer(t * c.sign) end
				for _, g in ipairs(glints) do
					local v = max(0, sin(t * 2.2 + g.p)) ^ 4
					local x, len = g.x + sin(t * 0.5 + g.p) * 18, (3 + v * 12) * c.scale
					c.join(g.f, x - len, g.y, x + len, g.y, 2)
					g.f.BackgroundTransparency = c.a(1 - v * 0.75)
				end
			end
		end

		build.dust = function(c)
			local W, H = c.W, c.H
			local warm = sky(c, rgb(30, 16, 4), rgb(80, 46, 8), 0.55)
			local bokeh = {}
			for i = 1, c.count(12, 18) do bokeh[i] = { f = glow(c, 1, i % 2 == 0 and rgb(255, 180, 40) or rgb(255, 120, 20), 0.72, (30 + random() * 80) * c.scale), x = random() * W, y = random() * H, p = random() * TAU } end
			local stream = {}
			local n = c.count(100, 160)
			for i = 1, n do
				stream[i] = { f = orb(c, 3, rgb(255, 195 + random(50), 70 + random(60)), 0.1, (1 + random() ^ 2 * 3.5) * c.scale, 3), u = i / n,
					off = (random() - 0.5) * (random() - 0.5), p = random() * TAU, k = 1 + random() * 3 }
			end
			local ribbon = {}
			for i = 1, 30 do ribbon[i] = line(c, 2, rgb(255, 200, 80), 0.75, 3) end
			local glints = {}
			for i = 1, c.count(8, 12) do glints[i] = { f = flare(c, 4, rgb(255, 240, 180), 22 * c.scale), x = random() * W, y = random() * H, p = random() * TAU } end
			return function(_, t)
				for _, b in ipairs(bokeh) do c.move(b.f, b.x + sin(t * 0.17 + b.p) * 38, b.y + cos(t * 0.13 + b.p) * 28) end
				local tm = t * c.sign
				local function curve(u)
					return u * (W + 80) - 40, H * (0.55 + 0.2 * sin(u * 5.5 + tm * 0.35) + 0.08 * sin(u * 13 - tm * 0.5))
				end
				for i, f in ipairs(ribbon) do
					local x1, y1 = curve((i - 1) / 30)
					local x2, y2 = curve(i / 30)
					c.join(f, x1, y1, x2, y2, (2 + 5 * sin(i / 30 * pi)) * c.scale)
					f.BackgroundTransparency = c.a(0.82 + 0.12 * sin(tm * 1.4 + i * 0.4))
				end
				for _, s in ipairs(stream) do
					local x, y = curve((s.u + tm * 0.018) % 1)
					c.move(s.f, x + sin(t * 0.8 + s.p) * 9, y + s.off * H * 1.1 + cos(t + s.p) * 7)
					s.f.BackgroundTransparency = c.a(0.4 + 0.4 * sin(t * s.k + s.p))
				end
				for _, g in ipairs(glints) do g.f(g.x, g.y, max(0, sin(t * 1.3 + g.p)) ^ 6 + 0.02) end
				warm.BackgroundTransparency = c.a(0.57 + 0.05 * sin(t * 0.5))
			end
		end

		build.holo = function(c)
			local W, H = c.W, c.H
			local film = sky(c, rgb(255, 255, 255), rgb(255, 255, 255), 0.65)
			local filmGradient = film:FindFirstChildOfClass("UIGradient")
			local bands = {}
			for i = 1, c.count(8, 12) do
				local f = rect(c, 1, rgb(255, 255, 255), 0.62, (40 + random() * 110) * c.scale, H * 1.7)
				f.Rotation = 24
				bands[i] = { f = f, g = gradient(f, 0, seq(1, 0, 1)), k = 0.6 + random() }
			end
			local scans = {}
			for i = 0, c.count(30, 40) do scans[i + 1] = rect(c, 2, rgb(180, 240, 255), 0.9, W, 1) end
			local prisms = {}
			for i = 1, c.count(9, 14) do
				local s = (22 + random() * 40) * c.scale
				local f = rect(c, 3, rgb(255, 255, 255), 0.86, s, s)
				local stroke = new("UIStroke", { Color = c.col(rgb(255, 255, 255)), Thickness = 1.5, Transparency = c.a(0.25) }, f)
				local core = rect(c, 1, rgb(255, 255, 255), 0.82, 0, 0, nil, nil, false, f)
				core.Size, core.Position = UDim2.fromScale(0.45, 0.45), UDim2.fromScale(0.5, 0.5)
				prisms[i] = { f = f, s = stroke, core = core, size = s, x = random() * W, y = random() * H, p = random() * TAU, k = 0.3 + random() * 0.7 }
			end
			local glitch = rect(c, 4, rgb(120, 255, 240), 1, W, 7)
			local pause, life = 1.5, 0
			return function(dt, t)
				filmGradient.Rotation = (t * 18) % 360
				filmGradient.Color = ColorSequence.new({ ColorSequenceKeypoint.new(0, c.col(hsv((t * 0.05) % 1, 0.75, 1))),
					ColorSequenceKeypoint.new(0.5, c.col(hsv((t * 0.05 + 0.33) % 1, 0.65, 1))), ColorSequenceKeypoint.new(1, c.col(hsv((t * 0.05 + 0.66) % 1, 0.75, 1))) })
				for i, b in ipairs(bands) do
					local h = (i / #bands + t * 0.09) % 1
					b.g.Color = ColorSequence.new({ ColorSequenceKeypoint.new(0, c.col(hsv(h, 0.75, 1))), ColorSequenceKeypoint.new(0.5, c.col(hsv((h + 0.18) % 1, 0.25, 1))),
						ColorSequenceKeypoint.new(1, c.col(hsv((h + 0.4) % 1, 0.75, 1))) })
					c.move(b.f, (i / #bands * (W + 180) + t * 28 * b.k * c.sign) % (W + 180) - 90, H / 2)
				end
				for i, f in ipairs(scans) do c.move(f, W / 2, ((i - 1) / #scans * H + t * 14) % H) end
				for i, p in ipairs(prisms) do
					local color = c.col(hsv((i / #prisms + t * 0.12) % 1, 0.55, 1))
					p.s.Color, p.f.BackgroundColor3, p.core.BackgroundColor3 = color, color, color
					c.move(p.f, p.x + sin(t * p.k * 0.5 + p.p) * 35, p.y + cos(t * p.k * 0.4 + p.p) * 24)
					p.f.Rotation = (45 + t * 24 * p.k) % 360
					local w = p.size * (0.3 + 0.7 * math.abs(cos(t * p.k + p.p)))
					p.f.Size = UDim2.fromOffset(w, p.size)
				end
				pause -= dt
				if pause <= 0 then
					pause, life = 1 + random() * 2.5, 0.25
					c.move(glitch, W / 2, random() * H)
				end
				life -= dt
				glitch.BackgroundTransparency = c.a(life > 0 and 0.55 + random() * 0.3 or 1)
			end
		end

		build.bubbles = function(c)
			local W, H = c.W, c.H
			local lights = {}
			for i = 1, c.count(6, 9) do lights[i] = { f = glow(c, 1, ({ rgb(60, 130, 255), rgb(170, 90, 255), rgb(40, 210, 220) })[i % 3 + 1], 0.72, W * (0.14 + random() * 0.16)), x = random() * W, y = random() * H, p = random() * TAU } end
			local list = {}
			for i = 1, c.count(18, 30) do
				local depth = 0.4 + random() * 0.6
				local s = (22 + 58 * depth * depth) * c.scale
				local f = rect(c, 2 + floor(depth * 4), rgb(255, 255, 255), 0.72, s, s, nil, nil, true)
				gradient(f, 55, seq(0.15, 0.9, 0.35), ColorSequence.new(c.col(rgb(200, 240, 255)), c.col(rgb(190, 130, 255))))
				local rim = new("UIStroke", { Color = c.col(rgb(255, 255, 255)), Transparency = c.a(0.1 + (1 - depth) * 0.4), Thickness = 1.6 }, f)
				local rimGradient = gradient(rim, 0, seq(0, 0.85, 0.15), ColorSequence.new(c.col(rgb(160, 240, 255)), c.col(rgb(255, 160, 230))))
				local shine = rect(c, 1, rgb(255, 255, 255), 0.15, 0, 0, nil, nil, true, f)
				shine.Size, shine.Position, shine.Rotation = UDim2.fromScale(0.28, 0.14), UDim2.fromScale(0.32, 0.24), -38
				local spot = rect(c, 1, rgb(255, 255, 255), 0.35, 0, 0, nil, nil, true, f)
				spot.Size, spot.Position = UDim2.fromScale(0.09, 0.09), UDim2.fromScale(0.72, 0.74)
				list[i] = { f = f, g = rimGradient, s = s, x = random() * W, y = random() * H, v = 8 + 26 * depth, p = random() * TAU }
			end
			return function(dt, t)
				for _, l in ipairs(lights) do c.move(l.f, l.x + sin(t * 0.21 + l.p) * 45, l.y + cos(t * 0.17 + l.p) * 30) end
				local dx, dy = flowDir(c, 0, -1)
				for _, b in ipairs(list) do
					b.x = wrap(b.x + dx * b.v * dt, W, 45)
					b.y = wrap(b.y + dy * b.v * dt, H, 45)
					c.move(b.f, b.x + sin(t * 0.8 + b.p) * 16, b.y)
					local wobble = sin(t * 2.4 + b.p) * 0.045
					b.f.Size = UDim2.fromOffset(b.s * (1 + wobble), b.s * (1 - wobble))
					b.g.Rotation = (t * 28 + b.p * 57) % 360
				end
			end
		end

		build.fluid = function(c)
			local W, H = c.W, c.H
			local base = sky(c, rgb(60, 25, 140), rgb(20, 60, 150), 0.45)
			local baseGradient = base:FindFirstChildOfClass("UIGradient")
			local hues = { 0.74, 0.6, 0.91, 0.49, 0.8, 0.55, 0.96 }
			local blobs = {}
			for i = 1, c.count(8, 12) do
				local s = W * (0.3 + random() * 0.18)
				blobs[i] = { f = glow(c, 1 + i % 3, hsv(hues[(i - 1) % #hues + 1], 0.8, 1), 0.52, s), s = s, h = hues[(i - 1) % #hues + 1],
					a = 0.13 + random() * 0.22, b = 0.11 + random() * 0.24, p = random() * TAU }
			end
			local sheen = rect(c, 5, rgb(255, 255, 255), 0.82, W * 0.3, H * 1.8)
			sheen.Rotation = 30
			gradient(sheen, 0, seq(1, 0, 1))
			return function(_, t)
				local tm = t * c.sign
				baseGradient.Rotation = (tm * 12) % 360
				for _, b in ipairs(blobs) do
					c.move(b.f, W * (0.5 + 0.46 * sin(tm * b.a * 2 + b.p)), H * (0.5 + 0.44 * cos(tm * b.b * 2 + b.p * 1.7)))
					local w, h = b.s * (1 + 0.24 * sin(tm * 0.6 + b.p)), b.s * (1 + 0.24 * cos(tm * 0.5 + b.p))
					b.f.Size = UDim2.fromOffset(w, h)
					tint(b.f, c.col(hsv((b.h + 0.07 * sin(tm * 0.2 + b.p)) % 1, 0.8, 1)))
				end
				c.move(sheen, (tm * 45) % (W * 2) - W * 0.5, H / 2)
			end
		end

		build.hexagon = function(c)
			local W, H = c.W, c.H
			sky(c, rgb(8, 8, 32), rgb(22, 14, 58), 0.5)
			local r = max(30 * c.scale, math.sqrt(W * H / 90), 11)
			local w, h = r * 1.732, r * 1.5
			local cells = {}
			local drawn = {}
			local function edge(x1, y1, x2, y2)
				local key = floor((x1 + x2) / 3 + 0.5) .. ":" .. floor((y1 + y2) / 3 + 0.5)
				if drawn[key] then return drawn[key] end
				local f = line(c, 3, rgb(100, 110, 240), 0.7, 1)
				c.join(f, x1, y1, x2, y2, 1.3)
				drawn[key] = f
				return f
			end
			local corners = {}
			for row = 0, floor(H / h) + 1 do
				for col = 0, floor(W / w) + 1 do
					if #cells >= 100 then break end
					local x, y = col * w + (row % 2) * w / 2, row * h
					for k = 0, 5 do
						local a, b = (k + 0.5) * TAU / 6, (k + 1.5) * TAU / 6
						edge(x + cos(a) * r, y + sin(a) * r, x + cos(b) * r, y + sin(b) * r)
						if random() < 0.05 then table.insert(corners, { x = x + cos(a) * r, y = y + sin(a) * r }) end
					end
					local fill = glow(c, 1, rgb(110, 90, 255), 0.5, r * 1.7, x, y)
					table.insert(cells, { fill = fill, x = x, y = y, d = math.sqrt((x - W / 2) ^ 2 + (y - H / 2) ^ 2), p = random() * TAU, last = -1 })
				end
			end
			local edges = {}
			for _, f in pairs(drawn) do table.insert(edges, { f = f, x = f.Position.X.Offset, y = f.Position.Y.Offset }) end
			local nodes = {}
			for i = 1, min(c.count(14, 20), #corners) do nodes[i] = { f = orb(c, 4, rgb(150, 240, 255), 0.1, 3.5 * c.scale, 3.5), at = corners[random(#corners)], p = random() * TAU } end
			return function(_, t)
				local wave = (t * 130) % (W * 0.85)
				for _, cell in ipairs(cells) do
					local ring = max(0, 1 - math.abs(cell.d - wave) / (r * 1.6))
					local v = floor(min(1, ring + max(0, sin(t * 1.3 * c.sign + cell.p)) ^ 12) * 20) / 20
					if v ~= cell.last then
						cell.last = v
						for _, f in ipairs(cell.fill:GetChildren()) do f.BackgroundTransparency = c.a(1 - v * 0.3) end
						tint(cell.fill, c.col(rgb(110, 70, 255):Lerp(rgb(60, 220, 255), ring)))
					end
				end
				for _, e in ipairs(edges) do
					local ring = max(0, 1 - math.abs(math.sqrt((e.x - W / 2) ^ 2 + (e.y - H / 2) ^ 2) - wave) / (r * 2))
					e.f.BackgroundTransparency = c.a(0.74 - ring * 0.65)
				end
				for _, n in ipairs(nodes) do
					local v = 0.5 + 0.5 * sin(t * 2.5 + n.p)
					c.move(n.f, n.at.x, n.at.y)
					n.f.BackgroundTransparency = c.a(1 - v * 0.9)
				end
			end
		end

		build.blackhole = function(c)
			local W, H = c.W, c.H
			local cx, cy, R = W / 2, H / 2, min(W * 0.62, H) * 0.19
			sky(c, rgb(3, 2, 12), rgb(12, 4, 20), 0.2)
			local halo = glow(c, 2, rgb(255, 110, 30), 0.62, R * 4.6, cx, cy)
			local field = {}
			for i = 1, c.count(55, 90) do
				local f = line(c, 1, i % 4 == 0 and rgb(170, 195, 255) or rgb(255, 255, 255), 0.4, 1.3)
				gradient(f, 0, tail())
				field[i] = { f = f, a = random() * TAU, d = random() }
			end
			local ringList = {}
			for i, look in ipairs({ { 2.3, 6, 0.8, rgb(255, 90, 20) }, { 2.12, 4, 0.45, rgb(255, 170, 60) }, { 2.04, 2, 0.05, rgb(255, 245, 215) } }) do
				local f = rect(c, 4, rgb(0, 0, 0), 1, R * look[1], R * look[1], cx, cy, true)
				local stroke = new("UIStroke", { Color = c.col(look[4]), Thickness = look[2] * c.scale, Transparency = c.a(look[3]) }, f)
				ringList[i] = gradient(stroke, 0, seq(0, 0.65, 0))
			end
			rect(c, 5, rgb(0, 0, 0), 0, R * 2, R * 2, cx, cy, true)
			local disc = {}
			for i = 1, c.count(140, 200) do
				local r = 1.35 + random() ^ 1.6 * 2.1
				local heat = clamp((r - 1.35) / 2, 0, 1)
				local f = line(c, 3, rgb(255, 245, 220):Lerp(rgb(255, 80, 10), heat), 0.15, 2)
				gradient(f, 0, tail())
				disc[i] = { f = f, r = r, a = random() * TAU, w = (1 + random() * 2.4) * c.scale }
			end
			local jets = {}
			for i, dir in ipairs({ -1, 1 }) do
				local f = rect(c, 2, rgb(150, 190, 255), 0.55, 7 * c.scale, H * 0.42, cx, cy + dir * H * 0.25, true)
				gradient(f, dir * 90, NumberSequence.new(0, 1))
				jets[i] = f
			end
			local tilt = -0.2
			local ct, st = cos(tilt), sin(tilt)
			return function(dt, t)
				for _, s in ipairs(field) do
					s.d -= dt * (0.03 + 0.07 * (1 - s.d))
					if s.d < 0.02 then s.d, s.a = 1, random() * TAU end
					s.a += dt * c.sign * 0.05 / (s.d + 0.1)
					local far = R * 1.1 + s.d * W * 0.55
					local tailLen = 1.5 + (1 - s.d) ^ 3 * 30
					local a2 = s.a - c.sign * min(tailLen / far, 0.35)
					c.join(s.f, cx + cos(a2) * (far + tailLen * 0.3), cy + sin(a2) * (far + tailLen * 0.3), cx + cos(s.a) * far, cy + sin(s.a) * far, 1.3)
					s.f.BackgroundTransparency = c.a(clamp(s.d * 0.6, 0, 0.8))
				end
				for _, p in ipairs(disc) do
					p.a += dt * c.sign * 2.2 / p.r ^ 1.5
					local function at(a)
						local x, y = cos(a) * R * p.r, sin(a) * R * p.r * 0.3
						return cx + x * ct - y * st, cy + x * st + y * ct
					end
					local x1, y1 = at(p.a - c.sign * 0.24)
					local x2, y2 = at(p.a)
					c.join(p.f, x1, y1, x2, y2, p.w)
					local front = sin(p.a) > 0
					p.f.ZIndex = front and 7 or 3
					p.f.BackgroundTransparency = c.a(clamp(0.3 + cos(p.a) * 0.28 + (p.r - 1.35) * 0.14, 0, 0.9))
				end
				for i, g in ipairs(ringList) do g.Rotation = (t * (50 + i * 35) * c.sign) % 360 end
				for i, j in ipairs(jets) do j.BackgroundTransparency = c.a(0.55 + 0.2 * sin(t * 4 + i * 2)) end
				local s = R * 4.6 * (1 + 0.05 * sin(t * 1.7))
				halo.Size = UDim2.fromOffset(s, s * 0.82)
			end
		end
	end

	-- общий слой глубины: свечение и три плана частиц в стиле каждого фона
	local DEPTH = { -- r, g, b, vx, vy, мерцание
		galaxy = { 190, 200, 255, 3, 1, 1 }, fire = { 255, 150, 50, 4, -34, 0.6 }, water = { 150, 230, 255, 5, -18, 0.5 },
		matrix = { 90, 255, 150, 0, 40, 0.8 }, neon = { 160, 120, 255, 10, -8, 0.7 }, aurora = { 130, 255, 200, 8, 2, 0.8 },
		lava = { 255, 120, 30, 3, -28, 0.5 }, grid = { 255, 90, 220, 0, -12, 0.8 }, smoke = { 180, 170, 220, 7, -14, 0.3 },
		geometry = { 130, 210, 255, 6, -9, 0.7 }, snow = { 235, 245, 255, 9, 26, 0.3 }, petals = { 255, 180, 210, 18, 20, 0.4 },
		lightning = { 160, 180, 255, 14, 45, 0.8 }, waves = { 170, 190, 255, 12, -4, 0.8 }, dust = { 255, 205, 90, 11, -5, 1 },
		holo = { 190, 255, 240, 8, -8, 1 }, bubbles = { 170, 220, 255, 3, -20, 0.5 }, fluid = { 210, 160, 255, 7, -6, 0.6 },
		hexagon = { 110, 180, 255, 6, -6, 0.8 }, blackhole = { 255, 190, 120, -5, 2, 0.9 }, magic = { 205, 140, 255, 4, -24, 1 },
		blood = { 210, 30, 40, 0, 30, 0.2 }, pulsar = { 150, 200, 255, 2, 2, 1 }, fireflies = { 215, 255, 120, 6, -4, 1 },
		meteors = { 255, 215, 170, -24, 15, 0.9 },
	}
	local function depth(c, id)
		local d = DEPTH[id]
		local color = rgb(d[1], d[2], d[3])
		local glows = {}
		for i = 1, c.layersCount - 1 do
			glows[i] = { f = c.blob(color, 0.94, c.W * 0.16), x = random() * c.W, y = random() * c.H, p = random() * TAU }
		end
		local planes = {}
		for plane, look in ipairs({ { 26, 1.5, 0.45, 0.5 }, { 14, 3, 1, 0.35 }, { 5, 8, 1.8, 0.72 } }) do
			planes[plane] = field(c, { n = look[1], min = look[2], max = look[2] * 1.7, vx = d[4] * look[3], vy = d[5] * look[3],
				sway = 4 + plane * 5, twinkle = d[6], make = function(s)
					local f = c.dot(color, look[4], s)
					if plane == 3 then f.ZIndex += 9 end
					return f
				end })
		end
		return function(dt, t)
			for _, g in ipairs(glows) do
				c.move(g.f, g.x + sin(t * 0.13 + g.p) * c.W * 0.14, g.y + cos(t * 0.11 + g.p) * c.H * 0.12)
			end
			for _, plane in ipairs(planes) do plane(dt, t) end
		end
	end

	local slow, fast, factor, average = 0, 0, 1, 1 / 60
	local version = 0
	function FX.changed()
		version += 1
		FX.dirtySave = os.clock()
	end
	function FX.monitor(dt)
		average += (dt - average) * 0.05
		if FX.dirtySave and os.clock() - FX.dirtySave > 1 then FX.save() end
		local mode = FX.state.perf
		local wanted = factor
		if mode == "ON" then wanted = 0.5
		elseif mode == "OFF" then wanted = 1
		else
			slow = average > 1 / 35 and slow + dt or 0
			fast = average < 1 / 50 and fast + dt or 0
			if slow > 3 then wanted = 0.5 elseif fast > 10 then wanted = 1 end
		end
		if wanted ~= factor then factor, slow, fast = wanted, 0, 0 version += 1 end
	end

	function FX.new(parent, name, W, H, zindex, preview)
		local layer = new("CanvasGroup", { Name = name, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1,
			ClipsDescendants = true, ZIndex = zindex }, parent)
		local self = { layer = layer }
		local parts, seen, waited, passed = {}, nil, 1, 0
		local shown = nil
		function self.clear()
			for _, part in ipairs(parts) do part.folder:Destroy() end
			parts, seen = {}, nil
		end
		local function rebuild()
			self.clear()
			seen = version
			local state = FX.state
			local slots = preview and { { id = preview, power = 100 } } or state.slots
			if not preview and not state.enabled then shown = nil return end
			local ids = {}
			for _, slot in ipairs(slots) do table.insert(ids, slot.id) end
			local signature = table.concat(ids, ",")
			if signature ~= shown then
				shown = signature
				if state.anim and not preview then
					layer.GroupTransparency = 1
					TweenService:Create(layer, TweenInfo.new(0.7, Enum.EasingStyle.Sine), { GroupTransparency = 0 }):Play()
				else
					layer.GroupTransparency = 0
				end
			end
			for _, slot in ipairs(slots) do
				local o = state.fx[slot.id] or FX.defaults()
				if preview then o = table.clone(o) o.amount, o.quality = 35, "LOW" end
				local folder = new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ZIndex = zindex }, layer)
				local c = context(folder, W, H, o, preview and 1 or factor * (UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled and 0.7 or 1), slot.power / 100)
				c.layer = folder
				local ok, update = pcall(build[slot.id], c)
				if ok and not preview and #parts == 0 then
					local fine, extra = pcall(depth, c, slot.id)
					if fine then update = both(update, extra) else warn("[BALKON] depth: " .. tostring(extra)) end
				end
				if ok then
					local part = { folder = folder, update = update, options = o, time = random() * 10 }
					table.insert(parts, part)
					pcall(update, 0.05, part.time)
				else
					folder:Destroy()
					warn("[BALKON] background " .. slot.id .. ": " .. tostring(update))
				end
			end
		end
		function self.set()
			if seen ~= version then rebuild() end
		end
		function self.step(dt)
			waited += dt
			if seen ~= version and waited > 0.15 then waited = 0 rebuild() end
			if not FX.state.anim or #parts == 0 then return end
			passed += dt
			local o = parts[1].options
			local rate = preview and 15 or (factor < 1 and 30 or 30 + o.smooth * 0.6)
			if passed < 1 / rate - 0.002 then return end
			local elapsed = min(passed, 0.1)
			passed = 0
			for _, part in ipairs(parts) do
				local step = elapsed * part.options.speed / 100
				part.time += step
				if step > 0 then part.update(step, part.time) end
			end
		end
		return self
	end
	function FX.tint() end

	function FX.save()
		FX.dirtySave = nil
		if writefile then pcall(writefile, FILE, HttpService:JSONEncode(FX.state)) end
	end
	Look.saveFX = function() if FX.dirtySave then FX.save() end end
	function FX.load(oldEffect)
		local data
		pcall(function()
			if isfile and isfile(FILE) then data = HttpService:JSONDecode(readfile(FILE)) end
		end)
		if not data then
			local id = oldEffect == "sakura" and "petals" or oldEffect
			data = { enabled = oldEffect ~= "none", slots = { { id = id, power = 100 } } }
		end
		FX.state = FX.sanitize(data)
		version += 1
	end
	FX.state = FX.sanitize()
end
do
	local FILE = "balkon_settings.json"
	local rgb = Color3.fromRGB
	local defaults = { theme = "Neon", alpha = 0, text = 1, round = 6, effect = "fire", speed = 1, density = 1, bright = 1, anim = true,
		lock = false, toast = true, pad = 1, scale = 0, lang = "en",
		winSpeed = 1, winGlow = 1, winSpin = 2, winSparks = 24 }
	local cfg = table.clone(defaults)
	pcall(function()
		if isfile and isfile(FILE) then
			local data = HttpService:JSONDecode(readfile(FILE))
			for k, v in pairs(data) do
				if type(v) == type(defaults[k]) then cfg[k] = v end
			end
			if data.fire == false and not data.effect then cfg.effect = "none" end
		end
	end)
	local baseText, baseAlpha = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
	local function style(o)
		if o:FindFirstAncestor("FX") or o:FindFirstAncestor("FXPreview") then return end
		if o:IsA("TextLabel") or o:IsA("TextButton") or o:IsA("TextBox") then
			baseText[o] = baseText[o] or o.TextSize
			o.TextSize = math.floor(baseText[o] * cfg.text + 0.5)
		end
		if o:IsA("UICorner") and o.CornerRadius.Scale == 0 then
			o.CornerRadius = UDim.new(0, cfg.round)
		end
		if (o:IsA("Frame") or o:IsA("ScrollingFrame")) and (o == Main or o.Parent == Main or o.Parent == Right) then
			baseAlpha[o] = baseAlpha[o] or o.BackgroundTransparency
			if baseAlpha[o] < 1 then
				o.BackgroundTransparency = baseAlpha[o] + (1 - baseAlpha[o]) * cfg.alpha / 100
			end
		end
	end
	local FILE_THEMES = "balkon_themes.json"
	local ROLES = { "bg", "panel", "panel2", "dark", "input", "stroke", "track", "purple", "blue", "soft", "deep",
		"violet", "ok", "danger", "white", "muted", "green", "glow1", "glow2", "glow3" }
	local TITLES = { bg = "Background", panel = "Panels", panel2 = "Buttons", dark = "Dark panels", input = "Input fields",
		stroke = "Borders", track = "Slider tracks", purple = "Accent", blue = "Second accent", soft = "Soft buttons",
		deep = "Deep buttons", violet = "Paint button", ok = "Build button", danger = "Danger buttons", white = "Text",
		muted = "Muted text", green = "Status", glow1 = "Glow back", glow2 = "Glow middle", glow3 = "Glow front" }
	local presets = {
		{ "Crimson", rgb(120,10,45), rgb(205,30,75), rgb(160,40,110), rgb(255,90,120) },
		{ "Mints", rgb(20,110,100), rgb(20,160,130), rgb(30,140,170), rgb(140,255,210) },
		{ "Galaxy", rgb(50,30,120), rgb(110,70,220), rgb(50,80,200), rgb(170,150,255) },
		{ "Fire", rgb(130,45,0), rgb(225,90,10), rgb(200,40,20), rgb(255,180,40) },
		{ "Water", rgb(0,50,120), rgb(20,110,220), rgb(20,160,210), rgb(120,210,255) },
		{ "Blood", rgb(70,0,5), rgb(150,0,15), rgb(100,10,30), rgb(230,30,30) },
		{ "Ocean", rgb(0,70,95), rgb(0,140,165), rgb(20,95,180), rgb(70,230,220) },
		{ "Neon", rgb(65,60,120), rgb(130,75,255), rgb(45,130,255), rgb(200,120,255) },
		{ "Cyberpunk", rgb(90,20,120), rgb(230,30,160), rgb(120,50,230), rgb(0,240,255) },
		{ "Aurora", rgb(10,80,90), rgb(30,160,130), rgb(110,80,200), rgb(120,255,170) },
		{ "Sunset", rgb(120,50,70), rgb(230,100,60), rgb(210,60,130), rgb(255,180,110) },
		{ "Midnight", rgb(20,25,60), rgb(55,70,150), rgb(40,55,110), rgb(100,130,220) },
		{ "Emerald", rgb(0,85,50), rgb(0,160,90), rgb(20,120,100), rgb(90,255,160) },
		{ "Amethyst", rgb(80,30,110), rgb(150,70,200), rgb(110,60,170), rgb(220,150,255) },
		{ "Toxic", rgb(50,90,0), rgb(80,160,0), rgb(120,140,0), rgb(170,255,0) },
		{ "Arctic", rgb(90,140,175), rgb(60,145,200), rgb(100,160,190), rgb(225,250,255) },
		{ "Solar", rgb(125,95,0), rgb(190,145,0), rgb(200,110,0), rgb(255,225,70) },
		{ "Shadow", rgb(14,14,16), rgb(55,55,62), rgb(42,42,50), rgb(90,90,105) },
		{ "Rose", rgb(130,55,85), rgb(210,90,140), rgb(180,100,170), rgb(255,180,205) },
		{ "Plasma", rgb(70,10,150), rgb(160,40,255), rgb(20,90,255), rgb(0,200,255) },
		{ "Lava", rgb(105,15,0), rgb(215,50,0), rgb(230,110,0), rgb(255,80,0) },
		{ "Diamond", rgb(75,100,130), rgb(100,140,180), rgb(120,130,170), rgb(200,235,255) },
		{ "Forest", rgb(40,80,35), rgb(70,130,55), rgb(120,100,50), rgb(160,210,90) },
		{ "Holographic", rgb(80,70,130), rgb(150,90,220), rgb(0,150,190), rgb(255,140,210) },
	}
	local animated = { Aurora = 0.35, Holographic = 1 }
	local black, white = Color3.new(0, 0, 0), Color3.new(1, 1, 1)

	local function build(p)
		local base, accent, second, glow = p[2], p[3], p[4], p[5]
		local function shade(t) return black:Lerp(base, t) end
		return {
			bg = shade(0.09), panel = shade(0.17), panel2 = shade(0.27), dark = shade(0.13), input = shade(0.31),
			stroke = shade(0.75), track = shade(0.4), purple = accent, blue = second,
			soft = second:Lerp(black, 0.3), deep = second:Lerp(black, 0.55), violet = accent:Lerp(black, 0.35),
			ok = rgb(30, 115, 80):Lerp(accent, 0.2), danger = rgb(130, 35, 60):Lerp(accent, 0.15),
			white = white:Lerp(accent, 0.08), muted = rgb(145, 145, 160):Lerp(glow, 0.2),
			green = glow:Lerp(white, 0.25), glow1 = accent:Lerp(black, 0.3), glow2 = accent, glow3 = glow,
		}
	end

	local store = { custom = {}, fav = {} }
	pcall(function()
		if isfile and isfile(FILE_THEMES) then
			local data = HttpService:JSONDecode(readfile(FILE_THEMES))
			if type(data.custom) == "table" then store.custom = data.custom end
			if type(data.fav) == "table" then store.fav = data.fav end
		end
	end)
	local function saveThemes()
		if writefile then pcall(writefile, FILE_THEMES, HttpService:JSONEncode(store)) end
	end

	local function paletteOf(name)
		local own = store.custom[name]
		if own then
			local palette = build(presets[8])
			for _, role in ipairs(ROLES) do
				pcall(function() palette[role] = Color3.fromHex(own[role]) end)
			end
			return palette
		end
		for _, p in ipairs(presets) do
			if p[1] == name then return build(p) end
		end
		return nil
	end

	local function names()
		local list, own = {}, {}
		for _, p in ipairs(presets) do table.insert(list, p[1]) end
		for name in pairs(store.custom) do table.insert(own, name) end
		table.sort(own)
		for _, name in ipairs(own) do table.insert(list, name) end
		local order = {}
		for i, name in ipairs(list) do order[name] = i end
		table.sort(list, function(a, b)
			local fa, fb = store.fav[a] == true, store.fav[b] == true
			if fa ~= fb then return fa end
			return order[a] < order[b]
		end)
		return list
	end

	local function unique(palette)
		local used, out = {}, {}
		for _, role in ipairs(ROLES) do
			local c = palette[role]
			while used[c:ToHex()] do
				local r, g, b = math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5)
				c = rgb(r, g, b < 255 and b + 1 or b - 7)
			end
			used[c:ToHex()] = true
			out[role] = c
		end
		return out
	end

	local current = {}
	for _, role in ipairs(ROLES) do current[role] = Neon[role] or Neon.purple end
	current = unique(current)
	local running = {}

	local glowStroke = new("UIStroke", { Thickness = 2, Color = white, Transparency = 0.2 }, Main)
	local glowGradient = new("UIGradient", {}, glowStroke)
	local line = new("Frame", { Position = UDim2.new(0, 8, 1, -3), Size = UDim2.new(1, -16, 0, 2),
		BorderSizePixel = 0, BackgroundColor3 = white }, Header)
	local lineGradient = new("UIGradient", {}, line)
	local headerGradient = new("UIGradient", { Rotation = 15 }, Header)

	local function fixed(o)
		return o:FindFirstAncestor("Cards") ~= nil or o:FindFirstAncestor("FX") ~= nil or o:FindFirstAncestor("FXPreview") ~= nil or o == line or o == glowStroke
	end

	local function shadeButton(o)
		if not o:IsA("TextButton") or fixed(o) then return end
		local shade = o:FindFirstChild("Shade")
		if not shade then
			if o:FindFirstChildOfClass("UIGradient") then return end
			shade = new("UIGradient", { Name = "Shade", Rotation = 90 }, o)
		end
		shade.Color = ColorSequence.new(white, white:Lerp(current.purple, 0.3))
	end

	local mainFX = FX.new(Main, "FX", 760, 520, 0)
	local previewFX

	local function decorate(shift)
		local function turn(c)
			local h, sat, v = c:ToHSV()
			return Color3.fromHSV((h + shift) % 1, sat, v)
		end
		local flow = ColorSequence.new({
			ColorSequenceKeypoint.new(0, turn(current.glow2)),
			ColorSequenceKeypoint.new(0.5, turn(current.glow3)),
			ColorSequenceKeypoint.new(1, turn(current.blue)),
		})
		glowGradient.Color, lineGradient.Color = flow, flow
		headerGradient.Color = ColorSequence.new(white, white:Lerp(turn(current.glow3), 0.45))
		FX.glow = { current.glow1, current.glow2, current.glow3 }
		FX.tint(mainFX.layer, turn)
		if previewFX then FX.tint(previewFX.layer, turn) end
	end

	local function setPalette(palette, smooth)
		for _, item in ipairs(running) do
			item[4]:Cancel()
			pcall(function() item[1][item[2]] = item[3] end)
		end
		table.clear(running)
		local target, map = unique(palette), {}
		for _, role in ipairs(ROLES) do
			map[current[role]:ToHex()] = target[role]
			if Neon[role] then Neon[role] = target[role] end
		end
		current = target
		for _, o in ipairs(ScreenGui:GetDescendants()) do
			if not fixed(o) and not o:GetAttribute("Glow") then
				local props = {}
				if o:IsA("UIStroke") then
					props = { "Color" }
				elseif o:IsA("GuiObject") then
					props = { "BackgroundColor3" }
					if o:IsA("TextLabel") or o:IsA("TextButton") or o:IsA("TextBox") then table.insert(props, "TextColor3") end
					if o:IsA("TextBox") then table.insert(props, "PlaceholderColor3") end
				end
				for _, prop in ipairs(props) do
					local value = map[o[prop]:ToHex()]
					if value and value ~= o[prop] then
						if smooth and cfg.anim then
							local tween = TweenService:Create(o, TweenInfo.new(0.4), { [prop] = value })
							table.insert(running, { o, prop, value, tween })
							tween:Play()
						else
							o[prop] = value
						end
					end
				end
				shadeButton(o)
			end
		end
		decorate(0)
	end

	local passed, phase = 0, 0
	connect(RunService.Heartbeat, function(dt)
		passed += dt
		local speed = animated[cfg.theme]
		if passed < 1 / 30 or not speed or not cfg.anim or not Main.Visible then return end
		phase += passed * speed * 0.12
		passed = 0
		glowGradient.Rotation = (phase * 360) % 360
		decorate(speed >= 1 and phase % 1 or math.sin(phase * 6) * 0.08)
	end)

	local function overlay(z)
		local f = frame(Main, UDim2.fromOffset(8, 54), UDim2.new(1, -16, 1, -62), Neon.bg)
		f.Visible, f.ZIndex, f.Active = false, z, true
		return f
	end
	local gallery, editor = overlay(2100), overlay(2200)

	local search = input(gallery, UDim2.fromOffset(8, 8), UDim2.fromOffset(200, 26), "", "Search theme...")
	local favOnly = false
	local cards = new("ScrollingFrame", { Name = "Cards", Position = UDim2.fromOffset(8, 42), Size = UDim2.new(1, -16, 1, -50),
		BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 4, CanvasSize = UDim2.new() }, gallery)
	local grid = new("UIGridLayout", { CellSize = UDim2.fromOffset(174, 92), CellPadding = UDim2.fromOffset(6, 6),
		SortOrder = Enum.SortOrder.LayoutOrder }, cards)
	connect(grid:GetPropertyChangedSignal("AbsoluteContentSize"), function()
		cards.CanvasSize = UDim2.fromOffset(0, grid.AbsoluteContentSize.Y / math.max(uiScale.Scale, 0.1) + 8)
	end)

	local refresh, openEditor

	local function choose(name)
		local palette = paletteOf(name)
		if not palette then name, palette = "Neon", paletteOf("Neon") end
		cfg.theme = name
		setPalette(palette, true)
		refreshModes()
		if writefile then pcall(writefile, FILE, HttpService:JSONEncode(cfg)) end
		refresh()
	end

	refresh = function()
		for _, c in ipairs(cards:GetChildren()) do
			if c:IsA("TextButton") then c:Destroy() end
		end
		local query = search.Text:lower()
		for index, name in ipairs(names()) do
			if name:lower():find(query, 1, true) and (not favOnly or store.fav[name]) then
				local p = paletteOf(name)
				local card = button(cards, "", UDim2.new(), UDim2.new(), p.bg, function() choose(name) end)
				card.LayoutOrder = index
				new("UIStroke", { Color = name == cfg.theme and p.glow3 or p.stroke, Thickness = name == cfg.theme and 3 or 1,
					ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, card)
				local sample = frame(card, UDim2.fromOffset(6, 24), UDim2.fromOffset(162, 36), p.panel)
				sample.Active = false
				for k, role in ipairs({ "purple", "blue", "panel2", "glow3", "ok", "danger" }) do
					local dot = frame(sample, UDim2.fromOffset(6 + (k - 1) * 26, 8), UDim2.fromOffset(20, 20), p[role])
					dot.Active = false
				end
				local title = label(card, name, UDim2.fromOffset(8, 4), UDim2.fromOffset(136, 18), 11, p.white)
				title.TextTruncate = Enum.TextTruncate.AtEnd
				button(card, store.fav[name] and "★" or "☆", UDim2.fromOffset(148, 2), UDim2.fromOffset(22, 20), p.panel2, function()
					store.fav[name] = not store.fav[name] or nil
					saveThemes()
					refresh()
				end).TextColor3 = p.glow3
				button(card, "EDIT", UDim2.fromOffset(6, 66), UDim2.fromOffset(78, 20), p.purple, function()
					openEditor(name)
				end).TextColor3 = p.white
				if store.custom[name] then
					local armed = false
					local remove
					remove = button(card, "DELETE", UDim2.fromOffset(90, 66), UDim2.fromOffset(78, 20), p.danger, function()
						if not armed then
							armed, remove.Text = true, "CONFIRM?"
							return
						end
						store.custom[name], store.fav[name] = nil, nil
						saveThemes()
						if cfg.theme == name then choose("Neon") else refresh() end
					end)
					remove.TextColor3 = p.white
				end
			end
		end
	end
	search:GetPropertyChangedSignal("Text"):Connect(function() refresh() end)

	local function top(text, x, w, color, action)
		return button(gallery, text, UDim2.fromOffset(x, 8), UDim2.fromOffset(w, 26), color, action)
	end
	local favButton
	favButton = top("★ FAVORITES", 214, 100, nil, function()
		favOnly = not favOnly
		favButton.Text = favOnly and "SHOW ALL" or "★ FAVORITES"
		refresh()
	end)
	top("RANDOM THEME", 320, 108, Neon.blue, function()
		local list = names()
		local at = table.find(list, cfg.theme) or 1
		choose(list[(at - 1 + math.random(1, #list - 1)) % #list + 1])
	end)
	top("RESET THEME", 434, 100, Neon.danger, function() choose("Neon") end)
	top("+ CREATE", 540, 90, Neon.ok, function() openEditor(cfg.theme, true) end)
	top("CLOSE", 636, 90, nil, function() gallery.Visible = false end)

	local draft, draftName, role, before = nil, nil, "purple", nil
	label(editor, "THEME EDITOR", UDim2.fromOffset(12, 8), UDim2.fromOffset(200, 22), 14)
	local roleList = scroller(editor, UDim2.fromOffset(8, 36), UDim2.new(0, 280, 1, -44))
	local nameBox = input(editor, UDim2.fromOffset(300, 36), UDim2.fromOffset(300, 28), "", "Theme name")
	local roleLabel = label(editor, "", UDim2.fromOffset(300, 74), UDim2.fromOffset(300, 20), 12)
	local swatch = frame(editor, UDim2.fromOffset(300, 98), UDim2.fromOffset(90, 30), Color3.new(1, 0, 1))
	swatch:SetAttribute("Glow", 0)
	local hexBox = input(editor, UDim2.fromOffset(398, 98), UDim2.fromOffset(202, 30), "", "#RRGGBB")
	local sliders, roleButtons = {}, {}

	local function show()
		local c = draft[role]
		roleLabel.Text = TITLES[role]
		swatch.BackgroundColor3 = c
		hexBox.Text = "#" .. c:ToHex():upper()
		sliders[1].set(c.R * 255)
		sliders[2].set(c.G * 255)
		sliders[3].set(c.B * 255)
		for key, b in pairs(roleButtons) do
			b.Text = (key == role and "▶  " or "") .. TITLES[key] .. "   #" .. draft[key]:ToHex():upper()
		end
	end

	local pending = false
	local function change(color)
		draft[role] = color
		show()
		if pending then return end
		pending = true
		task.delay(0.1, function()
			pending = false
			if editor.Visible then
				setPalette(draft, false)
				refreshModes()
				show()
			end
		end)
	end

	local sliderPanel = frame(editor, UDim2.fromOffset(300, 138), UDim2.fromOffset(300, 66), Neon.dark)
	for i, channel in ipairs({ "R", "G", "B" }) do
		sliders[i] = slider(sliderPanel, channel, 8 + (i - 1) * 18, 0, 255, 0, function()
			change(rgb(sliders[1].get(), sliders[2].get(), sliders[3].get()))
		end)
	end
	hexBox.FocusLost:Connect(function()
		local ok, color = pcall(Color3.fromHex, hexBox.Text)
		if ok then change(color) else show() end
	end)

	for i, key in ipairs(ROLES) do
		roleButtons[key] = button(roleList, key, UDim2.new(), UDim2.new(1, -6, 0, 24), nil, function()
			role = key
			show()
		end)
		roleButtons[key].LayoutOrder = i
	end

	openEditor = function(name, create)
		local source = paletteOf(name) or paletteOf("Neon")
		draft = table.clone(source)
		before = cfg.theme
		if store.custom[name] and not create then
			draftName = name
		else
			local n = 1
			while store.custom["Custom " .. n] do n += 1 end
			draftName = "Custom " .. n
		end
		nameBox.Text = draftName
		gallery.Visible, editor.Visible = false, true
		setPalette(draft, true)
		show()
	end

	button(editor, "SAVE THEME", UDim2.fromOffset(300, 214), UDim2.fromOffset(146, 34), Neon.ok, function()
		local name = nameBox.Text:gsub("^%s+", ""):gsub("%s+$", "")
		if name == "" then name = draftName end
		for _, p in ipairs(presets) do
			if p[1]:lower() == name:lower() then name = name .. " (my)" end
		end
		local saved = {}
		for _, key in ipairs(ROLES) do saved[key] = draft[key]:ToHex() end
		if store.custom[draftName] and name ~= draftName then
			store.fav[name], store.fav[draftName] = store.fav[draftName], nil
			store.custom[draftName] = nil
		end
		store.custom[name] = saved
		saveThemes()
		editor.Visible, gallery.Visible = false, true
		choose(name)
	end)
	button(editor, "CANCEL", UDim2.fromOffset(454, 214), UDim2.fromOffset(146, 34), Neon.danger, function()
		editor.Visible, gallery.Visible = false, true
		choose(before)
	end)

	local effects = overlay(2050)
	local showEffects
	do
		FX.load(cfg.effect)
		local function make()
			label(effects, "BACKGROUND", UDim2.fromOffset(10, 6), UDim2.fromOffset(110, 26), 13)
			local search = input(effects, UDim2.fromOffset(122, 8), UDim2.fromOffset(150, 24), "", "Search...")
			local favOnly, edit, editing = false, 1, false
			local state = FX.state
			local cards, sliders, controls = {}, {}, {}
			local function options()
				local id = state.slots[edit].id
				state.fx[id] = state.fx[id] or FX.defaults()
				return state.fx[id]
			end
			local function refresh()
				state = FX.state
				edit = math.min(edit, #state.slots)
				local text = search.Text:lower()
				for i, card in ipairs(cards) do
					local active = false
					for _, slot in ipairs(state.slots) do
						if state.enabled and slot.id == card.id then active = true end
					end
					card.frame.Visible = card.name:lower():find(text, 1, true) ~= nil and (not favOnly or state.fav[card.id] == true)
					card.frame.LayoutOrder = (state.fav[card.id] and 0 or 100) + i
					card.stroke.Color = active and Neon.purple or Neon.stroke
					card.stroke.Thickness = active and 2 or 1
					card.select.Text = active and "SELECTED" or "SELECT"
					card.select.BackgroundColor3 = active and Neon.purple or Neon.panel2
					card.star.Text = state.fav[card.id] and "★" or "☆"
				end
				editing = true
				local o = options()
				for key, s in pairs(sliders) do s.set(key == "power" and state.slots[edit].power or o[key]) end
				editing = false
				for _, update in ipairs(controls) do update() end
			end
			local function commit()
				FX.changed()
				refresh()
			end
			local function top(text, x, w, color, fn)
				return button(effects, text, UDim2.fromOffset(x, 8), UDim2.fromOffset(w, 24), color, fn)
			end
			top("★ FAVORITES", 278, 92, nil, function() favOnly = not favOnly refresh() end)
			top("RANDOM BACKGROUND", 376, 130, Neon.blue, function()
				state.slots[edit].id = FX.list[math.random(#FX.list)][1]
				state.enabled = true
				commit()
			end)
			top("DISABLE BACKGROUND", 512, 130, Neon.danger, function() state.enabled = false commit() end)
			top("CLOSE", 648, 88, nil, function() effects.Visible = false end)

			local gridFrame = new("ScrollingFrame", { Name = "Cards", Position = UDim2.fromOffset(8, 40), Size = UDim2.new(0, 396, 1, -48),
				BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 3, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y }, effects)
			new("UIGridLayout", { CellSize = UDim2.fromOffset(126, 112), CellPadding = UDim2.fromOffset(5, 5), SortOrder = Enum.SortOrder.LayoutOrder }, gridFrame)
			for i, item in ipairs(FX.list) do
				local f = new("Frame", { BackgroundColor3 = Neon.dark, BorderSizePixel = 0 }, gridFrame)
				corner(f, 8)
				local view = new("Frame", { Position = UDim2.fromOffset(4, 4), Size = UDim2.new(1, -8, 0, 62),
					BackgroundColor3 = Color3.fromRGB(5, 5, 12), BorderSizePixel = 0, ClipsDescendants = true }, f)
				corner(view, 6)
				label(f, item[3] .. "  " .. item[2], UDim2.fromOffset(6, 68), UDim2.new(1, -10, 0, 16), 9)
				local card = { frame = f, view = view, id = item[1], name = item[2], stroke = new("UIStroke", { Color = Neon.stroke }, f) }
				card.select = button(f, "SELECT", UDim2.fromOffset(5, 87), UDim2.new(1, -36, 0, 20), nil, function()
					state.slots[edit].id = card.id
					state.enabled = true
					commit()
				end)
				card.star = button(f, "☆", UDim2.new(1, -27, 0, 87), UDim2.fromOffset(22, 20), nil, function()
					state.fav[card.id] = not state.fav[card.id] or nil
					commit()
				end)
				card.star.TextSize = 13
				cards[i] = card
			end

			local side = new("ScrollingFrame", { Position = UDim2.fromOffset(410, 40), Size = UDim2.new(1, -418, 1, -48),
				BackgroundColor3 = Neon.panel, BorderSizePixel = 0, ScrollBarThickness = 3, CanvasSize = UDim2.fromOffset(0, 690) }, effects)
			corner(side, 8)
			local stage = new("Frame", { Position = UDim2.fromOffset(8, 8), Size = UDim2.new(1, -16, 0, 110),
				BackgroundColor3 = Color3.fromRGB(5, 5, 12), BorderSizePixel = 0, ClipsDescendants = true }, side)
			corner(stage, 6)
			local big = FX.new(stage, "FXPreview", 310, 110, 1)
			local function wide(y, fn, text)
				local b = button(side, "", UDim2.fromOffset(8, y), UDim2.new(1, -16, 0, 22), nil, function() fn() commit() end)
				table.insert(controls, function() b.Text = text() end)
				return b
			end
			local function third(y, i, text, color, fn)
				return button(side, text, UDim2.new((i - 1) / 3, 6, 0, y), UDim2.new(1 / 3, -9, 0, 22), color, fn)
			end
			for i = 1, 3 do
				local b = third(124, i, "", nil, function()
					if not state.slots[i] then
						if #state.slots ~= i - 1 then return end
						state.slots[i] = { id = i == 2 and "dust" or "neon", power = 70 }
					end
					edit = i
					state.enabled = true
					commit()
				end)
				table.insert(controls, function()
					local slot = state.slots[i]
					b.Text = slot and FX.title(slot.id) or "+ EFFECT"
					b.BackgroundColor3 = i == edit and Neon.purple or Neon.panel2
				end)
			end
			wide(150, function()
				if #state.slots > 1 then table.remove(state.slots, edit) edit = 1 end
			end, function() return "REMOVE THIS LAYER" end)
			local names = { { "power", "LAYER %", 0, 100 }, { "speed", "SPEED" }, { "amount", "AMOUNT" }, { "size", "SIZE" }, { "glow", "GLOW" },
				{ "opacity", "OPACITY" }, { "blur", "BLUR" }, { "bright", "BRIGHT" }, { "color", "COLOR" }, { "smooth", "SMOOTH" } }
			for i, item in ipairs(names) do
				local key = item[1]
				local range = FX.limits[key] or { item[3], item[4] }
				sliders[key] = slider(side, item[2], 176 + (i - 1) * 22, range[1], range[2], range[1], function(v)
					if editing then return end
					local target = key == "power" and state.slots[edit] or options()
					if target[key] ~= v then target[key] = v FX.changed() end
				end)
			end
			local function cycle(list, value) return list[(table.find(list, value) or 1) % #list + 1] end
			wide(400, function() options().direction = cycle(FX.directions, options().direction) end,
				function() return "DIRECTION: " .. options().direction end)
			wide(426, function() options().quality = cycle(FX.qualities, options().quality) end,
				function() return "QUALITY: " .. options().quality end)
			wide(452, function() state.perf = cycle({ "AUTO", "ON", "OFF" }, state.perf) end,
				function() return "PERFORMANCE MODE: " .. state.perf end)
			wide(478, function() state.anim = not state.anim end, function() return "ANIMATION: " .. (state.anim and "ON" or "OFF") end)

			local name = input(side, UDim2.fromOffset(8, 510), UDim2.new(1, -16, 0, 22), "", "Profile name")
			local message = label(side, "", UDim2.fromOffset(8, 562), UDim2.new(1, -16, 0, 14), 8, Neon.green)
			local function copy(t) return HttpService:JSONDecode(HttpService:JSONEncode(t)) end
			local function apply(data)
				data.profiles, data.fav = state.profiles, state.fav
				FX.state, edit = FX.sanitize(data), 1
				commit()
			end
			third(536, 1, "SAVE PROFILE", Neon.ok, function()
				if name.Text == "" then message.Text = "Enter a profile name" return end
				state.profiles[name.Text] = copy({ slots = state.slots, fx = state.fx, enabled = state.enabled, anim = state.anim, perf = state.perf })
				message.Text = "Saved: " .. name.Text
				commit()
			end)
			third(536, 2, "LOAD PROFILE", Neon.blue, function()
				local profile = state.profiles[name.Text]
				if profile then apply(copy(profile)) message.Text = "Loaded: " .. name.Text
				else
					local all = {}
					for key in pairs(state.profiles) do table.insert(all, key) end
					table.sort(all)
					message.Text = #all > 0 and "Profiles: " .. table.concat(all, ", ") or "No profiles yet"
				end
			end)
			third(536, 3, "DELETE", Neon.danger, function()
				if state.profiles[name.Text] then state.profiles[name.Text] = nil message.Text = "Deleted" commit() end
			end)
			local box = input(side, UDim2.fromOffset(8, 582), UDim2.new(1, -16, 0, 40), "", "Paste settings here to import")
			box.ClipsDescendants, box.TextWrapped = true, true
			third(628, 1, "EXPORT", nil, function()
				box.Text = HttpService:JSONEncode({ slots = state.slots, fx = state.fx, enabled = state.enabled, anim = state.anim, perf = state.perf })
				if setclipboard then pcall(setclipboard, box.Text) message.Text = "Copied to clipboard" else message.Text = "Copy the text below" end
			end)
			third(628, 2, "IMPORT", nil, function()
				local ok, data = pcall(function() return HttpService:JSONDecode(box.Text) end)
				if ok and type(data) == "table" and type(data.slots) == "table" then apply(data) message.Text = "Imported"
				else message.Text = "Invalid settings text" end
			end)
			third(628, 3, "RESET TO DEFAULT", Neon.danger, function() apply({}) message.Text = "Default settings" end)
			search:GetPropertyChangedSignal("Text"):Connect(refresh)

			local turn = 0
			local function onScreen(card)
				local top, height = gridFrame.AbsolutePosition.Y, gridFrame.AbsoluteSize.Y
				local y = card.frame.AbsolutePosition.Y
				return card.frame.Visible and y + card.frame.AbsoluteSize.Y > top and y < top + height
			end
			local function close()
				big.clear()
				for _, card in ipairs(cards) do
					if card.fx then card.fx.layer:Destroy() card.fx = nil end
				end
			end
			connect(effects:GetPropertyChangedSignal("Visible"), function()
				if not effects.Visible then close() end
			end)
			connect(RunService.Heartbeat, function(dt)
				FX.monitor(dt)
				if not effects.Visible or not Main.Visible then return end
				big.step(dt)
				turn += 1
				local made = false
				for i, card in ipairs(cards) do
					if onScreen(card) then
						if not card.fx and not made then
							made = true
							card.fx = FX.new(card.view, "FXPreview", 118, 62, 1, card.id)
							card.fx.set()
						elseif card.fx and i % 4 == turn % 4 then
							card.fx.step(dt * 4)
						end
					elseif card.fx then
						card.fx.layer:Destroy()
						card.fx = nil
					end
				end
			end)
			return refresh
		end
		showEffects = make()
	end
	connect(RunService.Heartbeat, function(dt)
		if Main.Visible and not effects.Visible then mainFX.step(dt) end
	end)

	local RU = {
		["BLOCK COUNT"] = "БЛОКИ",
		["STAR SPEED"] = "СКОРОСТЬ ЗВЕЗДЫ",
		["STAR GLOW"] = "СВЕЧЕНИЕ ЗВЕЗДЫ",
		["STAR ROTATION"] = "ОБОРОТЫ ЗВЕЗДЫ",
		["STAR PARTICLES"] = "ЧАСТИЦЫ ЗВЕЗДЫ",
		["OBJECTS"] = "ОБЪЕКТЫ",
		["POLYGONS"] = "ПОЛИГОНЫ",
		["TRIANGLES"] = "ТРЕУГОЛЬНИКИ",
		["Build a Boat for Treasure • OBJ Import System"] = "Build a Boat for Treasure • Импорт OBJ",
		["1. IMPORT"] = "1. ИМПОРТ",
		["SELECT OBJ FILE"] = "ВЫБРАТЬ OBJ",
		["File browsing unavailable"] = "Просмотр файлов недоступен",
		["Cannot read files"] = "Не удалось прочитать файлы",
		["No OBJ files found"] = "OBJ файлы не найдены",
		["2. FORMAT"] = "2. РЕЖИМ",
		["Solid"] = "Заливка",
		["Wire"] = "Каркас",
		["Face"] = "Грани",
		["Edges"] = "Рёбра",
		["Scale"] = "Масштаб",
		["Thick"] = "Толщина",
		["3. MATERIAL"] = "3. МАТЕРИАЛ",
		["4. COLOR MODE"] = "4. ЦВЕТ",
		["Static"] = "Один",
		["Rainbow"] = "Радуга",
		["Multi"] = "Мульти",
		["Gradient"] = "Градиент",
		["Random"] = "Случайный",
		["COLOR 1 (START)"] = "ЦВЕТ 1 (НАЧАЛО)",
		["COLOR 2 (END)"] = "ЦВЕТ 2 (КОНЕЦ)",
		["PRESETS"] = "ГОТОВЫЕ ЦВЕТА",
		["ALPHA %"] = "ПРОЗР. %",
		["MULTI GRADIENTS"] = "МУЛЬТИГРАДИЕНТЫ",
		["DIRECTION: BOTTOM → TOP (Y)"] = "НАПРАВЛЕНИЕ: СНИЗУ ВВЕРХ (Y)",
		["DIRECTION: LEFT → RIGHT (X)"] = "НАПРАВЛЕНИЕ: СЛЕВА НАПРАВО (X)",
		["DIRECTION: FRONT → BACK (Z)"] = "НАПРАВЛЕНИЕ: СПЕРЕДИ НАЗАД (Z)",
		["DIRECTION: CENTER → OUT"] = "НАПРАВЛЕНИЕ: ОТ ЦЕНТРА",
		["DETAIL%"] = "ДЕТАЛИ%",
		["LIMIT"] = "ЛИМИТ",
		["off"] = "нет",
		["SIZE X"] = "РАЗМЕР X",
		["MIRROR X"] = "ЗЕРКАЛО X",
		["MIRROR Y"] = "ЗЕРКАЛО Y",
		["MIRROR Z"] = "ЗЕРКАЛО Z",
		["Press PREVIEW to apply"] = "Нажмите ПРЕДПРОСМОТР",
		["SEARCH"] = "ПОИСК",
		["name / owner/repo / URL"] = "название / автор/репозиторий / ссылка",
		["File functions unavailable!"] = "Работа с файлами недоступна!",
		["Download failed or not an OBJ file"] = "Ошибка загрузки или это не OBJ",
		["Repo not found or GitHub limit, try later"] = "Репозиторий не найден или лимит GitHub",
		["No OBJ files in this repo"] = "В репозитории нет OBJ",
		["Nothing found"] = "Ничего не найдено",
		["6. OBJECT EDITOR"] = "6. РЕДАКТОР ОБЪЕКТОВ",
		["Select OBJ sections and assign their block material"] = "Выберите части модели и назначьте блок",
		["Create preview first"] = "Сначала сделайте предпросмотр",
		["Showing selected objects"] = "Показаны выбранные объекты",
		["All parts restored"] = "Все части возвращены",
		["ONLY"] = "ТОЛЬКО",
		["HIDE / UNHIDE"] = "СКРЫТЬ / ПОКАЗАТЬ",
		["Select objects first"] = "Сначала выберите объекты",
		["Hidden: not saved to .build"] = "Скрыто: не попадёт в .build",
		["BUILD NOW"] = "ПОСТРОИТЬ",
		["BUILD FILES"] = "ФАЙЛЫ .BUILD",
		["BUILD"] = "ПОСТРОИТЬ",
		["REFRESH"] = "ОБНОВИТЬ",
		["No file selected"] = "Файл не выбран",
		["Select a .build file"] = "Выберите .build файл",
		["No .build files found"] = "Файлы .build не найдены",
		["Keep all tools until build finishes"] = "Не убирайте инструменты до конца постройки",
		["Done!"] = "Готово!",
		["Objects visible again"] = "Объекты снова видны",
		["DELETE OBJ"] = "УДАЛИТЬ ОБЪЕКТ",
		["Press DELETE OBJ again to confirm"] = "Нажмите ещё раз для удаления",
		["Selected objects deleted"] = "Выбранные объекты удалены",
		["BLOCK FOR SELECTED"] = "БЛОК ДЛЯ ВЫБРАННЫХ",
		["COLOR FOR SELECTED"] = "ЦВЕТ ДЛЯ ВЫБРАННЫХ",
		["SHOW SELECTED"] = "ПОКАЗАТЬ ВЫБРАННЫЕ",
		["SHOW ALL PARTS"] = "ПОКАЗАТЬ ВСЁ",
		["Color applied"] = "Цвет применён",
		["Color reset"] = "Цвет сброшен",
		["SET ALPHA"] = "ПРОЗРАЧН.",
		["RESET"] = "СБРОС",
		["Color and alpha reset"] = "Цвет и прозрачность сброшены",
		["AS COLOR 1 (sliders)"] = "КАК ЦВЕТ 1 (ползунки)",
		["WHITE"] = "БЕЛЫЙ",
		["GRAY"] = "СЕРЫЙ",
		["BLACK"] = "ЧЁРНЫЙ",
		["RED"] = "КРАСНЫЙ",
		["ORANGE"] = "ОРАНЖЕВЫЙ",
		["YELLOW"] = "ЖЁЛТЫЙ",
		["GREEN"] = "ЗЕЛЁНЫЙ",
		["CYAN"] = "ГОЛУБОЙ",
		["BLUE"] = "СИНИЙ",
		["PURPLE"] = "ФИОЛЕТОВЫЙ",
		["PINK"] = "РОЗОВЫЙ",
		["BROWN"] = "КОРИЧНЕВЫЙ",
		["No OBJ faces found"] = "В OBJ нет граней",
		["Preview updated"] = "Предпросмотр обновлён",
		["Already working..."] = "Уже выполняется...",
		["No Character!"] = "Нет персонажа!",
		["Select an OBJ file!"] = "Выберите OBJ файл!",
		["Scale > 0, Thick >= 0.05"] = "Масштаб > 0, толщина >= 0.05",
		["Could not read OBJ file!"] = "Не удалось прочитать OBJ!",
		["Stretch X/Y/Z must be > 0"] = "Размер X/Y/Z должен быть > 0",
		["cancelled"] = "отменено",
		["Cancelled"] = "Отменено",
		["Save name..."] = "Имя сохранения...",
		["Wait for preview..."] = "Дождитесь предпросмотра...",
		["Zone not found!"] = "Зона не найдена!",
		["Zone not found"] = "Зона не найдена",
		["Create preview before saving!"] = "Сначала сделайте предпросмотр!",
		["Enter a model name before saving!"] = "Введите имя модели!",
		["Ready"] = "Готово",
		["7. BUILD"] = "7. ПОСТРОЙКА",
		["SOLID: PRECISE"] = "ЗАЛИВКА: ТОЧНАЯ",
		["SOLID: FAST"] = "ЗАЛИВКА: БЫСТРАЯ",
		["PREVIEW"] = "ПРЕДПРОСМОТР",
		["SAVE .BUILD"] = "СОХРАНИТЬ .BUILD",
		["DELETE"] = "УДАЛИТЬ",
		["Cleared"] = "Очищено",
		["8. MOVE MODEL"] = "8. ПЕРЕМЕЩЕНИЕ",
		["STEP"] = "ШАГ",
		["Preview first!"] = "Сначала предпросмотр!",
		["Invalid STEP!"] = "Неверный шаг!",
		["Model moved!"] = "Модель перемещена!",
		["LEFT"] = "ВЛЕВО",
		["RIGHT"] = "ВПРАВО",
		["UP"] = "ВВЕРХ",
		["DOWN"] = "ВНИЗ",
		["BACK"] = "НАЗАД",
		["FORWARD"] = "ВПЕРЁД",
		["FWD"] = "ВПЕРЁД",
		["9. ROTATE"] = "9. ПОВОРОТ",
		["DEG"] = "ГРАД",
		["Model rotated!"] = "Модель повёрнута!",
		["Rotation reset"] = "Поворот сброшен",
		["Invalid angle!"] = "Неверный угол!",
		["Need Building, Scaling and Painting tools"] = "Нужны инструменты постройки, размера и краски",
		["Blocks folder not found"] = "Папка блоков не найдена",
		["Model is outside your zone: move it"] = "Модель вне вашей зоны: передвиньте",
		["AUTO BUILD"] = "АВТОПОСТРОЙКА",
		["STOP"] = "СТОП",
		["CHECK BLOCKS"] = "ПРОВЕРИТЬ БЛОКИ",
		["Nothing to restore"] = "Нечего возвращать",
		["Restored"] = "Восстановлено",
		["UNDO"] = "ОТМЕНА",
		["REDO"] = "ПОВТОР",
		["MODE: MOVE"] = "РЕЖИМ: ДВИЖЕНИЕ",
		["MODE: ROTATE"] = "РЕЖИМ: ПОВОРОТ",
		["MODE: SELECT"] = "РЕЖИМ: ВЫБОР",
		["Select all"] = "Выбрать всё",
		["TO ZONE"] = "В ЗОНУ",
		["SPIN"] = "КРУТИТЬ",
		["STOP SPIN"] = "НЕ КРУТИТЬ",
		["Too many parts to spin (max 3000)"] = "Слишком много деталей для вращения (макс. 3000)",
		["SETTINGS"] = "НАСТРОЙКИ",
		["ON"] = "ВКЛ",
		["OFF"] = "ВЫКЛ",
		["AUTO"] = "АВТО",
		["DEFAULT"] = "ПО УМОЛЧАНИЮ",
		["THEMES"] = "ТЕМЫ",
		["WINDOW SCALE"] = "МАСШТАБ ОКНА",
		["TEXT SIZE"] = "РАЗМЕР ТЕКСТА",
		["TRANSPARENCY"] = "ПРОЗРАЧНОСТЬ",
		["CORNERS"] = "УГЛЫ",
		["TOOL BUTTONS"] = "КНОПКИ ИНСТРУМЕНТА",
		["Real fire"] = "Настоящий огонь",
		["Magic flame"] = "Магическое пламя",
		["Water drops"] = "Капли воды",
		["Blood"] = "Кровь",
		["Galaxy"] = "Галактика",
		["Pulsar"] = "Пульсар",
		["Snow"] = "Снег",
		["Matrix"] = "Матрица",
		["Lightning"] = "Молнии",
		["Bubbles"] = "Пузыри",
		["Sakura"] = "Сакура",
		["Fireflies"] = "Светлячки",
		["Meteors"] = "Метеоры",
		["Northern lights"] = "Северное сияние",
		["No effect"] = "Без эффекта",
		["BACKGROUND"] = "ФОН",
		["BACKGROUND EFFECTS"] = "ЭФФЕКТЫ ФОНА",
		["EFFECT SPEED"] = "СКОРОСТЬ ЭФФЕКТА",
		["EFFECT DENSITY"] = "ПЛОТНОСТЬ",
		["EFFECT BRIGHTNESS"] = "ЯРКОСТЬ",
		["ANIMATIONS"] = "АНИМАЦИИ",
		["LOCK WINDOW"] = "ЗАКРЕПИТЬ ОКНО",
		["POPUP MESSAGES"] = "УВЕДОМЛЕНИЯ",
		["LANGUAGE"] = "ЯЗЫК",
		["Search theme..."] = "Поиск темы...",
		["EDIT"] = "ИЗМЕНИТЬ",
		["CONFIRM?"] = "ТОЧНО?",
		["★ FAVORITES"] = "★ ИЗБРАННОЕ",
		["SHOW ALL"] = "ПОКАЗАТЬ ВСЕ",
		["RANDOM THEME"] = "СЛУЧАЙНАЯ",
		["RESET THEME"] = "СБРОС ТЕМЫ",
		["+ CREATE"] = "+ СОЗДАТЬ",
		["CLOSE"] = "ЗАКРЫТЬ",
		["THEME EDITOR"] = "РЕДАКТОР ТЕМЫ",
		["Theme name"] = "Название темы",
		["SAVE THEME"] = "СОХРАНИТЬ ТЕМУ",
		["CANCEL"] = "ОТМЕНА",
		["Background"] = "Фон",
		["Panels"] = "Панели",
		["Buttons"] = "Кнопки",
		["Dark panels"] = "Тёмные панели",
		["Input fields"] = "Поля ввода",
		["Borders"] = "Границы",
		["Slider tracks"] = "Дорожки ползунков",
		["Accent"] = "Акцент",
		["Second accent"] = "Второй акцент",
		["Soft buttons"] = "Мягкие кнопки",
		["Deep buttons"] = "Глубокие кнопки",
		["Paint button"] = "Кнопка краски",
		["Build button"] = "Кнопка постройки",
		["Danger buttons"] = "Опасные кнопки",
		["Text"] = "Текст",
		["Muted text"] = "Приглушённый текст",
		["Status"] = "Статус",
		["Glow back"] = "Свечение сзади",
		["Glow middle"] = "Свечение в центре",
		["Glow front"] = "Свечение спереди",
		["CONVERTER TOOLS"] = "ИНСТРУМЕНТЫ КОНВЕРТЕРА",
		["★ TOOLS"] = "★ ФУНКЦИИ",
		["Selected objects, or all if none"] = "Для выбранных объектов, а если их нет, для всех",
		["REMOVE DUPLICATES"] = "УДАЛИТЬ ДУБЛИКАТЫ",
		["REMOVE TINY BLOCKS"] = "УДАЛИТЬ МЕЛКИЕ БЛОКИ",
		["SNAP TO GRID"] = "ВЫРОВНЯТЬ ПО СЕТКЕ",
		["THICKEN THIN BLOCKS"] = "УТОЛСТИТЬ ТОНКИЕ",
		["FIT TO ZONE"] = "ВПИСАТЬ В ЗОНУ",
		["BRING TO ME"] = "КО МНЕ",
		["DROP TO FLOOR"] = "ОПУСТИТЬ НА ПОЛ",
		["STAND UP (Z-UP)"] = "ПОСТАВИТЬ РОВНО (Z-UP)",
		["DOUBLE SIZE"] = "УВЕЛИЧИТЬ ×2",
		["HALF SIZE"] = "УМЕНЬШИТЬ ×2",
		["GRAYSCALE"] = "ЧЁРНО-БЕЛЫЙ",
		["INVERT COLORS"] = "ИНВЕРСИЯ ЦВЕТОВ",
		["BRIGHTEN"] = "СВЕТЛЕЕ",
		["DARKEN"] = "ТЕМНЕЕ",
		["HEIGHT STRIPES"] = "ПОЛОСЫ ПО ВЫСОТЕ",
		["CLEAR BLOCK PAINT"] = "СНЯТЬ КРАСКУ БЛОКОВ",
		["MODEL INFO"] = "О МОДЕЛИ",
		["CHECK ZONE FIT"] = "ПРОВЕРИТЬ ЗОНУ",
		["SHOW BOUNDS"] = "ГАБАРИТЫ",
		["EXPORT OBJ"] = "ЭКСПОРТ OBJ",
		["Snapped to grid"] = "Выровнено по сетке",
		["Thin blocks thickened"] = "Тонкие блоки утолщены",
		["Size changed"] = "Размер изменён",
		["Bounds hidden"] = "Габариты скрыты",
		["Bounds shown"] = "Габариты показаны",
	}
	local PATTERNS = {
		{ "^Removed blocks: (%d+)$", "Удалено блоков: %1" },
		{ "^Blocks outside zone: (%d+)$", "Блоков вне зоны: %1" },
		{ "^Size: (.+) | Blocks: (%d+)$", "Размер: %1 | Блоков: %2" },
		{ "^Exported: (.+)$", "Экспортировано: %1" },
		{ "^Placed in zone%. Size: (.+)$", "Поставлено в зону. Размер: %1" },
		{ "^Ready: (%d+) parts, (%d+) skipped, ([%d%.]+)s(.*)$", "Готово: %1 деталей, пропущено %2, %3 с%4" },
		{ "^Over limit: (%d+) parts %(minimum reached%)$", "Выше лимита: %1 деталей (это минимум)" },
		{ "^Limit: (%d+) > (%d+), try (%d+)$", "Лимит: %1 > %2, попытка %3" },
		{ "^Building: (.+)$", "Постройка: %1" },
		{ "^Built: (.+) blocks$", "Построено: %1 блоков" },
		{ "^Stopped: (.+) blocks$", "Остановлено: %1 блоков" },
		{ "^Not enough: (.+)$", "Не хватает: %1" },
		{ "^Server does not place blocks, stopped at (%d+)$", "Сервер не ставит блоки, остановка на %1" },
		{ "^Saved! Parts: (.+)$", "Сохранено! Деталей: %1" },
		{ "^Downloading (.+)%.%.%.$", "Загрузка %1..." },
		{ "^Downloaded: (.+)$", "Загружено: %1" },
		{ "^Searching (.+)%.%.%.$", "Поиск в %1..." },
		{ "^Computing: (.+)$", "Расчёт: %1" },
		{ "^Spawning: (.+)$", "Создание: %1" },
		{ "^Selected objects: (%d+)$", "Выбрано объектов: %1" },
		{ "^Selected: (.+)$", "Выбрано: %1" },
		{ "^Unselected: (.+)$", "Снято: %1" },
		{ "^Object alpha: (.+)%% %(from ALPHA slider%)$", "Прозрачность объекта: %1%% (с ползунка)" },
		{ "^Current: (.+)$", "Сейчас: %1" },
		{ "^MATERIAL: (.+)$", "МАТЕРИАЛ: %1" },
		{ "^BLOCK: (.+)$", "БЛОК: %1" },
		{ "^%[FILE%] (.+)$", "[ФАЙЛ] %1" },
		{ "^%[WEB%] (.+)$", "[СЕТЬ] %1" },
	}
	local function translate(text)
		local exact = RU[text]
		if exact then return exact end
		local title, value = text:match("^([^:]+):  (.*)$")
		if title and RU[title] then return RU[title] .. ":  " .. (RU[value] or value) end
		local mark, role, hex = text:match("^(.-)([%a][%a ]-)   (#%x+)$")
		if role and RU[role] then return mark .. RU[role] .. "   " .. hex end
		local rest = text:match("^Error: (.*)$")
		if rest then return "Ошибка: " .. translate(rest) end
		if text:find("(hidden) ", 1, true) then return (text:gsub("%(hidden%) ", "(скрыт) ", 1)) end
		for _, p in ipairs(PATTERNS) do
			local out, n = text:gsub(p[1], p[2])
			if n > 0 then return out end
		end
		return text
	end

	local source, shown = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
	local hooked = setmetatable({}, { __mode = "k" })

	local function localize(o)
		local prop = o:IsA("TextBox") and "PlaceholderText" or (o:IsA("TextLabel") or o:IsA("TextButton")) and "Text" or nil
		if not prop then return end
		if o:FindFirstAncestor("FX") or o:FindFirstAncestor("FXPreview") then return end
		local function update()
			local now = o[prop]
			if now ~= shown[o] then source[o] = now end
			local original = source[o]
			local result = cfg.lang == "ru" and translate(original) or original
			shown[o] = result
			if result ~= now then
				if result ~= original and prop == "Text" then o.TextWrapped = true end
				o[prop] = result
			end
		end
		if not hooked[o] then
			hooked[o] = true
			o:GetPropertyChangedSignal(prop):Connect(function()
				if o[prop] ~= shown[o] then update() end
			end)
		end
		update()
	end

	local function setLanguage()
		for _, o in ipairs(ScreenGui:GetDescendants()) do localize(o) end
	end

	local function apply()
		Neon.anim = cfg.anim
		Look.win.anim = cfg.anim
		Look.win.speed = math.clamp(cfg.winSpeed, 0.5, 2)
		Look.win.glow = math.clamp(cfg.winGlow, 0, 1.5)
		Look.win.spin = math.clamp(math.floor(cfg.winSpin), 0, 4)
		Look.win.sparks = math.clamp(math.floor(cfg.winSparks), 0, 48)
		local palette = paletteOf(cfg.theme)
		if not palette then cfg.theme, palette = "Neon", paletteOf("Neon") end
		setPalette(palette, true)
		refreshModes()
		Main.Draggable = not cfg.lock
		mainFX.set(cfg.effect, cfg.speed, cfg.density, cfg.bright)
		showEffects()
		for _, o in ipairs(ScreenGui:GetDescendants()) do style(o) end
		local pad = ScreenGui:FindFirstChild("Pad")
		if pad then
			local zoom = pad:FindFirstChildOfClass("UIScale") or new("UIScale", {}, pad)
			zoom.Scale = cfg.pad
			pad.Position = UDim2.new(1, -176 * cfg.pad, 0.5, -44)
		end
		if cfg.scale > 0 then
			autoScale = false
			setUIScale(cfg.scale)
		else
			autoScale = true
			fitUI()
		end
		setLanguage()
	end
	local function save()
		if writefile then pcall(writefile, FILE, HttpService:JSONEncode(cfg)) end
	end
	local panel = frame(Main, UDim2.fromOffset(8, 54), UDim2.new(1, -16, 1, -62), Neon.bg)
	panel.Visible, panel.ZIndex, panel.Active = false, 2000, true
	label(panel, "SETTINGS", UDim2.fromOffset(16, 8), UDim2.fromOffset(200, 22), 14)
	local rows = {}
	local count = {}
	local function option(title, nextValue, text, parent)
		parent = parent or panel
		local i = count[parent] or 0
		count[parent] = i + 1
		local col, row = i % 2, i // 2
		local b
		b = button(parent, "", UDim2.new(col * 0.5, 12, 0, 40 + row * 46), UDim2.new(0.5, -24, 0, 38), nil, function()
			nextValue()
			apply()
			save()
			for _, refresh in ipairs(rows) do refresh() end
		end)
		b.TextSize = 11
		table.insert(rows, function() b.Text = title .. ":  " .. text() end)
	end
	local function cycle(key, list)
		return function()
			local index = table.find(list, cfg[key]) or 1
			cfg[key] = list[index % #list + 1]
		end
	end
	local function toggle(key)
		return function() cfg[key] = not cfg[key] end
	end
	local function onOff(key)
		return function() return cfg[key] and "ON" or "OFF" end
	end
	option("WINDOW SCALE", cycle("scale", { 0, 0.6, 0.75, 0.9, 1, 1.15, 1.3 }),
		function() return cfg.scale == 0 and "AUTO" or math.floor(cfg.scale * 100 + 0.5) .. "%" end)
	option("TEXT SIZE", cycle("text", { 1, 1.15, 1.3 }), function() return math.floor(cfg.text * 100 + 0.5) .. "%" end)
	option("TRANSPARENCY", cycle("alpha", { 0, 15, 30, 50 }), function() return cfg.alpha .. "%" end)
	option("CORNERS", cycle("round", { 0, 6, 12 }), function() return tostring(cfg.round) end)
	option("TOOL BUTTONS", cycle("pad", { 1, 1.25, 1.5 }), function() return math.floor(cfg.pad * 100) .. "%" end)
	option("BACKGROUND", function()
		task.defer(function()
			panel.Visible, effects.Visible = false, true
			showEffects()
		end)
	end, function() return FX.state.enabled and FX.title(FX.state.slots[1].id) or "OFF" end)
	option("ANIMATIONS", toggle("anim"), onOff("anim"))
	option("LOCK WINDOW", toggle("lock"), onOff("lock"))
	option("STAR SPEED", cycle("winSpeed", { 0.6, 1, 1.4, 2 }), function() return math.floor(cfg.winSpeed * 100 + 0.5) .. "%" end)
	option("STAR GLOW", cycle("winGlow", { 0, 0.5, 1, 1.5 }), function() return math.floor(cfg.winGlow * 100 + 0.5) .. "%" end)
	option("STAR ROTATION", cycle("winSpin", { 0, 1, 2, 3, 4 }), function() return tostring(cfg.winSpin) end)
	option("STAR PARTICLES", cycle("winSparks", { 0, 12, 24, 40 }), function() return tostring(cfg.winSparks) end)
	option("POPUP MESSAGES", toggle("toast"), onOff("toast"))
	option("RESET", function() cfg = table.clone(defaults) end, function() return "DEFAULT" end)
	option("THEMES", function()
		task.defer(function()
			panel.Visible, gallery.Visible = false, true
			refresh()
		end)
	end, function() return cfg.theme end)
	option("LANGUAGE", function() cfg.lang = cfg.lang == "en" and "ru" or "en" end,
		function() return cfg.lang == "ru" and "Русский" or "English" end)
	local gear = button(Header, "⚙", UDim2.new(1, -80, 0, 9), UDim2.fromOffset(22, 22), nil, function()
		if editor.Visible then
			editor.Visible = false
			choose(before)
		end
		gallery.Visible, effects.Visible = false, false
		panel.Visible = not panel.Visible
		for _, update in ipairs(rows) do update() end
	end)
	gear.TextSize = 14
	-- анимации: выезд окна, появление кнопок по очереди, раскрытие списков
	local function pop(b, from, delay)
		local zoom = b:FindFirstChildOfClass("UIScale")
		if not zoom or not cfg.anim then return end
		zoom.Scale = math.max(from, 0.85)
		TweenService:Create(zoom, TweenInfo.new(0.4, Enum.EasingStyle.Quint, Enum.EasingDirection.Out, 0, false, delay or 0),
			{ Scale = 1 }):Play()
	end
	local function reveal(root)
		local home = root.Position
		root:GetPropertyChangedSignal("Visible"):Connect(function()
			if not root.Visible or not cfg.anim then return end
			root.Position = home + UDim2.fromOffset(0, 26)
			TweenService:Create(root, TweenInfo.new(0.45, Enum.EasingStyle.Quint), { Position = home }):Play()
			local i = 0
			for _, child in ipairs(root:GetDescendants()) do
				if child:IsA("TextButton") then
					i += 1
					pop(child, 0.3, math.min(i, 16) * 0.03)
				end
			end
		end)
	end
	reveal(panel)
	reveal(gallery)
	reveal(editor)
	reveal(effects)
	for _, child in ipairs(panel:GetChildren()) do
		if child:IsA("TextButton") then
			child.MouseButton1Click:Connect(function() pop(child, 0.8) end)
		end
	end
	panel:GetPropertyChangedSignal("Visible"):Connect(function()
		if not cfg.anim then return end
		TweenService:Create(gear, TweenInfo.new(0.4, Enum.EasingStyle.Back), { Rotation = panel.Visible and 180 or 0 }):Play()
	end)
	for _, menu in ipairs({ FileMenu, MaterialMenu, partMenu, colorMenu }) do
		local full = menu.Size
		menu:GetPropertyChangedSignal("Visible"):Connect(function()
			if not menu.Visible or not cfg.anim then return end
			menu.Size = UDim2.new(full.X.Scale, full.X.Offset, 0, 0)
			TweenService:Create(menu, TweenInfo.new(0.25, Enum.EasingStyle.Quint), { Size = full }):Play()
		end)
	end
	local toast = label(ScreenGui, "", UDim2.new(0.5, -170, 0, 52), UDim2.fromOffset(340, 30), 11)
	toast.BackgroundColor3, toast.BackgroundTransparency, toast.Visible = Neon.panel, 0.1, false
	toast.TextXAlignment, toast.TextWrapped = Enum.TextXAlignment.Center, true
	corner(toast, 8)
	local shown = 0
	connect(Status:GetPropertyChangedSignal("Text"), function()
		if not cfg.toast or Main.Visible then return end
		shown += 1
		local mine = shown
		toast.Text, toast.Visible = Status.Text, true
		task.delay(3, function()
			if mine == shown then toast.Visible = false end
		end)
	end)
	connect(ScreenGui.DescendantAdded, function(o)
		task.defer(function()
			style(o)
			shadeButton(o)
			localize(o)
		end)
	end)
	apply()
	for _, refresh in ipairs(rows) do refresh() end
end
do
	local target = uiScale.Scale
	uiScale.Scale = 0
	TweenService:Create(uiScale, TweenInfo.new(0.35, Enum.EasingStyle.Back), { Scale = target }):Play()
end
do -- CATALOGS
local GLB = {}
function GLB.toOBJ(data, decode, pause)
	local b = buffer.fromstring(data)
	assert(buffer.len(b) > 20 and buffer.readu32(b, 0) == 0x46546C67, "not a GLB file")
	local jsonLen = buffer.readu32(b, 12)
	local doc = decode(data:sub(21, 20 + jsonLen))
	return GLB.convert(doc, b, 20 + jsonLen + 8, pause)
end
function GLB.convert(doc, b, bin, pause)
	for _, e in ipairs(doc.extensionsRequired or {}) do
		assert(e ~= "KHR_draco_mesh_compression" and e ~= "EXT_meshopt_compression", "compressed GLB is not supported")
	end
	local TYPES = {
		[5120] = { 1, buffer.readi8, 127 }, [5121] = { 1, buffer.readu8, 255 }, [5122] = { 2, buffer.readi16, 32767 },
		[5123] = { 2, buffer.readu16, 65535 }, [5125] = { 4, buffer.readu32 }, [5126] = { 4, buffer.readf32 },
	}
	local function accessor(index, width)
		local a = doc.accessors[index + 1]
		assert(a.bufferView and not a.sparse, "unsupported GLB accessor")
		local view = doc.bufferViews[a.bufferView + 1]
		local size, read, norm = table.unpack(TYPES[a.componentType])
		local stride = view.byteStride or size * width
		local at = bin + (view.byteOffset or 0) + (a.byteOffset or 0)
		return a.count, function(i, k)
			local v = read(b, at + i * stride + k * size)
			return (a.normalized and norm) and v / norm or v
		end
	end
	local IDENTITY = { 1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1 } -- column major
	local function mul(x, y)
		local r = {}
		for c = 0, 3 do
			for row = 0, 3 do
				local s = 0
				for k = 0, 3 do s += x[k * 4 + row + 1] * y[c * 4 + k + 1] end
				r[c * 4 + row + 1] = s
			end
		end
		return r
	end
	local function localMatrix(n)
		if n.matrix then return n.matrix end
		local t, q, s = n.translation or { 0,0,0 }, n.rotation or { 0,0,0,1 }, n.scale or { 1,1,1 }
		local x, y, z, w = q[1], q[2], q[3], q[4]
		return {
			(1 - 2*(y*y + z*z)) * s[1], 2*(x*y + z*w) * s[1], 2*(x*z - y*w) * s[1], 0,
			2*(x*y - z*w) * s[2], (1 - 2*(x*x + z*z)) * s[2], 2*(y*z + x*w) * s[2], 0,
			2*(x*z + y*w) * s[3], 2*(y*z - x*w) * s[3], (1 - 2*(x*x + y*y)) * s[3], 0,
			t[1], t[2], t[3], 1,
		}
	end
	local verts, faces, total, objects, steps = {}, {}, 0, 0, 0
	local tris, colors, textures, painted = {}, {}, {}, false
	local function texture(index)
		if textures[index] == nil then
			textures[index] = false
			local source = doc.textures[index + 1].source
			local image = source and doc.images[source + 1]
			local raw
			if image and image.bufferView then
				local view = doc.bufferViews[image.bufferView + 1]
				raw = buffer.readstring(b, bin + (view.byteOffset or 0), view.byteLength)
			elseif image and image.uri and doc.loadImage then
				raw = doc.loadImage(image.uri)
			end
			if raw then textures[index] = Formats.texture(raw, Formats.gunzip, pause) or false end
		end
		return textures[index]
	end
	local function srgb(v) return math.clamp(v, 0, 1) ^ (1 / 2.2) end
	local function tick()
		steps += 1
		if steps % 4000 == 0 and pause then pause() end
	end
	local function walk(index, parent, depth)
		assert(depth < 64, "GLB node tree too deep")
		local node = doc.nodes[index + 1]
		local m = mul(parent, localMatrix(node))
		if node.mesh then
			local flip = m[1]*(m[6]*m[11] - m[10]*m[7]) - m[5]*(m[2]*m[11] - m[10]*m[3]) + m[9]*(m[2]*m[7] - m[6]*m[3]) < 0
			for _, prim in ipairs(doc.meshes[node.mesh + 1].primitives) do
				local mode = prim.mode or 4
				if mode >= 4 and mode <= 6 and prim.attributes.POSITION then
					objects += 1
					local base = #verts
					local count, get = accessor(prim.attributes.POSITION, 3)
					assert(base + count <= 400000, "model is too large")
					for i = 0, count - 1 do
						local x, y, z = get(i, 0), get(i, 1), get(i, 2)
						table.insert(verts, {
							m[1]*x + m[5]*y + m[9]*z + m[13],
							m[2]*x + m[6]*y + m[10]*z + m[14],
							m[3]*x + m[7]*y + m[11]*z + m[15],
						})
						tick()
					end
					local n, at = count, function(i) return i end
					if prim.indices then
						local c, read = accessor(prim.indices, 1)
						n, at = c, function(i) return read(i, 0) end
					end
					table.insert(faces, "o part_" .. objects)
					local material = prim.material and doc.materials and doc.materials[prim.material + 1]
					local pbr = material and material.pbrMetallicRoughness or {}
					local factor = pbr.baseColorFactor or { 1, 1, 1, 1 }
					local sample, uv, tint, channels
					local info = pbr.baseColorTexture
					local coords = info and prim.attributes["TEXCOORD_" .. (info.texCoord or 0)]
					if coords and doc.textures then
						sample = texture(info.index) or nil
						if sample then
							local _, read = accessor(coords, 2)
							uv = read
						end
					end
					if prim.attributes.COLOR_0 then
						channels = doc.accessors[prim.attributes.COLOR_0 + 1].type == "VEC4" and 4 or 3
						local _, read = accessor(prim.attributes.COLOR_0, channels)
						tint = read
					end
					if material or tint then painted = true end
					local count3 = mode == 4 and n // 3 or n - 2
					for t = 0, count3 - 1 do
						local i, j, k
						if mode == 4 then i, j, k = at(t*3), at(t*3 + 1), at(t*3 + 2)
						elseif mode == 5 then i, j, k = at(t), at(t + 1 + t % 2), at(t + 2 - t % 2)
						else i, j, k = at(0), at(t + 1), at(t + 2) end
						if flip then j, k = k, j end
						if i ~= j and j ~= k and i ~= k then
							total += 1
							table.insert(faces, string.format("f %d %d %d", base + i + 1, base + j + 1, base + k + 1))
							local color = { srgb(factor[1]) * 255, srgb(factor[2]) * 255, srgb(factor[3]) * 255 }
							if sample then
								local r, g, bl = sample((uv(i, 0) + uv(j, 0) + uv(k, 0)) / 3, (uv(i, 1) + uv(j, 1) + uv(k, 1)) / 3)
								color = { color[1] * r / 255, color[2] * g / 255, color[3] * bl / 255 }
							end
							if tint then
								for c = 1, 3 do color[c] *= srgb((tint(i, c - 1) + tint(j, c - 1) + tint(k, c - 1)) / 3) end
							end
							table.insert(tris, { base + i + 1, base + j + 1, base + k + 1 })
							colors[#tris] = Formats.hex(color[1], color[2], color[3])
						end
						tick()
					end
				end
			end
		end
		for _, child in ipairs(node.children or {}) do walk(child, m, depth + 1) end
	end
	local scene = doc.scenes[(doc.scene or 0) + 1]
	for _, n in ipairs(scene.nodes) do walk(n, IDENTITY, 0) end
	assert(total > 0, "no triangles in model")
	local low, high = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
	for _, v in ipairs(verts) do
		for k = 1, 3 do low[k], high[k] = math.min(low[k], v[k]), math.max(high[k], v[k]) end
	end
	local scale = 10 / math.max(high[1] - low[1], high[2] - low[2], high[3] - low[3], 1e-9)
	local out = {}
	for i, v in ipairs(verts) do
		out[i] = string.format("v %.5f %.5f %.5f", (v[1] - (low[1] + high[1]) / 2) * scale,
			(v[2] - (low[2] + high[2]) / 2) * scale, (v[3] - (low[3] + high[3]) / 2) * scale)
		tick()
	end
	if painted then
		local points = {}
		for i, v in ipairs(verts) do
			points[i] = { (v[1] - (low[1] + high[1]) / 2) * scale, (v[2] - (low[2] + high[2]) / 2) * scale, (v[3] - (low[3] + high[3]) / 2) * scale }
		end
		return Formats.write(points, tris, colors, pause), total
	end
	return table.concat(out, "\n") .. "\n" .. table.concat(faces, "\n") .. "\n", total
end
local Schem = {}
do
	local band, rshift, lshift = bit32.band, bit32.rshift, bit32.lshift
	local LBASE = {3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258}
	local LEXT = {0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0}
	local DBASE = {1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577}
	local DEXT = {0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13}
	local ORDER = {16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15}
	function Schem.gunzip(s, pause, limit)
		assert(s:byte(1) == 31 and s:byte(2) == 139 and s:byte(3) == 8, "not a gzip schematic")
		local flags, pos = s:byte(4), 11
		if band(flags, 4) ~= 0 then pos += 2 + s:byte(pos) + s:byte(pos + 1) * 256 end
		for _, f in ipairs({8, 16}) do
			if band(flags, f) ~= 0 then pos = assert(s:find("\0", pos, true)) + 1 end
		end
		if band(flags, 2) ~= 0 then pos += 2 end
		local buf, cnt, out, n = 0, 0, {}, 0
		local function bits(k)
			while cnt < k do
				buf += lshift(assert(s:byte(pos), "truncated file"), cnt)
				pos += 1
				cnt += 8
			end
			local v = band(buf, lshift(1, k) - 1)
			buf, cnt = rshift(buf, k), cnt - k
			return v
		end
		local function tree(lengths, total)
			local count, offs, sym = {}, {}, {}
			for i = 0, 15 do count[i] = 0 end
			for i = 0, total - 1 do count[lengths[i] or 0] += 1 end
			count[0] = 0
			offs[1] = 0
			for i = 1, 14 do offs[i + 1] = offs[i] + count[i] end
			for i = 0, total - 1 do
				local l = lengths[i] or 0
				if l > 0 then sym[offs[l]] = i offs[l] += 1 end
			end
			return { count = count, sym = sym }
		end
		local function decode(t)
			local code, first, index = 0, 0, 0
			for len = 1, 15 do
				code += bits(1)
				local c = t.count[len]
				if code - first < c then return t.sym[index + code - first] end
				index += c
				first = (first + c) * 2
				code *= 2
			end
			error("bad deflate data")
		end
		local function put(b)
			n += 1
			out[n] = b
			if n > (limit or 6000000) then error("file is too large to unpack") end
			if n % 60000 == 0 and pause then pause() end
		end
		repeat
			local final, kind = bits(1), bits(2)
			if kind == 0 then
				buf, cnt = 0, 0
				local len = s:byte(pos) + s:byte(pos + 1) * 256
				pos += 4
				for _ = 1, len do put(s:byte(pos)) pos += 1 end
			else
				assert(kind < 3, "bad deflate block")
				local lit, dist = {}, {}
				local hlit, hdist = 288, 30
				if kind == 1 then
					for i = 0, 287 do lit[i] = i < 144 and 8 or i < 256 and 9 or i < 280 and 7 or 8 end
					for i = 0, 29 do dist[i] = 5 end
				else
					hlit, hdist = bits(5) + 257, bits(5) + 1
					local hc, cl = bits(4) + 4, {}
					for i = 1, hc do cl[ORDER[i]] = bits(3) end
					local ct, all, i = tree(cl, 19), {}, 0
					while i < hlit + hdist do
						local v = decode(ct)
						local rep, val = 1, v
						if v == 16 then rep, val = bits(2) + 3, all[i - 1]
						elseif v == 17 then rep, val = bits(3) + 3, 0
						elseif v == 18 then rep, val = bits(7) + 11, 0 end
						for _ = 1, rep do all[i] = val i += 1 end
					end
					for k = 0, hlit - 1 do lit[k] = all[k] end
					for k = 0, hdist - 1 do dist[k] = all[hlit + k] end
				end
				local lt, dt = tree(lit, hlit), tree(dist, hdist)
				while true do
					local v = decode(lt)
					if v < 256 then put(v)
					elseif v == 256 then break
					else
						local len = LBASE[v - 256] + bits(LEXT[v - 256])
						local d = decode(dt)
						local back = DBASE[d + 1] + bits(DEXT[d + 1])
						for _ = 1, len do put(out[n - back + 1]) end
					end
				end
			end
		until final == 1
		return out
	end
	function Schem.nbt(b, pause)
		local p, seen = 1, 0
		local function u(k)
			local v = 0
			for _ = 1, k do v = v * 256 + assert(b[p], "bad NBT") p += 1 end
			return v
		end
		local function str()
			local len, t = u(2), {}
			for i = 1, len do t[i] = string.char(b[p]) p += 1 end
			return table.concat(t)
		end
		local function value(tag, depth)
			assert(depth < 32, "NBT too deep")
			seen += 1
			if seen % 4000 == 0 and pause then pause() end
			if tag == 1 then return u(1)
			elseif tag == 2 then return u(2)
			elseif tag == 3 then return u(4)
			elseif tag == 4 or tag == 6 then p += 8 return 0
			elseif tag == 5 then p += 4 return 0
			elseif tag == 7 then local len = u(4) local view = { off = p, len = len } p += len return view
			elseif tag == 8 then return str()
			elseif tag == 9 then
				local t, len, list = u(1), u(4), {}
				for i = 1, len do list[i] = value(t, depth + 1) end
				return list
			elseif tag == 10 then
				local c = {}
				while true do
					local t = u(1)
					if t == 0 then return c end
					local name = str()
					c[name] = value(t, depth + 1)
				end
			elseif tag == 11 then p += u(4) * 4 return 0
			elseif tag == 12 then p += u(4) * 8 return 0 end
			error("bad NBT tag " .. tostring(tag))
		end
		assert(u(1) == 10, "not an NBT compound")
		str()
		return value(10, 0)
	end
	-- returns width, height, length, top-down map { name per x + z*width }, solid block count
	function Schem.read(data, pause)
		local b = Schem.gunzip(data, pause)
		local root = Schem.nbt(b, pause)
		root = root.Schematic or root
		local W, H, L = root.Width, root.Height, root.Length
		assert(W and H and L, "no size in schematic")
		assert(W * H * L <= 4000000, "schematic is too large to preview")
		local blocks = root.Blocks
		local top, solid = {}, 0
		local palette, view, names = root.Palette, root.BlockData, {}
		if blocks and blocks.Palette then palette, view = blocks.Palette, blocks.Data end
		if palette and view then
			for name, id in pairs(palette) do names[id] = name end
		else
			view = assert(blocks, "unsupported schematic format")
		end
		local at = view.off
		for i = 0, W * H * L - 1 do
			local id = 0
			if palette then
				local shift = 1
				repeat
					local byte = assert(b[at], "short block data")
					at += 1
					id += (byte % 128) * shift
					shift *= 128
				until byte < 128
			else
				id = b[at]
				at += 1
			end
			local name = palette and names[id] or (id ~= 0 and "id:" .. id or nil)
			if name and not name:match("^minecraft:%a*_?air") and name ~= "minecraft:air" then
				solid += 1
				top[i % (W * L)] = name
			end
			if i % 50000 == 49999 and pause then pause() end
		end
		return W, H, L, top, solid
	end
end
	local function unzip(data, pause)
		local function u(at, k)
			local v = 0
			for i = k - 1, 0, -1 do v = v * 256 + assert(data:byte(at + i), "bad ZIP") end
			return v
		end
		local eocd
		for i = #data - 21, math.max(1, #data - 70000), -1 do
			if data:sub(i, i + 3) == "PK\5\6" then eocd = i break end
		end
		assert(eocd, "not a ZIP archive")
		local files, at = {}, u(eocd + 16, 4) + 1
		for _ = 1, u(eocd + 10, 2) do
			local method, size, nameLen = u(at + 10, 2), u(at + 20, 4), u(at + 28, 2)
			local head = u(at + 42, 4) + 1
			local name = data:sub(at + 46, at + 45 + nameLen)
			files[name] = function()
				local start = head + 30 + u(head + 26, 2) + u(head + 28, 2)
				local body = data:sub(start, start + size - 1)
				if method == 0 then return buffer.fromstring(body) end
				assert(method == 8, "unsupported ZIP method")
				local bytes = Schem.gunzip("\31\139\8\0\0\0\0\0\0\0" .. body, pause, 16000000)
				local out = buffer.create(#bytes)
				for i, v in ipairs(bytes) do buffer.writeu8(out, i - 1, v) end
				return out
			end
			at += 46 + nameLen + u(at + 30, 2) + u(at + 32, 2)
		end
		return files
	end
	function GLB.fromZip(data, decode, pause)
		local files = unzip(data, pause)
		local main
		for name in pairs(files) do
			if name:lower():match("%.gltf$") then main = name end
		end
		assert(main, "no .gltf in archive")
		local doc = decode(buffer.tostring(files[main]()))
		assert(#doc.buffers == 1, "unsupported glTF: several buffers")
		local bin = (main:match("^(.*/)") or "") .. doc.buffers[1].uri
		assert(files[bin], "no geometry file in archive")
		local folder = main:match("^(.*/)") or ""
		doc.loadImage = function(uri)
			local file = files[folder .. uri]
			return file and buffer.tostring(file())
		end
		return GLB.convert(doc, files[bin](), 0, pause)
	end
JPG = {}
function JPG.decode(data, pause, small)
	assert(data:sub(1, 2) == "\255\216", "Not a JPG file")
	local zig = {0,1,8,16,9,2,3,10,17,24,32,25,18,11,4,5,12,19,26,33,40,48,41,34,27,20,13,6,7,14,21,28,35,42,49,56,57,50,43,36,29,22,15,23,30,37,44,51,58,59,52,45,38,31,39,46,53,60,61,54,47,55,62,63}
	local function u16(at) local a, b = data:byte(at, at + 1) return a * 256 + b end
	local qt, dc, ac, comps = {}, {}, {}, {}
	local W, H, hmax, vmax, mcuW, mcuH, progressive, restart = 0, 0, 1, 1, 0, 0, false, 0
	local pos, acc, cnt = 3, 0, 0
	local function bit()
		if cnt == 0 then
			local c = data:byte(pos) or 0
			if c == 255 then
				if data:byte(pos + 1) == 0 then pos += 2 else c = 0 end
			else
				pos += 1
			end
			acc, cnt = c, 8
		end
		cnt -= 1
		return bit32.band(bit32.rshift(acc, cnt), 1)
	end
	local function receive(n)
		local v = 0
		for _ = 1, n do v = v * 2 + bit() end
		return v
	end
	local function extend(v, n)
		if n > 0 and v < 2 ^ (n - 1) then return v - 2 ^ n + 1 end
		return v
	end
	local function symbol(t)
		local code = 0
		for len = 1, 16 do
			code = code * 2 + bit()
			if code <= t.max[len] then return t.values[t.first[len] + code] end
		end
		error("Bad JPG data")
	end
	while pos < #data do
		if data:byte(pos) ~= 255 then
			pos += 1
			continue
		end
		local marker = data:byte(pos + 1)
		if marker == 255 then pos += 1 continue end
		pos += 2
		if marker == 217 then break end
		if marker == 0 or marker == 1 or (marker >= 208 and marker <= 216) then continue end
		local len = u16(pos)
		local at, last = pos + 2, pos + len
		pos = last
		if marker == 219 then
			while at < last do
				local info = data:byte(at)
				at += 1
				local t = {}
				for i = 0, 63 do
					if info >= 16 then t[zig[i + 1]] = u16(at) at += 2 else t[zig[i + 1]] = data:byte(at) at += 1 end
				end
				qt[info % 16] = t
			end
		elseif marker == 196 then
			while at < last do
				local info = data:byte(at)
				local t = { max = {}, first = {}, values = {} }
				local code, k = 0, 0
				for l = 1, 16 do
					local n = data:byte(at + l)
					t.first[l] = k - code
					code += n
					k += n
					t.max[l] = n > 0 and code - 1 or -1
					code *= 2
				end
				for i = 0, k - 1 do t.values[i] = data:byte(at + 17 + i) end
				at += 17 + k
				if info >= 16 then ac[info % 16] = t else dc[info % 16] = t end
			end
		elseif marker == 192 or marker == 193 or marker == 194 then
			progressive = marker == 194
			H, W = u16(at + 1), u16(at + 3)
			assert(W > 0 and H > 0 and W <= 8192 and H <= 8192, "JPG is too large")
			if W > 1600 or H > 1600 then small = true end
			for i = 1, data:byte(at + 5) do
				local p = at + 6 + (i - 1) * 3
				local s = data:byte(p + 1)
				local c = { id = data:byte(p), h = s // 16, v = s % 16, q = data:byte(p + 2), pred = 0 }
				hmax, vmax = math.max(hmax, c.h), math.max(vmax, c.v)
				comps[i] = c
			end
			mcuW, mcuH = math.ceil(W / (8 * hmax)), math.ceil(H / (8 * vmax))
			for _, c in ipairs(comps) do
				c.bw, c.bh = mcuW * c.h, mcuH * c.v
				c.coef = table.create(c.bw * c.bh * (small and 1 or 64), 0)
			end
		elseif marker > 194 and marker <= 207 and marker ~= 196 and marker ~= 200 and marker ~= 204 then
			error("This JPG type is not supported")
		elseif marker == 221 then
			restart = u16(at)
		elseif marker == 218 then
			local list = {}
			for i = 1, data:byte(at) do
				local id, t = data:byte(at + i * 2 - 1), data:byte(at + i * 2)
				for _, c in ipairs(comps) do
					if c.id == id then
						c.dc, c.ac, c.pred = dc[t // 16], ac[t % 16], 0
						table.insert(list, c)
					end
				end
			end
			local p = at + 1 + data:byte(at) * 2
			local Ss, Se, A = data:byte(p), data:byte(p + 1), data:byte(p + 2)
			local Ah, Al = A // 16, A % 16
			if small and Ss > 0 then continue end
			acc, cnt = 0, 0
			local eob, done = 0, 0
			local scale = 2 ^ Al
			local function refine(coef, i)
				local v = coef[i]
				if bit() == 1 and (math.abs(v) // scale) % 2 == 0 then
					coef[i] = v + (v > 0 and scale or -scale)
				end
			end
			local function block(c, bx, by)
				local coef = c.coef
				local base = (by * c.bw + bx) * (small and 1 or 64) + 1
				if not progressive then
					local n = symbol(c.dc)
					c.pred += extend(receive(n), n)
					coef[base] = c.pred
					local k = 1
					while k < 64 do
						local s = symbol(c.ac)
						local r, size = s // 16, s % 16
						if size == 0 then
							if r ~= 15 then break end
							k += 16
						else
							k += r
							local v = extend(receive(size), size)
							if not small then coef[base + zig[k + 1]] = v end
							k += 1
						end
					end
				elseif Ss == 0 then
					if Ah == 0 then
						local n = symbol(c.dc)
						c.pred += extend(receive(n), n)
						coef[base] = c.pred * scale
					elseif bit() == 1 then
						coef[base] += scale
					end
				elseif Ah == 0 then
					if eob > 0 then eob -= 1 return end
					local k = Ss
					while k <= Se do
						local s = symbol(c.ac)
						local r, size = s // 16, s % 16
						if size == 0 then
							if r < 15 then
								eob = 2 ^ r + receive(r) - 1
								break
							end
							k += 16
						else
							k += r
							coef[base + zig[k + 1]] = extend(receive(size), size) * scale
							k += 1
						end
					end
				else
					local k = Ss
					if eob == 0 then
						while k <= Se do
							local s = symbol(c.ac)
							local r, size = s // 16, s % 16
							local new = 0
							if size == 0 then
								if r < 15 then
									eob = 2 ^ r + receive(r)
									break
								end
							else
								new = bit() == 1 and scale or -scale
							end
							while k <= Se do
								local i = base + zig[k + 1]
								if coef[i] ~= 0 then
									refine(coef, i)
								else
									if r == 0 then break end
									r -= 1
								end
								k += 1
							end
							if new ~= 0 and k <= Se then coef[base + zig[k + 1]] = new end
							k += 1
						end
					end
					if eob > 0 then
						while k <= Se do
							local i = base + zig[k + 1]
							if coef[i] ~= 0 then refine(coef, i) end
							k += 1
						end
						eob -= 1
					end
				end
			end
			local function step()
				if restart > 0 and done > 0 and done % restart == 0 then
					cnt, eob = 0, 0
					while pos < #data and not (data:byte(pos) == 255 and data:byte(pos + 1) >= 208 and data:byte(pos + 1) <= 215) do pos += 1 end
					pos += 2
					for _, c in ipairs(list) do c.pred = 0 end
				end
				done += 1
				if done % 300 == 0 and pause then pause() end
			end
			if #list == 1 then
				local c = list[1]
				local nx, ny = math.ceil(math.ceil(W * c.h / hmax) / 8), math.ceil(math.ceil(H * c.v / vmax) / 8)
				for by = 0, ny - 1 do
					for bx = 0, nx - 1 do step() block(c, bx, by) end
				end
			else
				for my = 0, mcuH - 1 do
					for mx = 0, mcuW - 1 do
						step()
						for _, c in ipairs(list) do
							for v = 0, c.v - 1 do
								for h = 0, c.h - 1 do block(c, mx * c.h + h, my * c.v + v) end
							end
						end
					end
				end
			end
		end
	end
	assert(W > 0, "Bad JPG file")
	local cosine = {}
	for x = 0, 7 do
		for u = 0, 7 do cosine[x * 8 + u] = (u == 0 and math.sqrt(0.125) or 0.5) * math.cos((2 * x + 1) * u * math.pi / 16) end
	end
	local size = small and 1 or 8
	for _, c in ipairs(comps) do
		local q = assert(qt[c.q], "Bad JPG tables")
		local stride = c.bw * size
		local plane = table.create(stride * c.bh * size, 0)
		local tmp = table.create(64, 0)
		for by = 0, c.bh - 1 do
			for bx = 0, c.bw - 1 do
				local index = by * c.bw + bx
				if small then
					plane[index + 1] = math.clamp(c.coef[index + 1] * q[0] / 8 + 128, 0, 255)
				else
					local base = index * 64 + 1
					for v = 0, 7 do
						for x = 0, 7 do
							local sum = 0
							for u = 0, 7 do
								local value = c.coef[base + v * 8 + u]
								if value ~= 0 then sum += value * q[v * 8 + u] * cosine[x * 8 + u] end
							end
							tmp[v * 8 + x + 1] = sum
						end
					end
					for y = 0, 7 do
						for x = 0, 7 do
							local sum = 128
							for v = 0, 7 do sum += tmp[v * 8 + x + 1] * cosine[y * 8 + v] end
							plane[(by * 8 + y) * stride + bx * 8 + x + 1] = math.clamp(sum, 0, 255)
						end
					end
				end
			end
			if pause then pause() end
		end
		c.plane, c.stride, c.coef = plane, stride, nil
	end
	local outW, outH = W, H
	if small then outW, outH = math.ceil(W / 8), math.ceil(H / 8) end
	local function sample(c, x, y)
		return c.plane[(y * c.v // vmax) * c.stride + x * c.h // hmax + 1]
	end
	local function byte(v) return math.floor(math.clamp(v, 0, 255) + 0.5) end
	local function pixel(x, y)
		local l = sample(comps[1], x, y)
		if #comps < 3 then l = byte(l) return l, l, l, 255 end
		local cb, cr = sample(comps[2], x, y) - 128, sample(comps[3], x, y) - 128
		return byte(l + 1.402 * cr), byte(l - 0.344136 * cb - 0.714136 * cr), byte(l + 1.772 * cb), 255
	end
	return outW, outH, pixel
end
Formats = { cache = {} }
function Formats.hex(r, g, b)
	local function q(v) return math.clamp(math.floor(v / 17 + 0.5) * 17, 0, 255) end
	return string.format("#%02X%02X%02X", q(r), q(g), q(b))
end
function Formats.write(points, faces, colors, pause)
	local out = {}
	for i, p in ipairs(points) do
		out[#out + 1] = string.format("v %.6f %.6f %.6f", p[1], p[2], p[3])
		if i % 4000 == 0 and pause then pause() end
	end
	local groups, list = {}, {}
	for i, f in ipairs(faces) do
		local key = colors[i] or "#BFBFBF"
		if not groups[key] then
			groups[key] = {}
			table.insert(list, key)
		end
		table.insert(groups[key], f)
	end
	table.sort(list, function(a, b) return #groups[a] > #groups[b] end)
	local function rgb(h) return tonumber(h:sub(2, 3), 16), tonumber(h:sub(4, 5), 16), tonumber(h:sub(6, 7), 16) end
	for i = #list, 25, -1 do
		local r, g, b = rgb(list[i])
		local best, near = math.huge, list[1]
		for k = 1, 24 do
			local x, y, z = rgb(list[k])
			local d = (r - x) ^ 2 + (g - y) ^ 2 + (b - z) ^ 2
			if d < best then best, near = d, list[k] end
		end
		for _, f in ipairs(groups[list[i]]) do table.insert(groups[near], f) end
		list[i] = nil
	end
	for _, key in ipairs(list) do
		out[#out + 1] = "usemtl " .. key
		for i, f in ipairs(groups[key]) do
			out[#out + 1] = "f " .. table.concat(f, " ")
			if i % 4000 == 0 and pause then pause() end
		end
	end
	return table.concat(out, "\n") .. "\n"
end
function Formats.texture(data, gunzip, pause)
	local ok, W, H, pixel = pcall(function()
		if data:sub(1, 2) == "\255\216" then return JPG.decode(data, pause, true) end
		return PNG.decode(data, gunzip, pause)
	end)
	if not ok then return nil end
	return function(u, v)
		return pixel(math.floor((u % 1) * W) % W, math.floor((v % 1) * H) % H)
	end
end
function Formats.stl(data, pause)
	local points, faces, colors, ids = {}, {}, {}, {}
	local function vertex(x, y, z)
		local key = string.format("%.5f %.5f %.5f", x, y, z)
		if not ids[key] then
			table.insert(points, { x, y, z })
			ids[key] = #points
		end
		return ids[key]
	end
	local count = #data >= 84 and string.unpack("<I4", data, 81) or -1
	if 84 + count * 50 == #data then
		assert(count <= 200000, "STL is too large")
		for i = 0, count - 1 do
			local at = 85 + i * 50
			local f = {}
			for k = 1, 3 do f[k] = vertex(string.unpack("<fff", data, at + k * 12)) end
			table.insert(faces, f)
			local c = string.unpack("<I2", data, at + 48)
			if c >= 32768 then
				colors[#faces] = Formats.hex((c // 1024 % 32) * 8.23, (c // 32 % 32) * 8.23, (c % 32) * 8.23)
			end
			if i % 2000 == 0 and pause then pause() end
		end
	else
		local f = {}
		for x, y, z in data:gmatch("vertex%s+(%S+)%s+(%S+)%s+(%S+)") do
			table.insert(f, vertex(tonumber(x), tonumber(y), tonumber(z)))
			if #f == 3 then
				table.insert(faces, f)
				f = {}
				if #faces % 2000 == 0 and pause then pause() end
			end
		end
	end
	assert(#faces > 0, "No triangles in STL")
	return Formats.write(points, faces, colors, pause)
end
function Formats.ply(data, pause)
	local _, stop = data:find("end_header\r?\n")
	assert(data:sub(1, 3) == "ply" and stop, "Not a PLY file")
	local mode = data:match("format%s+(%S+)")
	assert(mode == "ascii" or mode == "binary_little_endian", "This PLY format is not supported")
	local types = { char = "i1", uchar = "B", int8 = "i1", uint8 = "B", short = "i2", ushort = "I2", int16 = "i2", uint16 = "I2",
		int = "i4", uint = "I4", int32 = "i4", uint32 = "I4", float = "f", float32 = "f", double = "d", float64 = "d" }
	local elements = {}
	for line in data:sub(1, stop):gmatch("[^\r\n]+") do
		local w = {}
		for t in line:gmatch("%S+") do table.insert(w, t) end
		if w[1] == "element" then
			table.insert(elements, { name = w[2], count = tonumber(w[3]), props = {} })
		elseif w[1] == "property" then
			local e = elements[#elements]
			if w[2] == "list" then table.insert(e.props, { name = w[5], list = types[w[3]], type = types[w[4]] })
			else table.insert(e.props, { name = w[3], type = types[w[2]], float = w[2]:find("float") or w[2] == "double" }) end
		end
	end
	local at = stop + 1
	local words = mode == "ascii" and data:sub(at):gmatch("%S+") or nil
	local function read(kind)
		if words then return tonumber(words()) end
		local v, nextAt = string.unpack("<" .. kind, data, at)
		at = nextAt
		return v
	end
	local points, faces, colors, tint = {}, {}, {}, {}
	for _, e in ipairs(elements) do
		assert(e.count <= 400000, "PLY is too large")
		for i = 1, e.count do
			local row, unit = {}, 1
			for _, p in ipairs(e.props) do
				if p.list then
					local t = {}
					for k = 1, read(p.list) do t[k] = read(p.type) end
					row[p.name] = t
				else
					row[p.name] = read(p.type)
					if p.name == "red" and p.float then unit = 255 end
				end
			end
			if e.name == "vertex" then
				table.insert(points, { row.x, row.y, row.z })
				if row.red then tint[#points] = { row.red * unit, row.green * unit, row.blue * unit } end
			elseif e.name == "face" then
				local f = row.vertex_indices or row.vertex_index
				for k = 2, #f - 1 do
					local face = { f[1] + 1, f[k] + 1, f[k + 1] + 1 }
					table.insert(faces, face)
					if row.red then
						colors[#faces] = Formats.hex(row.red * unit, row.green * unit, row.blue * unit)
					elseif tint[face[1]] then
						local a, b, c = tint[face[1]], tint[face[2]], tint[face[3]]
						colors[#faces] = Formats.hex((a[1] + b[1] + c[1]) / 3, (a[2] + b[2] + c[2]) / 3, (a[3] + b[3] + c[3]) / 3)
					end
				end
			end
			if i % 2000 == 0 and pause then pause() end
		end
	end
	assert(#faces > 0, "No faces in PLY")
	return Formats.write(points, faces, colors, pause)
end
function Formats.obj(path, data, gunzip, pause)
	local folder = path:match("^(.*[/\\])") or ""
	local library = data:match("mtllib%s+([^\r\n]+)")
	if not library or not isfile(folder .. library) then return data end
	local materials, current = {}, nil
	for line in readfile(folder .. library):gmatch("[^\r\n]+") do
		local key, value = line:match("^%s*(%S+)%s+(.-)%s*$")
		if key == "newmtl" then
			current = { r = 1, g = 1, b = 1 }
			materials[value] = current
		elseif current and key == "Kd" then
			local r, g, b = value:match("(%S+)%s+(%S+)%s+(%S+)")
			current.r, current.g, current.b = tonumber(r) or 1, tonumber(g) or 1, tonumber(b) or 1
		elseif current and key == "map_Kd" and isfile(folder .. value) then
			current.sample = Formats.texture(readfile(folder .. value), gunzip, pause)
		end
	end
	local points, uvs, faces, colors, material = {}, {}, {}, {}, nil
	local n = 0
	for line in data:gmatch("[^\r\n]+") do
		local x, y, z = line:match("^%s*v%s+(%S+)%s+(%S+)%s+(%S+)")
		if x then
			table.insert(points, { tonumber(x), tonumber(y), tonumber(z) })
		elseif line:match("^%s*vt%s") then
			local u, v = line:match("vt%s+(%S+)%s+(%S+)")
			table.insert(uvs, { tonumber(u) or 0, tonumber(v) or 0 })
		elseif line:match("^%s*usemtl%s") then
			material = materials[line:match("usemtl%s+(.-)%s*$")]
		elseif line:match("^%s*f%s") then
			local f, u, v, used = {}, 0, 0, 0
			for part in line:gsub("^%s*f", ""):gmatch("%S+") do
				local i = tonumber(part:match("^[^/]+"))
				local t = tonumber(part:match("^[^/]*/([^/]+)"))
				if i then
					table.insert(f, i < 0 and #points + i + 1 or i)
					local uv = t and uvs[t < 0 and #uvs + t + 1 or t]
					if uv then u, v, used = u + uv[1], v + uv[2], used + 1 end
				end
			end
			if #f >= 3 then
				table.insert(faces, f)
				if material then
					local r, g, b = 255, 255, 255
					if material.sample and used > 0 then r, g, b = material.sample(u / used, 1 - v / used) end
					colors[#faces] = Formats.hex(r * material.r, g * material.g, b * material.b)
				end
			end
		end
		n += 1
		if n % 4000 == 0 and pause then pause() end
	end
	if not next(colors) then return data end
	return Formats.write(points, faces, colors, pause)
end
function Formats.toOBJ(path, data, pause)
	local cache = Formats.cache
	if cache.path == path and cache.data == data then return cache.result end
	local kind = (path:match("%.(%w+)$") or ""):lower()
	local result = data
	if kind == "glb" then result = Formats.glb(data, pause)
	elseif kind == "stl" then result = Formats.stl(data, pause)
	elseif kind == "ply" then result = Formats.ply(data, pause)
	elseif kind == "obj" then result = Formats.obj(path, data, Formats.gunzip, pause) end
	cache.path, cache.data, cache.result = path, data, result
	return result
end

local PNG = {}
function PNG.decode(data, gunzip, pause)
	if data:sub(1, 2) == "\255\216" then return JPG.decode(data, pause) end
	assert(data:sub(1, 8) == "\137PNG\r\n\26\n", "Not a PNG or JPG file")
	local function u32(at)
		local a, b, c, d = data:byte(at, at + 3)
		return ((a * 256 + b) * 256 + c) * 256 + d
	end
	local at, W, H, ctype, palette, alpha, idat = 9, 0, 0, 0, "", "", {}
	while at + 8 <= #data do
		local len, kind = u32(at), data:sub(at + 4, at + 7)
		local body = data:sub(at + 8, at + 7 + len)
		if kind == "IHDR" then
			W, H = u32(at + 8), u32(at + 12)
			local depth, interlace
			depth, ctype, interlace = body:byte(9), body:byte(10), body:byte(13)
			assert(depth == 8 and interlace == 0, "Only 8-bit non-interlaced PNG is supported")
			assert(W > 0 and H > 0 and W <= 1024 and H <= 1024, "Image is larger than 1024x1024")
		elseif kind == "PLTE" then palette = body
		elseif kind == "tRNS" then alpha = body
		elseif kind == "IDAT" then table.insert(idat, body)
		elseif kind == "IEND" then break end
		at += len + 12
	end
	local bpp = assert(({ [0] = 1, [2] = 3, [3] = 1, [4] = 2, [6] = 4 })[ctype], "bad PNG color type")
	local raw = gunzip("\31\139\8\0\0\0\0\0\0\0" .. table.concat(idat):sub(3), pause, 4300000)
	local stride = W * bpp
	assert(#raw >= (stride + 1) * H, "PNG data is truncated")
	local rows, prev, pos = {}, {}, 1
	for y = 1, H do
		local filter, row = raw[pos], {}
		pos += 1
		for i = 1, stride do
			local a, b, c = row[i - bpp] or 0, prev[i] or 0, prev[i - bpp] or 0
			local add = 0
			if filter == 1 then add = a
			elseif filter == 2 then add = b
			elseif filter == 3 then add = (a + b) // 2
			elseif filter == 4 then
				local p = a + b - c
				local pa, pb, pc = math.abs(p - a), math.abs(p - b), math.abs(p - c)
				add = (pa <= pb and pa <= pc) and a or (pb <= pc and b or c)
			end
			row[i] = (raw[pos] + add) % 256
			pos += 1
		end
		rows[y], prev = row, row
		if y % 40 == 0 and pause then pause() end
	end
	local function pixel(x, y) -- 0-based, returns r, g, b, a
		local row, i = rows[y + 1], x * bpp + 1
		if ctype == 2 then return row[i], row[i + 1], row[i + 2], 255 end
		if ctype == 6 then return row[i], row[i + 1], row[i + 2], row[i + 3] end
		if ctype == 0 then return row[i], row[i], row[i], 255 end
		if ctype == 4 then return row[i], row[i], row[i], row[i + 1] end
		local n = row[i]
		return palette:byte(n * 3 + 1), palette:byte(n * 3 + 2), palette:byte(n * 3 + 3), alpha:byte(n + 1) or 255
	end
	return W, H, pixel
end
-- shrink to `width` pixels, reduce colors, merge equal pixels into rectangles
Formats.gunzip = Schem.gunzip
function Formats.glb(data, pause)
	local function decode(t) return game:GetService("HttpService"):JSONDecode(t) end
	return (GLB.toOBJ(data, decode, pause))
end
-- Геометризация фото: картинка собирается из полупрозрачных повёрнутых прямоугольников.
-- Каждый шаг: случайные кандидаты, затем подгонка лучшего мелкими изменениями.
-- Возвращает { { cx, cy, w, h, angle, r, g, b, alpha, level }, ... }, ширину и высоту холста.
function PNG.shapes(W, H, pixel, count, alpha, pause)
	local k = math.min(1, 96 / math.max(W, H))
	local w, h = math.max(1, math.floor(W * k + 0.5)), math.max(1, math.floor(H * k + 0.5))
	local tr, tg, tb, mask = {}, {}, {}, {}
	local sr, sg, sb, n = 0, 0, 0, 0
	for y = 0, h - 1 do
		for x = 0, w - 1 do
			local x0, y0 = x * W // w, y * H // h
			local x1, y1 = math.max(x0 + 1, (x + 1) * W // w), math.max(y0 + 1, (y + 1) * H // h)
			local r, g, b, a, seen = 0, 0, 0, 0, 0
			for py = y0, y1 - 1 do
				for px = x0, x1 - 1 do
					local pr, pg, pb, pa = pixel(px, py)
					r, g, b, a = r + pr * pa, g + pg * pa, b + pb * pa, a + pa
					seen += 1
				end
			end
			if a / seen >= 128 then
				local i = y * w + x + 1
				tr[i], tg[i], tb[i], mask[i] = r / a, g / a, b / a, true
				sr, sg, sb, n = sr + r / a, sg + g / a, sb + b / a, n + 1
			end
		end
		if y % 8 == 7 and pause then pause() end
	end
	if n == 0 then return {}, w, h end
	local out, cr, cg, cb, depth = {}, {}, {}, {}, {}
	local br, bg, bb = sr / n, sg / n, sb / n
	for i = 1, w * h do cr[i], cg[i], cb[i], depth[i] = br, bg, bb, 0 end
	local opaque = n == w * h
	if opaque then
		out[1] = { w / 2, h / 2, w, h, 0, br, bg, bb, 1, 0 }
	end

	-- отрезки строк внутри повёрнутого прямоугольника
	local function spans(s, fn)
		local cx, cy, hw, hh = s[1], s[2], s[3] / 2, s[4] / 2
		local c, si = math.cos(s[5]), math.sin(s[5])
		local ey = math.abs(si) * hw + math.abs(c) * hh
		for y = math.max(0, math.ceil(cy - ey - 0.5)), math.min(h - 1, math.floor(cy + ey - 0.5)) do
			local dy = y + 0.5 - cy
			local lo, hi = -math.huge, math.huge
			if math.abs(c) > 1e-6 then
				local a, b = (-hw - dy * si) / c, (hw - dy * si) / c
				lo, hi = math.max(lo, math.min(a, b)), math.min(hi, math.max(a, b))
			elseif math.abs(dy * si) > hw then
				continue
			end
			if math.abs(si) > 1e-6 then
				local a, b = (dy * c - hh) / si, (dy * c + hh) / si
				lo, hi = math.max(lo, math.min(a, b)), math.min(hi, math.max(a, b))
			elseif math.abs(dy * c) > hh then
				continue
			end
			local x0, x1 = math.max(0, math.ceil(cx + lo - 0.5)), math.min(w - 1, math.floor(cx + hi - 0.5))
			if x1 >= x0 then fn(y * w + x0 + 1, y * w + x1 + 1) end
		end
	end

	-- лучший цвет фигуры и насколько уменьшится ошибка (чем меньше, тем лучше)
	local function score(s)
		local m, bad = 0, false
		local dr, dg, db, pr, pg, pb = 0, 0, 0, 0, 0, 0
		local qr, qg, qb, er, eg, eb = 0, 0, 0, 0, 0, 0
		spans(s, function(i0, i1)
			for i = i0, i1 do
				if mask[i] then
					local r, g, b = cr[i], cg[i], cb[i]
					local x, y, z = tr[i] - r, tg[i] - g, tb[i] - b
					m += 1
					dr += x dg += y db += z
					pr += r pg += g pb += b
					qr += r * r qg += g * g qb += b * b
					er += x * r eg += y * g eb += z * b
				else
					bad = true -- не вылезаем на прозрачные пиксели
				end
			end
		end)
		if m == 0 or bad then return math.huge end
		local function channel(d, p, q, e)
			local c = math.clamp((d + alpha * p) / (alpha * m), 0, 255)
			return c, alpha * alpha * (m * c * c - 2 * c * p + q) - 2 * alpha * (c * d - e)
		end
		local r, a = channel(dr, pr, qr, er)
		local g, b2 = channel(dg, pg, qg, eg)
		local b, c2 = channel(db, pb, qb, eb)
		return a + b2 + c2, r, g, b
	end

	if not opaque then alpha = 1 end -- у картинок с прозрачным фоном фигуры плотные
	if not opaque then
		-- незакрытый пиксель считаем сильной ошибкой, иначе однотонные участки останутся дырами
		for i in pairs(mask) do
			cr[i], cg[i], cb[i] = tr[i] < 128 and 255 or 0, tg[i] < 128 and 255 or 0, tb[i] < 128 and 255 or 0
		end
	end
	local rng = Random.new(1)
	local function random(limit)
		return { rng:NextNumber(0, w), rng:NextNumber(0, h),
			rng:NextNumber(1, limit), rng:NextNumber(1, limit), rng:NextNumber(0, math.pi) }
	end
	local function mutate(s)
		local t = table.clone(s)
		local i = rng:NextInteger(1, 5)
		local d = rng:NextNumber(-1, 1)
		if i == 1 then t[1] = math.clamp(t[1] + d * w / 8, 0, w)
		elseif i == 2 then t[2] = math.clamp(t[2] + d * h / 8, 0, h)
		elseif i == 3 then t[3] = math.clamp(t[3] + d * w / 6, 1, w * 1.2)
		elseif i == 4 then t[4] = math.clamp(t[4] + d * h / 6, 1, h * 1.2)
		else t[5] += d * 0.5 end
		return t
	end

	local misses = 0
	while #out < count and misses < 30 do
		-- сначала крупные фигуры, потом всё мельче
		local limit = math.max(4, math.max(w, h) * (1 - #out / count) ^ 2)
		local best, bs, r, g, b = nil, -100, 0, 0, 0 -- мелочь почти без эффекта не берём
		for _ = 1, 60 do
			local s = random(limit)
			local v, x, y, z = score(s)
			if v < bs then best, bs, r, g, b = s, v, x, y, z end
		end
		if best then
			local fails = 0
			while fails < 40 do
				local s = mutate(best)
				local v, x, y, z = score(s)
				if v < bs then best, bs, r, g, b, fails = s, v, x, y, z, 0 else fails += 1 end
			end
			local level = 0
			spans(best, function(i0, i1)
				for i = i0, i1 do level = math.max(level, depth[i]) end
			end)
			level += 1
			spans(best, function(i0, i1)
				for i = i0, i1 do
					depth[i] = level
					cr[i] += (r - cr[i]) * alpha
					cg[i] += (g - cg[i]) * alpha
					cb[i] += (b - cb[i]) * alpha
				end
			end)
			out[#out + 1] = { best[1], best[2], best[3], best[4], best[5], r, g, b, alpha, level }
			misses = 0
		else
			misses += 1
		end
		if pause then pause(#out) end
	end
	return out, w, h
end
function PNG.rects(W, H, pixel, width, levels, pause)
	local w = math.clamp(width, 1, W)
	local h = math.max(1, math.floor(H * w / W + 0.5))
	local grid = {}
	local step = 255 / (levels - 1)
	for y = 0, h - 1 do
		for x = 0, w - 1 do
			local x0, y0 = x * W // w, y * H // h
			local x1, y1 = math.max(x0 + 1, (x + 1) * W // w), math.max(y0 + 1, (y + 1) * H // h)
			local r, g, b, a, n, seen = 0, 0, 0, 0, 0, 0
			for py = y0, y1 - 1 do
				for px = x0, x1 - 1 do
					local pr, pg, pb, pa = pixel(px, py)
					r, g, b, a = r + pr * pa, g + pg * pa, b + pb * pa, a + pa
					seen += 1
				end
			end
			if a / seen >= 128 then
				local function q(v) return math.floor(math.floor(v / a / step + 0.5) * step + 0.5) end
				grid[y * w + x] = q(r) * 65536 + q(g) * 256 + q(b)
			end
		end
		if y % 8 == 7 and pause then pause() end
	end
	local out, used = {}, {}
	for y = 0, h - 1 do
		for x = 0, w - 1 do
			local i = y * w + x
			local color = grid[i]
			if color and not used[i] then
				local rw = 1
				while x + rw < w and grid[i + rw] == color and not used[i + rw] do rw += 1 end
				local rh = 1
				while y + rh < h do
					local ok = true
					for k = 0, rw - 1 do
						local j = i + rh * w + k
						if grid[j] ~= color or used[j] then ok = false break end
					end
					if not ok then break end
					rh += 1
				end
				for dy = 0, rh - 1 do
					for dx = 0, rw - 1 do used[i + dy * w + dx] = true end
				end
				table.insert(out, { x, y, rw, rh, color })
			end
		end
	end
	return out, w, h
end
	local DIR = "balkon_catalog"
	local function pause() RunService.Heartbeat:Wait() end
	local function enc(s) return HttpService:UrlEncode(s) end
	local function get(url)
		local ok, data = pcall(function() return game:HttpGet(url) end)
		if not ok then error("Request failed: " .. tostring(data), 0) end
		return data
	end
	local function json(url) return HttpService:JSONDecode(get(url)) end
	local function sender() return request or http_request or (syn and syn.request) or (http and http.request) end
	local function bytes(url)
		local send = sender()
		if send then
			local ok, res = pcall(send, { Url = url, Method = "GET" })
			if ok and (res.StatusCode or res.Status) == 200 and res.Body then return res.Body end
		end
		return get(url)
	end
	local function path(name)
		assert(writefile, "File functions unavailable!")
		if makefolder and isfolder and not isfolder(DIR) then makefolder(DIR) end
		local clean = name:gsub("[^%w%-_%.]", "_")
		return (isfolder and DIR .. "/" or "") .. clean
	end
	local function raw(repo, file)
		return "https://raw.githubusercontent.com/" .. repo .. "/HEAD/" .. file:gsub("[^%w%-_%./]", function(c) return string.format("%%%02X", c:byte()) end)
	end

	-- Sketchfab: общий загрузчик для SEARCH и CATALOGS
	function Look.sketchfabUid(text)
		local rest = text:gsub("^%s+", ""):gsub("%s+$", ""):gsub("[?#].*$", ""):gsub("^[Hh][Tt][Tt][Pp][Ss]?://", ""):gsub("^www%.", "")
		local link = rest:match("^sketchfab%.com/(.-)/?$")
		if not link then return nil end
		link = link:gsub("/embed$", "")
		local uid = link:match("^models/(%x+)$") or link:match("^3d%-models/[^/]-%-(%x+)$") or link:match("^3d%-models/(%x+)$")
		return uid and #uid == 32 and uid:lower() or nil
	end
	local function statusError(code)
		if code == 401 then error("Sketchfab rejected the token (401)", 0) end
		if code == 403 then error("Download not allowed for this model or account (403)", 0) end
		if code == 404 then error("Model not found or not downloadable (404)", 0) end
		if code == 429 then error("Sketchfab rate limit (429): wait and try again", 0) end
		if code ~= 200 then error("Sketchfab error " .. tostring(code), 0) end
	end
	function Look.sketchfabInfo(uid)
		local url = "https://api.sketchfab.com/v3/models/" .. uid
		local send = sender()
		if not send then return json(url) end
		local res = send({ Url = url, Method = "GET" })
		statusError(res.StatusCode or res.Status)
		return HttpService:JSONDecode(res.Body)
	end
	local function validOBJ(obj)
		if type(obj) ~= "string" then return false end
		local text = "\n" .. obj
		return text:find("\nv ", 1, true) ~= nil and text:find("\nf ", 1, true) ~= nil
	end
	-- возвращает { obj, tris, note }; say(text) пишет статус, wait() даёт кадр и отмену
	function Look.sketchfabFetch(uid, token, say, wait)
		token = token:gsub("%s", "")
		if token == "" then error("Paste your API token (sketchfab.com/settings/password)", 0) end
		local cached = path("sf_" .. uid .. ".obj")
		if isfile and readfile and isfile(cached) then
			local obj = readfile(cached)
			if validOBJ(obj) then
				local _, tris = ("\n" .. obj):gsub("\nf ", "")
				return { obj = obj, tris = tris, note = string.format("cached OBJ, %.1f MB", #obj / 1048576) }
			end
		end
		local send = sender()
		if not send then error("Your executor has no request() function", 0) end
		say("Asking Sketchfab for download...")
		local res = send({ Url = "https://api.sketchfab.com/v3/models/" .. uid .. "/download", Method = "GET",
			Headers = { Authorization = "Token " .. token } })
		statusError(res.StatusCode or res.Status)
		wait()
		local links = HttpService:JSONDecode(res.Body)
		local link = links.glb or links.gltf
		if not link then error("No GLB/glTF download for this model", 0) end
		if (link.size or 0) >= 25000000 then error(string.format("Model file is over 25 MB (%.1f MB)", link.size / 1048576), 0) end
		local note = string.format("%s, %s", links.glb and "GLB" or "glTF ZIP",
			link.size and string.format("%.1f MB", link.size / 1048576) or "size unknown")
		say("Downloading: " .. note)
		local data = bytes(link.url)
		wait()
		local binary = data:sub(1, 4) == "glTF"
		if not binary and data:sub(1, 4) ~= "PK\3\4" then error("Download is not a model file (error page?)", 0) end
		say("Converting: " .. note)
		local function decode(t) return HttpService:JSONDecode(t) end
		local obj, tris
		if binary then obj, tris = GLB.toOBJ(data, decode, wait)
		else obj, tris = GLB.fromZip(data, decode, wait) end
		if not validOBJ(obj) then error("No vertices or faces in the model", 0) end
		if writefile then pcall(writefile, cached, obj) end
		return { obj = obj, tris = tris, note = note }
	end

	function Look.catalog(page)
		local TYPES = { "3D MODELS", "ROBLOX STORE", "MINECRAFT", "IMAGES" }
		local HINTS = { "Sketchfab link or search", "search or asset ID", "name, owner/repo or .schem URL", "Unsplash search, .png link or file" }
		local kind, token, chosen = 1, 0, nil
		local query = input(page, UDim2.fromOffset(8, 36), UDim2.new(1, -96, 0, 26), "", HINTS[1])
		local list = scroller(page, UDim2.fromOffset(8, 68), UDim2.new(0.5, -12, 1, -76))
		local side = frame(page, UDim2.new(0.5, 4, 0, 68), UDim2.new(0.5, -12, 1, -76))
		local view = frame(side, UDim2.fromOffset(8, 8), UDim2.new(1, -16, 1, -112), Neon.dark)
		view.ClipsDescendants = true
		local info = label(side, "Type a query and press SEARCH", UDim2.new(0, 8, 1, -100), UDim2.new(1, -16, 0, 56), 9, Neon.green)
		info.TextWrapped = true
		local keyBox = input(page, UDim2.fromOffset(8, 68), UDim2.new(0.5, -12, 0, 24), "", "Unsplash Access Key")
		keyBox.Visible = false
		pcall(function() keyBox.Text = readfile("balkon_unsplash.txt") end)
		keyBox.FocusLost:Connect(function() if writefile then pcall(writefile, "balkon_unsplash.txt", keyBox.Text) end end)
		local tokenBox = input(page, UDim2.fromOffset(8, 68), UDim2.new(0.5, -12, 0, 24), "", "Sketchfab API token (for LOAD)")
		tokenBox.TextTruncate = Enum.TextTruncate.AtEnd
		pcall(function() tokenBox.Text = readfile("balkon_sketchfab.txt") end)
		tokenBox.FocusLost:Connect(function() if writefile then pcall(writefile, "balkon_sketchfab.txt", tokenBox.Text) end end)

		local photo = nil -- function returning PNG bytes of the chosen picture
		local widthBox = input(page, UDim2.fromOffset(8, 96), UDim2.new(0.25, -10, 0, 24), "64", "width px")
		local sizeBox = input(page, UDim2.new(0.25, 4, 0, 96), UDim2.new(0.25, -8, 0, 24), "0.25", "studs per px")
		widthBox.Visible, sizeBox.Visible = false, false
		local photoBlock, shapeMode = defaultMaterial, false
		local countBox = input(page, UDim2.new(0.25, 4, 0, 152), UDim2.new(0.25, -8, 0, 24), "300", "shapes (50-3000)")
		countBox.Visible = false
		local styleButton
		styleButton = button(page, "STYLE: PIXELS", UDim2.fromOffset(8, 152), UDim2.new(0.25, -10, 0, 24), Neon.panel2, function()
			shapeMode = not shapeMode
			styleButton.Text = shapeMode and "STYLE: SHAPES" or "STYLE: PIXELS"
		end)
		styleButton.Visible = false
		local blockMenu = scroller(page, UDim2.fromOffset(8, 152), UDim2.new(0.5, -12, 1, -160))
		blockMenu.Visible, blockMenu.ZIndex = false, 1000
		local blockButton
		blockButton = button(page, "BLOCK: " .. photoBlock, UDim2.fromOffset(8, 124), UDim2.new(0.5, -12, 0, 24), Neon.panel2, function()
			blockMenu.Visible = not blockMenu.Visible
			if not blockMenu.Visible then return end
			clearMenu(blockMenu)
			for _, material in ipairs(materials) do
				menuItem(blockMenu, material, function()
					photoBlock = material
					blockButton.Text = "BLOCK: " .. material
					blockMenu.Visible = false
				end)
			end
		end)
		blockButton.Visible = false

		local function run(fn)
			token += 1
			local mine = token
			task.spawn(function()
				local ok, err = pcall(fn, function() return mine == token and page.Parent ~= nil end)
				if not ok and mine == token then info.Text, info.TextTruncate = "Error: " .. tostring(err):gsub("^.-:%d+: ", ""), Enum.TextTruncate.AtEnd warn("[BALKON] " .. tostring(err)) end
			end)
		end
		local function reset()
			view:ClearAllChildren()
			corner(view, 6)
			chosen, photo = nil, nil
		end
		local function item(text, thumb, preview, load)
			local b = button(list, "", UDim2.new(), UDim2.new(1, -6, 0, thumb and 48 or 26), Neon.panel2)
			if thumb then
				new("ImageLabel", { BackgroundTransparency = 1, Position = UDim2.fromOffset(2, 2), Size = UDim2.fromOffset(44, 44), Image = thumb }, b)
			end
			local t = label(b, text, UDim2.fromOffset(thumb and 52 or 8, 0), UDim2.new(1, thumb and -56 or -12, 1, 0), 9)
			t.TextTruncate = Enum.TextTruncate.AtEnd
			b.MouseButton1Click:Connect(function()
				reset()
				chosen = load
				info.Text = text
				run(preview)
			end)
			return b
		end
		local function image(id)
			return new("ImageLabel", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Image = id, ScaleType = Enum.ScaleType.Fit }, view)
		end
		local function viewport(model)
			local frameView = new("ViewportFrame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1),
				Ambient = Color3.fromRGB(180, 180, 190), LightColor = Color3.new(1, 1, 1) }, view)
			local camera = new("Camera", { FieldOfView = 40 }, frameView)
			frameView.CurrentCamera = camera
			model.Parent = frameView
			local cf, size = model:GetBoundingBox()
			local far = size.Magnitude * 1.4 + 1
			task.spawn(function()
				local a = 0
				while frameView.Parent and page.Parent do
					a += RunService.Heartbeat:Wait() * 0.6
					camera.CFrame = CFrame.lookAt(cf.Position + Vector3.new(math.sin(a) * far, far * 0.4, math.cos(a) * far), cf.Position)
				end
			end)
		end

		local function wireframe(text, alive)
				local v, edges = {}, {}
				for line in text:gmatch("[^\r\n]+") do
					local x, y, z = line:match("^v%s+(%S+)%s+(%S+)%s+(%S+)")
					if x then
						table.insert(v, Vector3.new(tonumber(x), tonumber(y), tonumber(z)))
					elseif line:match("^f%s") then
						local f = {}
						for index in line:sub(2):gmatch("%s+(%-?%d+)[%d/%-]*") do
							local n = tonumber(index)
							table.insert(f, n < 0 and #v + n + 1 or n)
						end
						for i = 1, #f do table.insert(edges, { f[i], f[i % #f + 1] }) end
					end
					if #v % 3000 == 2999 then pause() end
				end
				if not alive() then return nil end
				local low, high = Vector3.one * math.huge, -Vector3.one * math.huge
				for _, p in ipairs(v) do low, high = low:Min(p), high:Max(p) end
				local scale = 10 / math.max((high - low).Magnitude, 1e-6)
				local model = Instance.new("Model")
				for i = 1, #edges, math.max(1, math.floor(#edges / 900)) do
					local a, b = v[edges[i][1]], v[edges[i][2]]
					if a and b and (b - a).Magnitude > 0 then
						new("Part", { Anchored = true, Material = Enum.Material.SmoothPlastic, Color = Color3.fromRGB(120, 200, 255),
							Size = Vector3.new(0.05, 0.05, (b - a).Magnitude * scale),
							CFrame = CFrame.lookAt((a + b) / 2 * scale, b * scale) }, model)
					end
				end
				view:ClearAllChildren()
				corner(view, 6)
				viewport(model)
			return #v
		end

		local function triangles(text)
			local v, t = {}, {}
			local n = 0
			for line in text:gmatch("[^\r\n]+") do
				local x, y, z = line:match("^v%s+(%S+)%s+(%S+)%s+(%S+)")
				if x then
					table.insert(v, Vector3.new(tonumber(x), tonumber(y), tonumber(z)))
				elseif line:match("^f%s") then
					local f = {}
					for index in line:sub(2):gmatch("%s+(%-?%d+)[%d/%-]*") do
						local i = tonumber(index)
						table.insert(f, i < 0 and #v + i + 1 or i)
					end
					for k = 2, #f - 1 do table.insert(t, { f[1], f[k], f[k + 1] }) end
				end
				n += 1
				if n % 3000 == 0 then pause() end
			end
			return v, t
		end

		local function fitted(v, t, limit)
			local low, high = Vector3.one * math.huge, -Vector3.one * math.huge
			for _, p in ipairs(v) do low, high = low:Min(p), high:Max(p) end
			local scale, middle = 10 / math.max((high - low).X, (high - low).Y, (high - low).Z, 1e-6), (low + high) / 2
			local points = {}
			for i, p in ipairs(v) do points[i] = (p - middle) * scale end
			if #t <= limit then return points, t end
			return simplify(points, t, limit / #t * 100)
		end

		local function wedge(model, size, cf)
			local w = Instance.new("WedgePart")
			w.Anchored, w.Material, w.Color = true, Enum.Material.SmoothPlastic, Color3.fromRGB(190, 200, 215)
			w.Size, w.CFrame = size, cf
			w.Parent = model
		end

		local function triangle(model, a, b, c)
			local ab, ac, bc = b - a, c - a, c - b
			local abd, acd, bcd = ab:Dot(ab), ac:Dot(ac), bc:Dot(bc)
			if abd > acd and abd > bcd then c, a = a, c
			elseif acd > bcd and acd > abd then a, b = b, a end
			ab, ac, bc = b - a, c - a, c - b
			local normal = ac:Cross(ab)
			if normal.Magnitude < 1e-8 then return end
			local right = normal.Unit
			local up, back = bc:Cross(right).Unit, bc.Unit
			local height = math.abs(ab:Dot(up))
			wedge(model, Vector3.new(0.02, height, math.abs(ab:Dot(back))), CFrame.fromMatrix((a + b) / 2, right, up, back))
			wedge(model, Vector3.new(0.02, height, math.abs(ac:Dot(back))), CFrame.fromMatrix((a + c) / 2, -right, up, -back))
		end

		local function orbit(parent, model, zindex)
			local holder = new("Frame", { BackgroundColor3 = Color3.fromRGB(28, 30, 40), BorderSizePixel = 0, Size = UDim2.fromScale(1, 1), ZIndex = zindex }, parent)
			local frameView = new("ViewportFrame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Active = true, ZIndex = zindex,
				Ambient = Color3.fromRGB(110, 110, 125), LightColor = Color3.new(1, 1, 1), LightDirection = Vector3.new(-1, -2, -1) }, holder)
			local camera = new("Camera", { FieldOfView = 40 }, frameView)
			frameView.CurrentCamera = camera
			model.Parent = frameView
			local cf, size = model:GetBoundingBox()
			local yaw, pitch, zoom = 0.6, 0.35, 1
			local held, last, idle = nil, nil, 0
			local function aim()
				local far = (size.Magnitude * 1.3 + 1) * zoom
				local dir = Vector3.new(math.sin(yaw) * math.cos(pitch), math.sin(pitch), math.cos(yaw) * math.cos(pitch))
				camera.CFrame = CFrame.lookAt(cf.Position + dir * far, cf.Position)
			end
			local links = {}
			table.insert(links, frameView.InputBegan:Connect(function(i)
				if isPointer(i) then held, last = i, i.Position end
			end))
			table.insert(links, UserInputService.InputChanged:Connect(function(i)
				if i.UserInputType == Enum.UserInputType.MouseWheel then
					local at, p, s = UserInputService:GetMouseLocation() - game:GetService("GuiService"):GetGuiInset(), frameView.AbsolutePosition, frameView.AbsoluteSize
					if at.X >= p.X and at.Y >= p.Y and at.X <= p.X + s.X and at.Y <= p.Y + s.Y then
						zoom = math.clamp(zoom - i.Position.Z * 0.1, 0.3, 3)
					end
				elseif held and (i == held or (held.UserInputType == Enum.UserInputType.MouseButton1 and i.UserInputType == Enum.UserInputType.MouseMovement)) then
					local d = i.Position - last
					last = i.Position
					yaw -= d.X * 0.012
					pitch = math.clamp(pitch + d.Y * 0.012, -1.4, 1.4)
					idle = 0
				end
			end))
			table.insert(links, UserInputService.InputEnded:Connect(function(i)
				if held and (i == held or i.UserInputType == held.UserInputType) then held, idle = nil, 0 end
			end))
			table.insert(links, RunService.Heartbeat:Connect(function(dt)
				if not held then
					idle += dt
					if idle > 2 then yaw += dt * 0.5 end
				end
				aim()
			end))
			holder.Destroying:Connect(function()
				for _, c in ipairs(links) do c:Disconnect() end
			end)
			for k, data in ipairs({ { "+", 0.8 }, { "-", 1.25 } }) do
				local b = button(holder, data[1], UDim2.new(1, -26, 0, 4 + (k - 1) * 26), UDim2.fromOffset(22, 22), Neon.panel2, function()
					zoom = math.clamp(zoom * data[2], 0.3, 3)
				end)
				b.TextSize, b.ZIndex = 14, zindex + 1
			end
			aim()
			return holder
		end

		local function fullscreen(build)
			local over = new("TextButton", { Text = "", AutoButtonColor = false, BackgroundColor3 = Color3.fromRGB(10, 10, 16), BorderSizePixel = 0,
				Size = UDim2.fromScale(1, 1), ZIndex = 40 }, page)
			local stage = new("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(4, 32), Size = UDim2.new(1, -8, 1, -36), ZIndex = 41 }, over)
			build(stage, 42)
			local close = button(over, "X", UDim2.new(1, -32, 0, 4), UDim2.fromOffset(26, 24), Neon.purple, function() over:Destroy() end)
			close.TextSize, close.ZIndex = 12, 45
		end

		local function show(asset, model)
			view:ClearAllChildren()
			corner(view, 6)
			local mode = model and "3D" or "PHOTO"
			local body = new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) }, view)
			local function draw(target, z)
				if mode == "3D" then
					orbit(target, model:Clone(), z)
				else
					new("ImageLabel", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Image = asset, ScaleType = Enum.ScaleType.Fit, ZIndex = z }, target)
				end
			end
			draw(body, 2)
			local big = button(view, "FULL", UDim2.new(0, 4, 0, 4), UDim2.fromOffset(40, 22), Neon.panel2, function() fullscreen(draw) end)
			big.ZIndex = 6
			if asset and model then
				local swap
				swap = button(view, "PHOTO", UDim2.new(0, 48, 0, 4), UDim2.fromOffset(48, 22), Neon.panel2, function()
					mode = mode == "3D" and "PHOTO" or "3D"
					swap.Text = mode == "3D" and "PHOTO" or "3D"
					body:ClearAllChildren()
					draw(body, 2)
				end)
				swap.ZIndex = 6
			end
		end

		local function countEdges(v, t)
			local ids, map, total = {}, {}, 0
			for i, p in ipairs(v) do
				local key = string.format("%.4f %.4f %.4f", p.X, p.Y, p.Z)
				if not ids[key] then ids[key] = i end
				map[i] = ids[key]
				if i % 5000 == 0 then pause() end
			end
			local seen = {}
			for n, f in ipairs(t) do
				for k = 1, 3 do
					local a, b = map[f[k]], map[f[k % 3 + 1]]
					if a and b and a ~= b then
						local key = math.min(a, b) * 1000000 + math.max(a, b)
						if not seen[key] then
							seen[key] = true
							total += 1
						end
					end
				end
				if n % 5000 == 0 then pause() end
			end
			return total
		end

		local function solid(text, alive)
			local v, t = triangles(text)
			local edges = countEdges(v, t)
			local points, faces = fitted(v, t, 12000)
			local model = Instance.new("Model")
			for i, f in ipairs(faces) do
				local a, b, c = points[f[1]], points[f[2]], points[f[3]]
				if a and b and c then triangle(model, a, b, c) end
				if i % 300 == 0 then pause() end
				if i >= 12500 then break end
			end
			if not alive() or #model:GetChildren() == 0 then model:Destroy() return nil end
			return model, edges
		end

		-- 3D models (GitHub + built-in test models)
		local function objItem(name, url)
			local cache
			local function fetch()
				cache = cache or get(url)
				assert(("\n" .. cache):find("\nv "), "Not an OBJ file")
				return cache
			end
			item(name, nil, function(alive)
				info.Text = "Loading preview..."
				local text = fetch()
				local count = wireframe(text, alive)
				if not count then return end
				info.Text = string.format("%s\n%d vertices (wireframe preview). LOAD selects it in the .OBJ tab.", name, count)
			end, function()
				local file = path(name .. ".obj")
				writefile(file, fetch())
				selectedFile, FileBtn.Text = file, name
				info.Text = "Saved and selected: " .. file .. "\nOpen .OBJ and press PREVIEW"
			end)
		end
		local BUILTIN = { "cow", "suzanne", "alligator", "teapot", "stanford-bunny", "fandisk", "beetle", "homer", "cheburashka", "woody", "spot", "rocker-arm" }

		-- Sketchfab
		local setLayout
		local gallery = new("ScrollingFrame", { Position = UDim2.fromOffset(8, 96), Size = UDim2.new(1, -16, 1, -104), BackgroundColor3 = Color3.fromRGB(232, 232, 232),
			BorderSizePixel = 0, ScrollBarThickness = 4, CanvasSize = UDim2.new(), Visible = false }, page)
		corner(gallery, 6)
		local grid = new("UIGridLayout", { CellPadding = UDim2.fromOffset(6, 6), SortOrder = Enum.SortOrder.LayoutOrder }, gallery)
		new("UIPadding", { PaddingTop = UDim.new(0, 6), PaddingLeft = UDim.new(0, 6) }, gallery)
		local function fit()
			local width = gallery.AbsoluteSize.X - 18
			if width <= 0 then return end
			local main = gallery
			while main and not main:FindFirstChildOfClass("UIScale") do main = main.Parent end
			local scaler = main and main:FindFirstChildOfClass("UIScale")
			width /= scaler and scaler.Scale > 0 and scaler.Scale or 1
			local columns = width < 300 and 2 or 3
			local cell = math.floor((width - (columns - 1) * 6) / columns)
			grid.CellSize = UDim2.fromOffset(cell, math.floor(cell * 0.5625) + 44)
		end
		gallery:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
		gallery.AutomaticCanvasSize = Enum.AutomaticSize.Y
		local queue, workers, order = {}, 0, 0
		local function fillThumbs()
			while workers < 4 and #queue > 0 do
				workers += 1
				task.spawn(function()
					while #queue > 0 and page.Parent do
						local p = table.remove(queue, 1)
						if p.row.Parent then
							local ok, asset = pcall(p.picture)
							if not (ok and asset) and p.row.Parent then
								task.wait(1)
								ok, asset = pcall(p.picture)
							end
							if p.row.Parent then
								if ok and asset then
									p.icon.Image = asset
									p.wait.Text = "Loading picture..."
									task.spawn(function()
										for _ = 1, 50 do
											if p.icon.IsLoaded or not p.row.Parent then break end
											task.wait(0.2)
										end
										p.wait.Visible = not p.icon.IsLoaded
										if not p.icon.IsLoaded then p.wait.Text = "Picture not shown by Roblox" end
									end)
								else
									p.wait.Text = "No picture"
								end
							end
						end
					end
					workers -= 1
				end)
			end
		end
		local function sketchfabItem(uid, name, thumbs, auto, details, stats)
			local cache, mesh, edges
			local function fetch()
				if cache then return cache end
				cache = Look.sketchfabFetch(uid, tokenBox.Text, function(text) info.Text = text end, pause)
				return cache
			end
			local function picture()
				if not thumbs or not getcustomasset then return nil end
				local function png(data) return data:sub(1, 4) == "\137PNG" end
				local file = path("sf_" .. uid .. "_v2.png")
				if isfile and isfile(file) and png(readfile(file)) then return getcustomasset(file) end
				local ok, data = pcall(bytes, "https://images.weserv.nl/?url=" .. enc((thumbs:gsub("^https?://", ""))) .. "&w=480&output=png")
				if not (ok and png(data)) then
					data = bytes(thumbs)
					if not png(data) then
						assert(data:sub(1, 2) == "\255\216", "Bad picture")
						file = path("sf_" .. uid .. "_v2.jpg")
					end
				end
				writefile(file, data)
				return getcustomasset(file)
			end
			local function load()
				local mine = chosen
				local model = fetch()
				local file = path("sf_" .. name:sub(1, 30) .. "_" .. uid:sub(1, 6) .. ".obj")
				writefile(file, model.obj)
				selectedFile, FileBtn.Text = file, name
				local function alive() return page.Parent ~= nil and chosen == mine end
				info.Text = "Building 3D view..."
				if not mesh then mesh, edges = solid(model.obj, alive) end
				if not alive() then return end
				local ok, asset = pcall(picture)
				if mesh then show(ok and asset or nil, mesh) end
				info.Text = string.format("Loaded and selected: %s (%d triangles, %s edges%s). Drag to rotate. Open .OBJ and press PREVIEW",
					name, model.tris, tostring(edges or "?"), model.tris > 5000 and ", heavy: lower DETAIL%" or "")
				info.Text ..= " [" .. model.note .. "]"
			end
			local function preview(alive)
				info.Text = "Loading preview..."
				local ok, asset = pcall(picture)
				if not alive() then return end
				asset = ok and asset or nil
				if asset or mesh then show(asset, mesh) end
				if tokenBox.Text:gsub("%s", "") == "" then
					info.Text = name .. "\nPaste your API token to see the 3D model"
					return
				end
				if not mesh then
					local model = fetch()
					if not alive() then return end
					info.Text = "Building 3D view..."
					local built, count = solid(model.obj, alive)
					if not built then return end
					mesh, edges = built, count
				end
				show(asset, mesh)
				info.Text = string.format("%s\n%d triangles, %d edges. Drag to rotate, LOAD to use it", name, cache.tris, edges)
			end
			local function short(n)
				n = tonumber(n) or 0
				return n >= 1000 and string.format("%.1fk", n / 1000) or tostring(n)
			end
			local ink = Color3.fromRGB(60, 60, 65)
			order += 1
			local row = button(gallery, "", UDim2.new(), UDim2.new(), Color3.fromRGB(254, 254, 254))
			new("UIGradient", {}, row)
			row.LayoutOrder, row.ClipsDescendants = order, true
			local waiting = label(row, getcustomasset and "..." or "No getcustomasset", UDim2.new(), UDim2.new(1, 0, 1, -44), 9, ink)
			waiting.TextXAlignment = Enum.TextXAlignment.Center
			local icon = new("ImageLabel", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, -44), ScaleType = Enum.ScaleType.Crop }, row)
			corner(icon, 6)
			local title = label(row, name, UDim2.new(0, 5, 1, -42), UDim2.new(1, -10, 0, 14), 9, ink)
			title.TextTruncate = Enum.TextTruncate.AtEnd
			local sub = label(row, string.format("👁 %s  💬 %s  ★ %s", short(stats.viewCount), short(stats.commentCount), short(stats.likeCount)),
				UDim2.new(0, 5, 1, -28), UDim2.new(1, -10, 0, 12), 8, Color3.fromRGB(130, 130, 135))
			sub.TextTruncate = Enum.TextTruncate.AtEnd
			local poly = label(row, string.format("△ %s  edges ≈%s", short(stats.faceCount), short((tonumber(stats.faceCount) or 0) * 1.5)),
				UDim2.new(0, 5, 1, -15), UDim2.new(1, -10, 0, 12), 8, ink)
			poly.TextTruncate = Enum.TextTruncate.AtEnd
			row.MouseButton1Click:Connect(function()
				reset()
				setLayout("detail")
				chosen = load
				info.Text = name
				run(preview)
			end)
			if getcustomasset then
				table.insert(queue, { row = row, icon = icon, wait = waiting, picture = picture })
			end
			if auto then
				setLayout("list")
				row:Destroy()
				chosen = load
				run(load)
			end
		end
		local function sketchfabThumb(m)
			local best, small
			for _, t in ipairs(m.thumbnails and m.thumbnails.images or {}) do
				if t.width <= 800 and (not best or t.width > best.width) then best = t end
				if not small or t.width < small.width then small = t end
			end
			best = best or small
			return best and best.url
		end
		local function sketchfabDetails(m)
			local author = m.user and (m.user.displayName or m.user.username) or "?"
			return string.format("%s tris, edges ≈%d, by %s", tostring(m.faceCount or "?"), math.floor((tonumber(m.faceCount) or 0) * 1.5), tostring(author))
		end
		local function sketchfabLink(q)
			if not q:lower():find("sketchfab.com", 1, true) and not q:lower():find("skfb.ly", 1, true) then return false end
			assert(not q:find("skfb.ly", 1, true), "Short links don't work: copy the full sketchfab.com/3d-models/... link")
			local uid = Look.sketchfabUid(q)
			assert(uid, "Use a sketchfab.com/3d-models/<name>-<id> or /models/<id> link")
			local m = Look.sketchfabInfo(uid)
			assert(m.isDownloadable, "The author did not allow downloading this model")
			sketchfabItem(uid, m.name, sketchfabThumb(m), true, sketchfabDetails(m), m)
			fillThumbs()
			return true
		end
		local function sketchfabPage(url, alive)
			local result = json(url)
			if not alive() then return end
			local found = result.results or {}
			if #found > 0 and not gallery.Visible then setLayout("grid") end
			for _, m in ipairs(found) do sketchfabItem(m.uid, m.name, sketchfabThumb(m), false, sketchfabDetails(m), m) end
			info.Text = #found == 0 and "Nothing found on Sketchfab" or "Tap a model, then LOAD"
			if type(result.next) == "string" then
				local more
				local busy = false
				order += 1
				more = button(gallery, "MORE", UDim2.new(), UDim2.new(), Neon.blue, function()
					if busy then return end
					busy = true
					run(function()
						local ok, err = pcall(sketchfabPage, result.next, function() return more.Parent ~= nil and page.Parent ~= nil end)
						busy = false
						if not ok then more.Text = "Error, tap again" error(err, 0) end
						more:Destroy()
					end)
				end)
				more.LayoutOrder = order
			end
			fillThumbs()
		end
		local function sketchfabSearch(q, alive)
			table.clear(queue)
			sketchfabPage("https://api.sketchfab.com/v3/search?type=models&downloadable=true&count=24&q=" .. enc(q), alive)
		end

		-- shared GitHub file search
		local function github(q, exts, alive, add)
			local repo = q:match("^[%w%-_%.]+/[%w%-_%.]+$")
			if not repo then
				local extra = exts[1] == "obj" and " obj models" or " minecraft schematic"
				local found = json("https://api.github.com/search/repositories?per_page=8&q=" .. enc(q .. extra)).items or {}
				for _, r in ipairs(found) do
					if not alive() then return end
					local name = r.full_name
					item("[REPO] " .. name, nil, function() info.Text = "Press LOAD to open this repository" end, function()
						query.Text = name
						Look.catalogSearch()
					end)
				end
				info.Text = #found == 0 and "Nothing found" or "Pick a repository, then LOAD"
				return
			end
			local tree = json("https://api.github.com/repos/" .. repo .. "/git/trees/HEAD?recursive=1").tree
			assert(tree, "Repository not found or GitHub limit")
			local count = 0
			for _, f in ipairs(tree) do
				local ext = f.path:lower():match("%.(%a+)$")
				if table.find(exts, ext) and (f.size or 0) < 3000000 and count < 60 then
					count += 1
					add(f.path:match("([^/]+)%.%a+$"), raw(repo, f.path), ext)
				end
			end
			if alive() then info.Text = count == 0 and "No matching files in " .. repo or count .. " files" end
		end

		-- Minecraft schematics
		local function mcColor(name)
			for _, c in ipairs({ { "grass", 90, 160, 60 }, { "leaves", 55, 120, 45 }, { "water", 50, 100, 220 }, { "sand", 215, 200, 140 },
				{ "dirt", 130, 90, 60 }, { "log", 105, 80, 50 }, { "plank", 170, 130, 80 }, { "stone", 125, 125, 130 }, { "brick", 165, 85, 70 },
				{ "glass", 180, 220, 235 }, { "snow", 240, 245, 250 }, { "white", 230, 230, 230 }, { "black", 30, 30, 34 }, { "red", 180, 45, 40 },
				{ "blue", 50, 70, 180 }, { "yellow", 230, 200, 50 } }) do
				if name:find(c[1], 1, true) then return Color3.fromRGB(c[2], c[3], c[4]) end
			end
			local h = 0
			for i = 1, #name do h = (h * 31 + name:byte(i)) % 360 end
			return Color3.fromHSV(h / 360, 0.35, 0.75)
		end
		local function mcItem(name, url, ext)
			local cache
			local function fetch() cache = cache or get(url) return cache end
			item(name .. "." .. ext, nil, function(alive)
				info.Text = "Reading schematic..."
				local W, H, L, top, solid = Schem.read(fetch(), pause)
				if not alive() then return end
				local step = math.max(1, math.ceil(math.max(W, L) / 48))
				local cw, cl = math.ceil(W / step), math.ceil(L / step)
				local holder = new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) }, view)
				new("UIAspectRatioConstraint", { AspectRatio = cw / cl }, holder)
				for z = 0, cl - 1 do
					local start, last = 0, nil
					for x = 0, cw do
						local block = x < cw and top[x * step + z * step * W] or nil
						if block ~= last then
							if last then
								new("Frame", { BorderSizePixel = 0, BackgroundColor3 = mcColor(last),
									Position = UDim2.fromScale(start / cw, z / cl), Size = UDim2.new((x - start) / cw, 1, 1 / cl, 1) }, holder)
							end
							start, last = x, block
						end
					end
					if z % 6 == 5 then pause() end
				end
				info.Text = string.format("%s\n%d x %d x %d, %d blocks (top view). LOAD saves the file.", name, W, H, L, solid)
			end, function()
				local file = path(name .. "." .. ext)
				writefile(file, fetch())
				info.Text = "Saved: " .. file
			end)
		end

		-- Roblox Creator Store (models)
		local function assetItem(id, name)
			item(name, "rbxthumb://type=Asset&id=" .. id .. "&w=150&h=150", function()
				image("rbxthumb://type=Asset&id=" .. id .. "&w=420&h=420")
				info.Text = name .. "\nID " .. id .. ". LOAD shows it above your character (local only)."
			end, function()
				info.Text = "Loading asset..."
				local objects = game:GetObjects("rbxassetid://" .. id)
				local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
				assert(objects[1] and root, "Asset or character unavailable")
				local model = Instance.new("Model")
				model.Name = "BALKON_StoreAsset"
				for _, o in ipairs(objects) do o.Parent = model end
				for _, d in ipairs(model:GetDescendants()) do
					if d:IsA("LuaSourceContainer") then d:Destroy()
					elseif d:IsA("BasePart") then d.Anchored, d.CanCollide = true, false end
				end
				if Look.asset then Look.asset:Destroy() end
				model:PivotTo(CFrame.new(root.Position + Vector3.new(0, 20, 0)))
				model.Parent, Look.asset = workspace, model
				info.Text = "Loaded locally: " .. name .. " (scripts removed)"
			end)
		end

		-- Unsplash
		local function photoItem(p)
			local key = keyBox.Text
			local name = "unsplash_" .. p.id
			local credit = "Photo by " .. tostring(p.user.name) .. " on Unsplash"
			local thumbFile, png
			item(credit, nil, function(alive)
				photo = function()
					png = png or bytes(p.urls.raw .. "&fm=png&w=512")
					pcall(get, p.links.download_location .. (p.links.download_location:find("?", 1, true) and "&" or "?") .. "client_id=" .. enc(key))
					return png
				end
				info.Text = credit .. "\nLoading preview..."
				assert(getcustomasset, "Image preview needs getcustomasset")
				thumbFile = thumbFile or path(name .. "_thumb.jpg")
				writefile(thumbFile, get(p.urls.small))
				if not alive() then return end
				image(getcustomasset(thumbFile))
				info.Text = credit
			end, function()
				local file = path(name .. ".jpg")
				writefile(file, get(p.urls.regular))
				pcall(get, p.links.download_location .. (p.links.download_location:find("?", 1, true) and "&" or "?") .. "client_id=" .. enc(key))
				info.Text = "Saved: " .. file .. "\n" .. credit
			end)
		end

		local function buildPhoto()
			assert(not activeJob, "Already working...")
			local width, unit = tonumber(widthBox.Text), tonumber(sizeBox.Text)
			assert(width and width >= 1 and width <= 256, "Width must be 1-256")
			assert(unit and unit >= MIN_BLOCK_SIZE, "Studs per pixel must be at least 0.05")
			local limit = tonumber(countBox.Text)
			assert(not shapeMode or (limit and limit >= 50 and limit <= 3000), "Shapes must be 50-3000")
			local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
			assert(root, "No Character!")
			local source, block = photo, photoBlock
			info.Text = "Reading picture..."
			local data = source()
			assert(not activeJob, "Already working...")
			currentJob += 1
			activeJob = currentJob
			local ok, err = pcall(function()
				local W, H, pixel = PNG.decode(data, Schem.gunzip, breathe)
				local thick = math.max(MIN_BLOCK_SIZE, tonumber(ThickInput.Text) or 0.2)
				local entry = { name = "Photo", records = {}, parts = {}, material = block }
				local total_w, total_h
				-- px, py: центр от левого края и от низа картинки (в студах)
				local function add(px, py, sx, sy, angle, lift, color, transparency)
					local x = px - total_w / 2
					local i = #entry.records + 1
					entry.records[i] = { owner = entry, index = i, group = 1,
						cf = floorMode and CFrame.new(x, lift, total_h / 2 - py) * CFrame.Angles(0, -angle, 0)
							or CFrame.new(x, py, lift) * CFrame.Angles(0, 0, -angle),
						size = floorMode and Vector3.new(sx, thick, sy) or Vector3.new(sx, sy, thick),
						paint = color, alpha = transparency }
				end
				if shapeMode then
					local shapes, w, h = PNG.shapes(W, H, pixel, math.floor(limit), 0.5, function(done)
						if done then info.Text = "Shapes: " .. done .. "/" .. math.floor(limit) end
						breathe()
					end)
					local cell = width * unit / w
					total_w, total_h = w * cell, h * cell
					for _, q in ipairs(shapes) do
						local cx, cy, sw, sh, angle, r, g, b, opacity, level = table.unpack(q)
						add(cx * cell, (h - cy) * cell, math.max(sw * cell, MIN_BLOCK_SIZE), math.max(sh * cell, MIN_BLOCK_SIZE),
							angle, level * 0.002, Color3.fromRGB(math.round(r), math.round(g), math.round(b)), (1 - opacity) * 100)
					end
				else
					local rects, w, h = PNG.rects(W, H, pixel, math.floor(width), 8, breathe)
					total_w, total_h = w * unit, h * unit
					for _, r in ipairs(rects) do
						local x, y, rw, rh, color = table.unpack(r)
						add((x + rw / 2) * unit, (h - y - rh / 2) * unit, rw * unit, rh * unit, 0, 0,
							Color3.fromRGB(color // 65536, color // 256 % 256, color % 256))
					end
				end
				local count = #entry.records
				assert(count > 0, "Picture is fully transparent")
				local low, high = Vector3.new(-total_w / 2, 0, 0), Vector3.new(total_w / 2, total_h, 0)
				if floorMode then low, high = Vector3.new(-total_w / 2, 0, -total_h / 2), Vector3.new(total_w / 2, 0, total_h / 2) end
				removePreview()
				model = { key = "photo", content = data, objects = { entry }, count = count, skipped = 0,
					groupColors = { Color1 }, planeColors = {}, polygons = 0, triangles = 0,
					low = low, high = high, pivot = (low + high) / 2, minY = low.Y, maxY = high.Y }
				table.clear(Look.undo)
				table.clear(Look.redo)
				selected = {}
				previewOffset, previewRotation = Vector3.zero, CFrame.identity
				previewOrigin = root.Position + Vector3.new(0, 10, 0)
				spawnPreview()
			end)
			activeJob = nil
			if not ok then error(err, 0) end
			refreshObjects()
			updateStats()
			progress(1)
			Status.Text = "Photo ready: " .. model.count .. " parts"
			info.Text = Status.Text .. ". Use BUILD NOW or SAVE .BUILD"
		end
		local shots = 0
		local function localPicture(q, thumb)
			local url = q:match("^https?://")
			assert(url or (isfile and isfile(q)), "File not found in workspace")
			item(q:match("([^/\\]+)$") or q, thumb, function(alive)
				local cache
				local source = function()
					cache = cache or (url and bytes(q) or readfile(q))
					return cache
				end
				photo = source
				assert(source():sub(2, 4) == "PNG" or source():sub(1, 2) == "\255\216", "Not a PNG or JPG file")
				if not alive() then return end
				if getcustomasset then
					local file = q
					if url then
						shots += 1
						local data = source()
						file = path("picture_" .. os.time() .. "_" .. shots .. (data:sub(1, 2) == "\255\216" and ".jpg" or ".png"))
						writefile(file, data)
					end
					image(getcustomasset(file))
				end
				info.Text = "Set width and press TO BLOCKS"
			end, function() info.Text = "Press TO BLOCKS" end)
			info.Text = "Tap the picture to preview"
		end

		local function workspacePictures(filter)
			if not listfiles or not isfile then return 0, 0, false end
			local found, jpg, seen = {}, 0, {}
			local function scan(dir, depth)
				local ok, items = pcall(listfiles, dir)
				if not ok or type(items) ~= "table" then return end
				for _, file in ipairs(items) do
					if isfolder and isfolder(file) then
						if depth < 3 then scan(file, depth + 1) end
					else
						local key = file:gsub("\\", "/"):gsub("^%./", "")
						local name = (key:match("[^/]+$") or key):lower()
						local temp = key:find(DIR .. "/", 1, true) and (name:match("^picture[_%d]*%.%a+$") or name:match("_thumb%."))
						if not seen[key] and not temp and name:find(filter, 1, true) then
							seen[key] = true
							if name:match("%.png$") or name:match("%.jpe?g$") then
								table.insert(found, file)
							end
						end
					end
				end
				pause()
			end
			scan("", 0)
			table.sort(found)
			for i, file in ipairs(found) do
				if i > 100 then break end
				local thumb
				if i <= 30 and getcustomasset then
					local ok, asset = pcall(getcustomasset, file)
					if ok then thumb = asset end
				end
				localPicture(file, thumb)
			end
			return #found, jpg, true
		end
		local function showWorkspace(filter, alive)
			local count, jpg, can = workspacePictures(filter)
			if not alive() then return count end
			if not can then
				info.Text = "File functions unavailable!"
			elseif count == 0 then
				info.Text = jpg > 0 and "Only JPG found: convert to PNG" or "No PNG or JPG pictures in workspace"
			else
				info.Text = "Pictures in workspace: " .. math.min(count, 100) .. (jpg > 0 and " (JPG skipped: " .. jpg .. ")" or "")
			end
			return count
		end

		function Look.catalogSearch()
			local q = query.Text:match("^%s*(.-)%s*$")
			local current = kind
			clearMenu(list)
			clearMenu(gallery)
			gallery.CanvasPosition = Vector2.zero
			order = 0
			setLayout("list")
			reset()
			info.Text = "Searching..."
			run(function(alive)
				if current == 1 then
					if sketchfabLink(q) then return end
					if q:match("^https?://") then objItem(q:match("([^/?]+)%.[Oo][Bb][Jj]") or "model", q) info.Text = "Tap the item to preview" return end
					if q:match("^[%w%-_%.]+/[%w%-_%.]+$") then github(q, { "obj" }, alive, objItem) return end
					if q == "" then
						for _, n in ipairs(BUILTIN) do objItem(n, raw("alecjacobson/common-3d-test-models", "data/" .. n .. ".obj")) end
					end
					if q ~= "" then sketchfabSearch(q, alive) else info.Text = "Built-in models" end
				elseif current == 2 then
					if q:match("^%d+$") then assetItem(q, "Asset " .. q) info.Text = "Tap the item to preview" return end
					local result = json("https://apis.roblox.com/toolbox-service/v1/marketplace/10?limit=20&keyword=" .. enc(q))
					local ids = {}
					for _, d in ipairs(result.data or {}) do table.insert(ids, tostring(d.id)) end
					assert(#ids > 0, "Nothing found (you can paste an asset ID)")
					local details = json("https://apis.roblox.com/toolbox-service/v1/items/details?assetIds=" .. table.concat(ids, "%2C"))
					if not alive() then return end
					for _, d in ipairs(details.data or {}) do assetItem(d.asset.id, d.asset.name) end
					info.Text = "Tap a model to preview"
				elseif current == 3 then
					local ext = q:match("^https?://.-%.(schem[%a]*)")
					if ext then mcItem(q:match("([^/?]+)%.schem") or "build", q, ext) info.Text = "Tap the item to preview" return end
					assert(q ~= "", "Type a name or owner/repo")
					github(q, { "schem", "schematic" }, alive, mcItem)
				else
					if q:match("^https?://") or (q ~= "" and isfile and isfile(q)) then localPicture(q) return end
					if q == "" then showWorkspace("", alive) return end
					local count = showWorkspace((q:lower()), alive)
					if count > 0 or keyBox.Text == "" or not alive() then return end
					local result = json("https://api.unsplash.com/search/photos?per_page=20&query=" .. enc(q) .. "&client_id=" .. enc(keyBox.Text))
					if not alive() then return end
					for _, p in ipairs(result.results or {}) do photoItem(p) end
					info.Text = #(result.results or {}) == 0 and "Nothing found" or "Tap a photo to preview"
				end
			end)
		end
		button(page, "SEARCH", UDim2.new(1, -80, 0, 36), UDim2.fromOffset(72, 26), Neon.blue, function() Look.catalogSearch() end)
		query.FocusLost:Connect(function(enter) if enter then Look.catalogSearch() end end)
		local floorMode = false
		local layoutButton
		layoutButton = button(page, "WALL", UDim2.new(0.5, 4, 0, 36), UDim2.new(0.5, -92, 0, 26), Neon.panel2, function()
			floorMode = not floorMode
			layoutButton.Text = floorMode and "FLOOR" or "WALL"
		end)
		layoutButton.Visible = false
		local toBlocks = button(side, "TO BLOCKS", UDim2.new(0.5, 4, 1, -38), UDim2.new(0.5, -12, 0, 30), Neon.purple, function()
			if photo then run(buildPhoto) else info.Text = "Select a picture first" end
		end)
		local loadButton = button(side, "LOAD", UDim2.new(0, 8, 1, -38), UDim2.new(1, -16, 0, 30), Neon.ok, function()
			local fn = chosen
			if fn then run(fn) else info.Text = "Select an item first" end
		end)
		local back
		back = button(side, "BACK", UDim2.new(0, 8, 1, -38), UDim2.new(0.35, -8, 0, 30), Neon.panel2, function()
			reset()
			setLayout("grid")
		end)
		back.Visible = false
		setLayout = function(mode)
			local detail = mode == "detail"
			gallery.Visible = mode == "grid"
			list.Visible = mode == "list"
			side.Visible = mode ~= "grid"
			back.Visible = detail
			side.Position = detail and UDim2.fromOffset(8, 96) or UDim2.new(0.5, 4, 0, 68)
			side.Size = detail and UDim2.new(1, -16, 1, -104) or UDim2.new(0.5, -12, 1, -76)
			loadButton.Position = detail and UDim2.new(0.35, 8, 1, -38) or UDim2.new(0, 8, 1, -38)
			loadButton.Size = detail and UDim2.new(0.65, -16, 0, 30) or UDim2.new(1, -16, 0, 30)
			if mode == "grid" then fit() end
		end
		local tabs = {}
		local function pick(i)
			kind = i
			token += 1
			setLayout("list")
			clearMenu(gallery)
			query.Text, query.PlaceholderText = "", HINTS[i]
			keyBox.Visible, tokenBox.Visible = i == 4, i == 1
			local keyed = i == 1 or i == 4
			widthBox.Visible, sizeBox.Visible, toBlocks.Visible = i == 4, i == 4, i == 4
			blockButton.Visible, styleButton.Visible, countBox.Visible = i == 4, i == 4, i == 4
			blockMenu.Visible = false
			layoutButton.Visible = i == 4
			query.Size = i == 4 and UDim2.new(0.5, -12, 0, 26) or UDim2.new(1, -96, 0, 26)
			loadButton.Size = i == 4 and UDim2.new(0.5, -12, 0, 30) or UDim2.new(1, -16, 0, 30)
			local top = i == 4 and 180 or keyed and 96 or 68
			list.Position = UDim2.fromOffset(8, top)
			list.Size = UDim2.new(0.5, -12, 1, -top - 8)
			clearMenu(list)
			reset()
			for k, b in ipairs(tabs) do b.BackgroundColor3 = k == i and Neon.purple or Neon.panel2 end
			info.Text = "Type a query and press SEARCH"
			if i == 4 then run(function(alive) showWorkspace("", alive) end) end
		end
		for i, title in ipairs(TYPES) do
			tabs[i] = button(page, title, UDim2.new((i - 1) / 4, 8, 0, 6), UDim2.new(0.25, -12, 0, 24), nil, function() pick(i) end)
		end
		pick(1)
	end
end

do -- MODEL TOOLS
local MeshEdit = {}
do
	local function parse(text, pause)
		local v, faces, name, n = {}, {}, "model", 0
		for line in text:gmatch("[^\r\n]+") do
			local kind = line:match("^%s*(%a+)")
			if kind == "v" then
				local x, y, z = line:match("v%s+(%S+)%s+(%S+)%s+(%S+)")
				table.insert(v, { tonumber(x), tonumber(y), tonumber(z) })
			elseif kind == "o" or kind == "g" then
				name = line:match("^%s*%a%s+(.+)$") or name
			elseif kind == "f" then
				local f = { name = name }
				for token in line:match("^%s*f%s+(.*)$"):gmatch("%S+") do
					local i = tonumber(token:match("^[^/]+"))
					if i and i < 0 then i = #v + i + 1 end
					if i and v[i] then table.insert(f, i) end
				end
				if #f >= 3 then table.insert(faces, f) end
			end
			n += 1
			if n % 4000 == 0 and pause then pause() end
		end
		assert(#faces > 0, "No OBJ faces found")
		local low, high = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
		for _, f in ipairs(faces) do
			for _, i in ipairs(f) do
				for k = 1, 3 do low[k], high[k] = math.min(low[k], v[i][k]), math.max(high[k], v[i][k]) end
			end
		end
		return v, faces, low, high
	end
	local function write(v, groups)
		local out, map, count = {}, {}, 0
		for _, g in ipairs(groups) do
			table.insert(out, "o " .. g.name)
			for _, f in ipairs(g.faces) do
				local ids = {}
				for k, i in ipairs(f) do
					if not map[i] then
						count += 1
						map[i] = count
						table.insert(out, string.format("v %.6f %.6f %.6f", v[i][1], v[i][2], v[i][3]))
					end
					ids[k] = map[i]
				end
				table.insert(out, "f " .. table.concat(ids, " "))
			end
		end
		return table.concat(out, "\n") .. "\n"
	end
	-- axis: 0 = auto (narrower horizontal side), 1..3 = X, Y, Z; side: 1 keeps the + half, -1 the - half
	function MeshEdit.half(text, axis, side, pause)
		local v, faces, low, high = parse(text, pause)
		if axis == 0 then axis = (high[1] - low[1] <= high[3] - low[3]) and 1 or 3 end
		local mid = (low[axis] + high[axis]) / 2
		local eps = math.max(high[axis] - low[axis], 1e-9) * 1e-6
		local cuts, groups, byName = {}, {}, {}
		local function dist(i) return (v[i][axis] - mid) * side end
		local function cross(i, j)
			local key = math.min(i, j) .. "_" .. math.max(i, j)
			if not cuts[key] then
				local a, b = v[i], v[j]
				local t = dist(i) / (dist(i) - dist(j))
				local p = { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t }
				p[axis] = mid
				table.insert(v, p)
				cuts[key] = #v
			end
			return cuts[key]
		end
		for n, f in ipairs(faces) do
			local out, inside, outside = {}, false, false
			for k, i in ipairs(f) do
				local j = f[k % #f + 1]
				local a, b = dist(i), dist(j)
				if a >= -eps then table.insert(out, i) end
				if a > eps then inside = true elseif a < -eps then outside = true end
				if (a > eps and b < -eps) or (a < -eps and b > eps) then table.insert(out, cross(i, j)) end
			end
			if #out >= 3 and (inside or not outside) then
				local g = byName[f.name]
				if not g then
					g = { name = f.name, faces = {} }
					byName[f.name] = g
					table.insert(groups, g)
				end
				table.insert(g.faces, out)
			end
			if n % 4000 == 0 and pause then pause() end
		end
		return write(v, groups), ({ "X", "Y", "Z" })[axis]
	end
	-- angle = nil: split into disconnected pieces; angle in degrees: also split along sharp edges
	function MeshEdit.split(text, angle, pause)
		local v, faces, low, high = parse(text, pause)
		local cell = math.max(high[1] - low[1], high[2] - low[2], high[3] - low[3], 1e-9) * 1e-5
		local ids, weld = {}, {}
		for i, p in ipairs(v) do
			local key = string.format("%d_%d_%d", math.round(p[1] / cell), math.round(p[2] / cell), math.round(p[3] / cell))
			ids[key] = ids[key] or i
			weld[i] = ids[key]
		end
		local parent, normal = {}, {}
		local function find(i)
			while parent[i] ~= i do
				parent[i] = parent[parent[i]]
				i = parent[i]
			end
			return i
		end
		local limit = angle and math.cos(math.rad(angle))
		local shared = {}
		for n, f in ipairs(faces) do
			parent[n] = n
			local x, y, z = 0, 0, 0
			for k, i in ipairs(f) do
				local a, b = v[i], v[f[k % #f + 1]]
				x += (a[2] - b[2]) * (a[3] + b[3])
				y += (a[3] - b[3]) * (a[1] + b[1])
				z += (a[1] - b[1]) * (a[2] + b[2])
			end
			local len = math.max(math.sqrt(x * x + y * y + z * z), 1e-12)
			normal[n] = { x / len, y / len, z / len }
			for k, i in ipairs(f) do
				local a, b = weld[i], weld[f[k % #f + 1]]
				local key = limit and math.min(a, b) .. "_" .. math.max(a, b) or a
				local other = shared[key]
				if not other then
					shared[key] = n
				else
					local p, q = normal[n], normal[other]
					if not limit or p[1] * q[1] + p[2] * q[2] + p[3] * q[3] >= limit then parent[find(n)] = find(other) end
				end
			end
			if n % 4000 == 0 and pause then pause() end
		end
		local groups, byRoot = {}, {}
		for n, f in ipairs(faces) do
			local root = find(n)
			if not byRoot[root] then
				byRoot[root] = { faces = {}, order = n }
				table.insert(groups, byRoot[root])
			end
			table.insert(byRoot[root].faces, f)
		end
		table.sort(groups, function(a, b)
			if #a.faces ~= #b.faces then return #a.faces > #b.faces end
			return a.order < b.order
		end)
		local out, rest = {}, {}
		for i, g in ipairs(groups) do
			if i <= 60 then
				g.name = "part_" .. i
				table.insert(out, g)
			else
				for _, f in ipairs(g.faces) do table.insert(rest, f) end
			end
		end
		if #rest > 0 then table.insert(out, { name = "small_details", faces = rest }) end
		return write(v, out), #out
	end
end
	Left.CanvasSize = UDim2.fromOffset(0, 752)
	heading("5. CUT MODEL", 646)
	local original, edited, axis = nil, nil, 0
	local AXES = { [0] = "AUTO", "X", "Y", "Z" }
	local function apply(fn)
		if activeJob then Status.Text = "Already working..." return end
		if not selectedFile or not isfile or not isfile(selectedFile) then Status.Text = "Select an OBJ file!" return end
		if selectedFile ~= edited then original = selectedFile end
		local source = selectedFile
		currentJob += 1
		local job = currentJob
		activeJob = job
		Status.Text = "Editing model..."
		local ok, result, note = pcall(function()
			local text, extra = fn(readfile(source), breathe)
			local file = (original:gsub("%.[Oo][Bb][Jj]$", "")) .. "_edit.obj"
			writefile(file, text)
			return file, extra
		end)
		activeJob = nil
		if not ok then Status.Text = "Error: " .. tostring(result) return end
		edited, selectedFile = result, result
		FileBtn.Text = result:match("[^/\\]+$") or result
		preview()
		if type(note) == "number" then
			Status.Text = note > 1 and ("Parts: " .. note .. ". Select and DELETE OBJ") or "Model is one piece: try BY ANGLE"
		end
	end
	local function tool(text, x, y, w, color, fn)
		return button(Left, text, UDim2.new(x, 6, 0, y), UDim2.new(w, -8, 0, 22), color, fn)
	end
	tool("SPLIT PARTS", 0, 664, 0.5, Neon.deep, function()
		apply(function(t, p) return MeshEdit.split(t, nil, p) end)
	end)
	tool("SPLIT BY ANGLE", 0.5, 664, 0.5, Neon.deep, function()
		apply(function(t, p) return MeshEdit.split(t, 35, p) end)
	end)
	local axisButton
	axisButton = tool("AXIS: AUTO", 0, 692, 0.34, nil, function()
		axis = (axis + 1) % 4
		axisButton.Text = "AXIS: " .. AXES[axis]
	end)
	for i, side in ipairs({ -1, 1 }) do
		tool(side < 0 and "KEEP HALF −" or "KEEP HALF +", 0.34 + (i - 1) * 0.33, 692, 0.33, Neon.danger, function()
			apply(function(t, p) return MeshEdit.half(t, axis, side, p) end)
		end)
	end
	tool("RESTORE ORIGINAL", 0, 720, 1, Neon.soft, function()
		if activeJob or not original or selectedFile ~= edited then Status.Text = "Nothing to restore" return end
		selectedFile = original
		FileBtn.Text = original:match("[^/\\]+$") or original
		preview()
	end)
end

do -- EXTRA FORMATS
-- tris: { {x,y,z, x,y,z, x,y,z}, ... } -> boxes { x, y, z, w, h, d } in cell units
local function voxelBoxes(tris, cell, low, pause)
	local cells, count, work = {}, 0, 0
	local function key(x, y, z) return x + y * 1024 + z * 1048576 end
	for _, t in ipairs(tris) do
		local ax, ay, az = t[4] - t[1], t[5] - t[2], t[6] - t[3]
		local bx, by, bz = t[7] - t[1], t[8] - t[2], t[9] - t[3]
		local longest = math.sqrt(math.max(ax*ax + ay*ay + az*az, bx*bx + by*by + bz*bz,
			(ax - bx)^2 + (ay - by)^2 + (az - bz)^2))
		local n = math.max(1, math.ceil(longest / cell * 2))
		for i = 0, n do
			for j = 0, n - i do
				local u, v = i / n, j / n
				local x = math.floor((t[1] + ax*u + bx*v - low[1]) / cell)
				local y = math.floor((t[2] + ay*u + by*v - low[2]) / cell)
				local z = math.floor((t[3] + az*u + bz*v - low[3]) / cell)
				local k = key(x, y, z)
				if not cells[k] then
					cells[k] = { x, y, z }
					count += 1
					assert(count <= 60000, "Too many voxels: increase THICK")
				end
				work += 1
				if work % 3000 == 0 and pause then pause() end
			end
		end
	end
	local order = {}
	for _, c in pairs(cells) do table.insert(order, c) end
	table.sort(order, function(a, b)
		if a[3] ~= b[3] then return a[3] < b[3] end
		if a[2] ~= b[2] then return a[2] < b[2] end
		return a[1] < b[1]
	end)
	local used, out = {}, {}
	local function free(x, y, z) local k = key(x, y, z) return cells[k] ~= nil and not used[k] end
	for n, c in ipairs(order) do
		local x, y, z = c[1], c[2], c[3]
		if free(x, y, z) then
			local w, h, d = 1, 1, 1
			while free(x + w, y, z) do w += 1 end
			local function row(yy, zz)
				for i = 0, w - 1 do if not free(x + i, yy, zz) then return false end end
				return true
			end
			while row(y + h, z) do h += 1 end
			local function slab(zz)
				for j = 0, h - 1 do if not row(y + j, zz) then return false end end
				return true
			end
			while slab(z + d) do d += 1 end
			for i = 0, w - 1 do
				for j = 0, h - 1 do
					for k = 0, d - 1 do used[key(x + i, y + j, z + k)] = true end
				end
			end
			table.insert(out, { x, y, z, w, h, d })
		end
		if n % 1000 == 0 and pause then pause() end
	end
	return out
end
	Look.formats = {}
	local function bounds(points)
		local low, high = Vector3.one * math.huge, -Vector3.one * math.huge
		for _, p in ipairs(points) do low, high = low:Min(p), high:Max(p) end
		return low, high
	end
	local function triangles(points, faces)
		local out = {}
		for fi, f in ipairs(faces) do
			for k = 2, #f - 1 do table.insert(out, { points[f[1]], points[f[k]], points[f[k + 1]], plane = Geo.planes[fi] }) end
		end
		return out
	end
	Look.formats.Voxel = function(points, faces, thick, records, newGroup)
		local low, high = bounds(points)
		local size = high - low
		local cell = math.max(thick, MIN_BLOCK_SIZE, math.max(size.X, size.Y, size.Z) / 96)
		local flat = {}
		for i, t in ipairs(triangles(points, faces)) do
			flat[i] = { t[1].X, t[1].Y, t[1].Z, t[2].X, t[2].Y, t[2].Z, t[3].X, t[3].Y, t[3].Z }
		end
		local group = newGroup()
		for _, b in ipairs(voxelBoxes(flat, cell, { low.X, low.Y, low.Z }, breathe)) do
			local dim = Vector3.new(b[4], b[5], b[6]) * cell
			table.insert(records, { cf = CFrame.new(low + Vector3.new(b[1], b[2], b[3]) * cell + dim / 2), size = dim, group = group })
		end
	end
	Look.formats.Points = function(points, faces, thick, records, newGroup)
		local seen = {}
		for i, p in ipairs(points) do
			local key = string.format("%.3f_%.3f_%.3f", p.X, p.Y, p.Z)
			if not seen[key] then
				seen[key] = true
				table.insert(records, { cf = CFrame.new(p), size = Vector3.one * thick, group = newGroup() })
			end
			if i % 500 == 0 then breathe() end
		end
	end
	Look.formats.Slices = function(points, faces, thick, records, newGroup)
		local low, high = bounds(points)
		local gap = math.max(thick * 3, (high.Y - low.Y) / 60, MIN_BLOCK_SIZE)
		local tris = triangles(points, faces)
		local y = low.Y + gap / 2
		while y < high.Y do
			local group = newGroup()
			for i, t in ipairs(tris) do
				local hit = {}
				for k = 1, 3 do
					local a, b = t[k], t[k % 3 + 1]
					if (a.Y <= y) ~= (b.Y <= y) then table.insert(hit, a:Lerp(b, (y - a.Y) / (b.Y - a.Y))) end
				end
				if #hit == 2 and (hit[2] - hit[1]).Magnitude >= MIN_BLOCK_SIZE then
					assert(#records < 30000, "Too many slices: increase THICK")
					table.insert(records, { cf = CFrame.lookAt((hit[1] + hit[2]) / 2, hit[2]),
						size = Vector3.new(thick, thick, (hit[2] - hit[1]).Magnitude), group = group, plane = t.plane })
				end
				if i % 1000 == 0 then breathe() end
			end
			y += gap
		end
	end

	-- второй ряд кнопок формата: всё, что ниже, сдвигается на 24
	for _, child in ipairs(Left:GetChildren()) do
		if child:IsA("GuiObject") and child.Position.Y.Offset >= 89 then
			child.Position += UDim2.fromOffset(0, 24)
		end
	end
	Left.CanvasSize += UDim2.fromOffset(0, 24)
	for i, key in ipairs({ "Voxel", "Points", "Slices" }) do
		modeButtons[key] = button(Left, key:upper(), UDim2.new((i - 1) / 3, 6, 0, 89), UDim2.new(1 / 3, -8, 0, 20), nil, function()
			Mode = key
			refreshModes()
			Status.Text = "Press PREVIEW to apply"
		end)
	end
	refreshModes()
end

local function initBuildLoader(statusLabel, bar)
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = workspace
local isMobile = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
local FOLDER_PATH = "SOPERA_WORKSPACE"
local FOLDER_PREFIX = FOLDER_PATH .. "/"
local selectedPlayer, isBuilding, stopBuild = nil, false, false
local buildStartTime, buildTotalBlocks, shareBlocksOriginal = 0, 0, false
local StatusLabelRef, MiscStatusLabelRef = statusLabel, nil
local InfProgressLabelRef, InfProgressFillRef = nil, nil
local ProgressBarFillRef, DupeInfoLabelRef, DupePercentLabelRef = bar, nil, nil
local function ensureFolder()
    if isfolder and makefolder and not isfolder(FOLDER_PATH) then makefolder(FOLDER_PATH) end
end
local function setStatus(text) statusLabel.Text = text end
local function isSpecialPropBlock(name)
    return name == "Piston" or name == "Hinge" or name == "Bar" or name == "Rope" or name == "Spring"
end
local function safeWaitChild(parent, childName, timeout)
    local started = tick()
    timeout = timeout or 30
    while parent and (tick() - started) < timeout do
        local ok, child = pcall(function()
            return parent:FindFirstChild(childName)
        end)
        if ok and child then return child end
        task.wait(0.05)
    end
    local ok, child = pcall(function()
        return parent and parent:FindFirstChild(childName)
    end)
    if ok then return child end
    return nil
end
local Character = LocalPlayer.Character
while not Character do
    Character = LocalPlayer.Character
    task.wait(0.05)
end
local Settings = {
    previewTransparency = 0.5,
    guiTransparency = 0.15,
    autoPreview = true,
    showBlockCounts = true,
    uiScale = isMobile and 0.72 or 1.0,
    mobileMode = isMobile,
    buildScale = 1.0,
    buildOffsetX = 0,
    buildOffsetY = 3,
    buildOffsetZ = 0,
    infBlockEnabled = false,
    infBlockSlot1 = 2,
    infBlockSlot2 = 3,
    skyHeight = 500,
    primaryColor = Color3.fromRGB(90, 60, 200),
    secondaryColor = Color3.fromRGB(180, 140, 255),
    uiMinimized = false,
    windowPosX = -1,
    windowPosY = -1,
    windowWidth = -1,
    windowHeight = -1,
    replacePosX = -1,
    replacePosY = -1,
    replaceW = -1,
    replaceH = -1,
    paintPosX = -1,
    paintPosY = -1,
    paintW = -1,
    paintH = -1,
    excludedBlocks = {},
    buildSpeed = 0,
    bgMode = "default",
    bgAnim = "grid",
    bgAnimEnabled = true,
    bgAnimAutoColor = true,
    bgAnimColor = Color3.fromRGB(90, 60, 200),
    bgAnimCount = 12,
    bgAnimSpeed = 1.0,
    bgAnimSize = 1.0,
    bgCustomColor = Color3.fromRGB(12, 8, 24),
    blockReplacements = {},
    lang = "en",
}
local BlocksFolder = safeWaitChild(Workspace, "Blocks", 30) or safeWaitChild(Workspace, "Block", 30)
local BlockData = safeWaitChild(LocalPlayer, "Data", 30)
local Character = LocalPlayer.Character or LocalPlayer.CharacterAdded:Wait()
connect(LocalPlayer.CharacterAdded, function(c) Character = c end)
local function getBlockID(blockName)
    local c = BlockData:FindFirstChild(blockName)
    return c and c.Value or 0
end
local function getPlayerZone(player)
    for _, zone in pairs(Workspace:GetChildren()) do
        if zone:FindFirstChild("TeamColor") and zone.TeamColor.Value == player.TeamColor then
            return zone
        end
    end
end
local function cfStr(cf)
    return string.format("%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f", cf:GetComponents())
end
local function parseNums(s)
    if type(s) ~= "string" then return {} end
    local r = {}
    for p in s:gmatch("[^,%s]+") do
        local n = tonumber(p)
        if n then table.insert(r, n) end
    end
    return r
end
local function strV3(s)
    if type(s) == "string" then
        local c = {}
        for v in s:gmatch("[^,]+") do table.insert(c, tonumber(v:match("^%s*(.-)%s*$")) or 0) end
        return #c >= 3 and Vector3.new(c[1],c[2],c[3]) or Vector3.new(0,0,0)
    elseif type(s) == "table" then
        local x = tonumber(s[1] or s.X) or 0
        local y = tonumber(s[2] or s.Y) or 0
        local z = tonumber(s[3] or s.Z) or 0
        return Vector3.new(x, y, z)
    end
    return Vector3.new(0,0,0)
end
local function v3Str(v) return string.format("%.4f,%.4f,%.4f", v.X, v.Y, v.Z) end
local function strCF(s)
    if type(s) ~= "string" then return nil end
    local c = {}
    for v in s:gmatch("[^,]+") do
        local n = tonumber(v:match("^%s*(.-)%s*$"))
        if n then table.insert(c, n) end
    end
    if #c >= 12 then return CFrame.new(table.unpack(c)) end
    return nil
end
local function colStr(c) return string.format("%.4f,%.4f,%.4f", c.R, c.G, c.B) end
local function strCol(s)
    if type(s) ~= "string" then return Color3.new(1,1,1) end
    local c = {}
    for v in s:gmatch("[^,]+") do table.insert(c, tonumber(v) or 1) end
    if #c >= 3 then
        local r,g,b = c[1],c[2],c[3]
        if r > 1 or g > 1 or b > 1 then
            r = r/255; g = g/255; b = b/255
        end
        return Color3.new(math.clamp(r,0,1), math.clamp(g,0,1), math.clamp(b,0,1))
    end
    return Color3.new(1,1,1)
end
local function getBlockCF(bi)
    if bi.CFrame then
        if type(bi.CFrame) == "string" then
            local cf = strCF(bi.CFrame)
            if cf then return cf end
        elseif type(bi.CFrame) == "table" and #bi.CFrame >= 12 then
            return CFrame.new(table.unpack(bi.CFrame))
        end
    end
    local posRaw = bi.Position or bi.position or bi.Pos or bi.pos
    local rotRaw = bi.Rotation or bi.rotation or bi.Rot or bi.rot
    if posRaw then
        local pos = strV3(posRaw)
        if rotRaw then
            local r = {}
            if type(rotRaw) == "string" then
                for v in rotRaw:gmatch("[^,]+") do
                    local n = tonumber(v:match("^%s*(.-)%s*$"))
                    if n then table.insert(r, math.rad(n)) end
                end
            elseif type(rotRaw) == "table" then
                for i = 1, 3 do
                    local v = rotRaw[i] or rotRaw[("XYZ"):sub(i,i)]
                    table.insert(r, math.rad(tonumber(v) or 0))
                end
            end
            if #r >= 3 then
                return CFrame.new(pos) * CFrame.Angles(r[1], r[2], r[3])
            end
        end
        return CFrame.new(pos)
    end
    return CFrame.new(0, 0, 0)
end
local function parseColorRGBA(rgba)
    if type(rgba) ~= "table" then return "1.000000, 1.000000, 1.000000" end
    local r = (tonumber(rgba[1]) or 255) / 255
    local g = (tonumber(rgba[2]) or 255) / 255
    local b = (tonumber(rgba[3]) or 255) / 255
    return string.format("%.6f, %.6f, %.6f", math.clamp(r, 0, 1), math.clamp(g, 0, 1), math.clamp(b, 0, 1))
end
local function cloneJsonValue(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for k, v in pairs(value) do
        out[k] = cloneJsonValue(v)
    end
    return out
end
local ASU_MAPPED_KEYS = {
    Position = true, position = true, Pos = true, pos = true,
    Rotation = true, rotation = true, Rot = true, rot = true,
    CFrame = true, cframe = true,
    Size = true, size = true,
    Color = true, color = true, Col = true, col = true,
    Transparency = true, transparency = true,
    ShowShadow = true, showShadow = true,
    Material = true, material = true,
    Text = true, text = true,
    Anchored = true, anchored = true,
    CanCollide = true, canCollide = true,
    BoolValues = true, boolValues = true,
    NumberValues = true, numberValues = true,
    BindTable = true, bindTable = true,
    ID = true, id = true,
    SecondaryPartPosition = true, secondaryPartPosition = true,
    SecondaryPartRotation = true, secondaryPartRotation = true,
    SecCFrame = true, secCFrame = true,
    Stiffness = true, stiffness = true,
    Damping = true, damping = true,
    TargetLength = true, targetLength = true,
    MaxLength = true, maxLength = true,
    MinLength = true, minLength = true,
    Length = true, length = true,
    AngleLimit = true, angleLimit = true,
    MatchRotation = true, matchRotation = true,
    ShowConstraint = true, showConstraint = true,
    ServoTorque = true, servoTorque = true,
    ServoSpeed = true, servoSpeed = true,
    BarLength = true, barLength = true,
    WheelTorque = true, wheelTorque = true,
    MaxForce = true, maxForce = true,
    Speed = true, speed = true,
    WaitDuration = true, waitDuration = true,
    Health = true, health = true,
    ExtendLength = true, extendLength = true,
    LastDirrection = true, lastDirrection = true,
}
local function collectAsuExtras(block)
    local extras = {}
    for k, v in pairs(block) do
        if not ASU_MAPPED_KEYS[k] then
            extras[k] = cloneJsonValue(v)
        end
    end
    if next(extras) then
        return extras
    end
    return nil
end
local function mergePropertyMaps(boolValues, numberValues, extras)
    local outBool = {}
    local outNum = {}
    if type(boolValues) == "table" then
        for k, v in pairs(boolValues) do
            outBool[k] = v
        end
    end
    if type(numberValues) == "table" then
        for k, v in pairs(numberValues) do
            outNum[k] = v
        end
    end
    if type(extras) == "table" then
        for k, v in pairs(extras) do
            local vt = type(v)
            if vt == "boolean" then
                if outBool[k] == nil then
                    outBool[k] = v
                end
            elseif vt == "number" then
                if outNum[k] == nil then
                    outNum[k] = v
                end
            elseif vt == "string" then
                local lower = string.lower(v)
                if outBool[k] == nil and (lower == "true" or lower == "false") then
                    outBool[k] = lower == "true"
                elseif outNum[k] == nil then
                    local n = tonumber(v)
                    if n ~= nil then
                        outNum[k] = n
                    end
                end
            end
        end
    end
    return outBool, outNum
end
local function asuToCF(pos, rot)
    local p = {0,0,0}
    if type(pos) == "string" then
        local v = parseNums(pos)
        if #v >= 3 then p = {v[1],v[2],v[3]} end
    elseif type(pos) == "table" then p = pos end
    local r = {0,0,0}
    if type(rot) == "string" then
        local v = parseNums(rot)
        if #v >= 3 then r = {math.rad(v[1]),math.rad(v[2]),math.rad(v[3])} end
    elseif type(rot) == "table" then
        for i,v in ipairs(rot) do r[i] = math.rad(tonumber(v) or 0) end
    end
    return CFrame.new(p[1] or 0, p[2] or 0, p[3] or 0) * CFrame.Angles(r[1] or 0, r[2] or 0, r[3] or 0)
end
local function convertAsuToPRS(asuData)
    if type(asuData) ~= "table" then return nil end
    local prs = {}
    local entriesById = {}
    local pendingBindTables = {}
    local globalIdCounter = 1
    for blockName, blocks in pairs(asuData) do
        if type(blocks) == "table" then
            prs[blockName] = prs[blockName] or {}
            for _, block in ipairs(blocks) do
                if type(block) == "table" then
                    local pos = block.Position or block.position or block.Pos or block.pos
                    local rot = block.Rotation or block.rotation or block.Rot or block.rot
                    if not pos then continue end
                    local cf
                    if type(pos) == "string" or type(rot) == "string" then
                        cf = asuToCF(tostring(pos), rot and tostring(rot) or "0,0,0")
                    else
                        cf = CFrame.new(
                            (type(pos)=="table") and (pos[1] or pos.X or 0) or 0,
                            (type(pos)=="table") and (pos[2] or pos.Y or 0) or 0,
                            (type(pos)=="table") and (pos[3] or pos.Z or 0) or 0
                        ) * CFrame.Angles(
                            math.rad((type(rot)=="table") and (rot[1] or rot.X or 0) or 0),
                            math.rad((type(rot)=="table") and (rot[2] or rot.Y or 0) or 0),
                            math.rad((type(rot)=="table") and (rot[3] or rot.Z or 0) or 0)
                        )
                    end
                    local sz = block.Size or block.size
                    local col = block.Color or block.color or block.Col or block.col
                    local sizeStr = nil
                    if sz then
                        local sizeVec = Vector3.new(1,1,1)
                        if type(sz) == "string" then
                            local v = parseNums(sz)
                            if #v >= 3 then sizeVec = Vector3.new(v[1],v[2],v[3]) end
                        elseif type(sz) == "table" then
                            sizeVec = Vector3.new(sz[1] or sz.X or 1, sz[2] or sz.Y or 1, sz[3] or sz.Z or 1)
                        elseif type(sz) == "number" then
                            sizeVec = Vector3.new(sz,sz,sz)
                        end
                        sizeStr = v3Str(sizeVec)
                    end
                    local colStr2 = nil
                    if col and type(col) == "string" then
                        local cv = parseNums(col)
                        if #cv >= 3 then
                            local r2,g2,b2 = cv[1],cv[2],cv[3]
                            if r2>1 or g2>1 or b2>1 then r2=r2/255; g2=g2/255; b2=b2/255 end
                            colStr2 = string.format("%.4f,%.4f,%.4f", math.clamp(r2,0,1), math.clamp(g2,0,1), math.clamp(b2,0,1))
                        end
                    end
                    local extras = collectAsuExtras(block)
                    local mergedBoolValues, mergedNumberValues = mergePropertyMaps(block.BoolValues, block.NumberValues, extras)
                    if mergedNumberValues then
                        if mergedNumberValues.LastDirrection ~= nil and mergedNumberValues.LastDirection == nil then
                            mergedNumberValues.LastDirection = mergedNumberValues.LastDirrection
                            mergedNumberValues.LastDirrection = nil
                        end
                    end
                    local assignedId = block.ID or globalIdCounter
                    globalIdCounter = globalIdCounter + 1
                    local entry = {
                        CFrame = cfStr(cf),
                        ID = assignedId,
                        Size = sizeStr,
                        Col = colStr2,
                        Transparency = block.Transparency,
                        Anchored = block.Anchored,
                        CanCollide = block.CanCollide,
                        ShowShadow = block.ShowShadow,
                        ASUExtra = extras,
                        BoolValues = mergedBoolValues,
                        NumberValues = mergedNumberValues,
                    }
                    if block.SecondaryPartPosition then entry.SecondaryPartPosition = tostring(block.SecondaryPartPosition) end
                    if block.SecondaryPartRotation then entry.SecondaryPartRotation = tostring(block.SecondaryPartRotation) end
                    if block.Stiffness ~= nil then entry.Stiffness = block.Stiffness end
                    if block.Damping ~= nil then entry.Damping = block.Damping end
                    if block.TargetLength ~= nil then entry.TargetLength = block.TargetLength end
                    if block.MaxLength ~= nil then entry.MaxLength = block.MaxLength end
                    if block.MinLength ~= nil then entry.MinLength = block.MinLength end
                    if block.Length ~= nil then entry.Length = block.Length end
                    if block.AngleLimit ~= nil then entry.AngleLimit = block.AngleLimit end
                    if block.MatchRotation ~= nil then entry.MatchRotation = block.MatchRotation end
                    if block.ShowConstraint ~= nil then entry.ShowConstraint = block.ShowConstraint end
                    if block.ServoTorque ~= nil then entry.ServoTorque = block.ServoTorque end
                    if block.ServoSpeed ~= nil then entry.ServoSpeed = block.ServoSpeed end
                    if block.BarLength ~= nil then entry.BarLength = block.BarLength end
                    if block.WheelTorque ~= nil then entry.WheelTorque = block.WheelTorque end
                    if block.Text then entry.Text = block.Text end
                    if type(block.BindTable) == "table" then
                        entry.BindTable = cloneJsonValue(block.BindTable)
                        pendingBindTables[#pendingBindTables + 1] = entry.BindTable
                    end
                    if entry.ID ~= nil then
                        entriesById[entry.ID] = entry
                        entriesById[tostring(entry.ID)] = entry
                    end
                    table.insert(prs[blockName], entry)
                end
            end
        end
    end
    for _, bindTable in ipairs(pendingBindTables) do
        for _, row in ipairs(bindTable) do
            if type(row) == "table" then
                local target = entriesById[row[1]] or entriesById[tostring(row[1])]
                local bindName = row[2]
                if target and bindName then
                    target.NumberValues = target.NumberValues or {}
                    target.NumberValues[bindName] = tonumber(row[3]) or row[3]
                end
            end
        end
    end
    return prs
end
local function convertMcLaren(rawData)
    local converted = {}
    local invertedBinds = {}
    local idToKey = {}
    for blockName, blocks in pairs(rawData) do
        if type(blocks) == "table" and #blocks > 0 then
            local arr = {}
            for idx, bi in ipairs(blocks) do
                local entry = {}
                entry.ID = bi.ID
                entry.Transparency = bi.Transparency
                entry.Anchored = bi.Anchored
                entry.CanCollide = bi.CanCollide
                entry.CFrame = bi.CFrame
                entry.Size = bi.Size
                if bi.Color then
                    local hex = tostring(bi.Color):gsub("^#","")
                    local r = tonumber(hex:sub(1,2), 16) or 255
                    local g = tonumber(hex:sub(3,4), 16) or 255
                    local b = tonumber(hex:sub(5,6), 16) or 255
                    entry.Col = string.format("%.6f,%.6f,%.6f", r/255, g/255, b/255)
                end
                if bi.CastShadow ~= nil then
                    entry.ShowShadow = bi.CastShadow
                end
                if bi.MValues and type(bi.MValues) == "table" then
                    local numV, boolV = {}, {}
                    for k, v in pairs(bi.MValues) do
                        if type(v) == "number" then
                            numV[k] = v
                        elseif type(v) == "boolean" then
                            boolV[k] = v
                        else
                            numV[k] = v
                        end
                    end
                    if next(numV) then entry.NumberValues = numV end
                    if next(boolV) then entry.BoolValues = boolV end
                end
                if bi.SecCFrame then
                    entry.SecCFrame = bi.SecCFrame
                end
                local knownKeys = {ID=true, Transparency=true, Anchored=true, CanCollide=true,
                    CFrame=true, Size=true, Color=true, CastShadow=true, Binds=true, MValues=true, SecCFrame=true}
                local extra = {}
                for k, v in pairs(bi) do
                    if not knownKeys[k] then extra[k] = v end
                end
                if next(extra) then entry.ASUExtra = extra end
                arr[#arr+1] = entry
                if bi.ID then
                    idToKey[bi.ID] = {blockName = blockName, idx = idx}
                end
                if bi.Binds and type(bi.Binds) == "table" then
                    for _, bindRow in ipairs(bi.Binds) do
                        if type(bindRow) == "table" and bindRow[1] then
                            local sourceID = bindRow[1]
                            local bindName = bindRow[2]
                            local bindValue = bindRow[3]
                            if not invertedBinds[sourceID] then
                                invertedBinds[sourceID] = {}
                            end
                            local bindEntry = {bi.ID, bindName, bindValue}
                            table.insert(invertedBinds[sourceID], bindEntry)
                        end
                    end
                end
            end
            converted[blockName] = arr
        end
    end
    for sourceID, bindList in pairs(invertedBinds) do
        local key = idToKey[sourceID]
        if key then
            local arr = converted[key.blockName]
            if arr and arr[key.idx] then
                arr[key.idx].BindTable = bindList
            end
        end
    end
    return converted
end
local function loadBuildFromFile(fileName, exactPath)
    ensureFolder()
    local json
    if exactPath and isfile(exactPath) then json = readfile(exactPath) end
    local searchPaths = {FOLDER_PREFIX, FOLDER_PATH .. "/", ""}
    for _, root in ipairs(searchPaths) do
        if json then break end
        local paths = {
            root .. fileName .. ".Build",
            root .. fileName .. ".build",
            root .. fileName .. ".json",
            root .. fileName .. ".bh",
            root .. fileName .. ".BH",
            root .. fileName .. ".txt",
            root .. fileName,
        }
        for _, p in ipairs(paths) do
            if isfile(p) then json = readfile(p) ; break end
        end
        if json then break end
    end
    if not json then return nil, nil end
    json = json:match("^%s*(.-)%s*$") or json
    if json:byte(1) == 0xEF and json:byte(2) == 0xBB and json:byte(3) == 0xBF then
        json = json:sub(4)
    end
    if json:find("BuilderHub") or json:find("%[Build%]") then
        local buildLine = json:match("Build%s*=%s*(%b{})")
        if buildLine then
            local okB, decB = pcall(function() return HttpService:JSONDecode(buildLine) end)
            if okB and decB and decB.b and type(decB.b) == "table" then
                local dataObj = decB.b
                for bn, blist in pairs(dataObj) do
                    if type(blist) == "table" then
                        for _, b in ipairs(blist) do
                            if type(b) == "table" then
                                if b.p then b.Position = b.p end
                                if b.r then b.Rotation = b.r end
                                if b.cl then b.Color = b.cl end
                                if b.sz then b.Size = b.sz end
                                if b.a ~= nil then b.Anchored = b.a end
                                if b.cc ~= nil then b.CanCollide = b.cc end
                                if b.ss ~= nil then b.ShowShadow = b.ss end
                                if b.i then b.ID = b.i end
                                if b.nv then b.NumberValues = b.nv end
                                if b.bd then b.BindTable = b.bd end
                            end
                        end
                    end
                end
                return dataObj, "Asu"
            end
        end
    end
    local ok, dec = pcall(function() return HttpService:JSONDecode(json) end)
    if not ok or not dec then
        local compacted = json:gsub("\r\n", " "):gsub("\n", " "):gsub("\r", " "):gsub("%s+", " ")
        ok, dec = pcall(function() return HttpService:JSONDecode(compacted) end)
    end
    if not ok or not dec then return nil, nil end
    if type(dec) == "table" and dec.Data and type(dec.Data) == "table" and not dec.format then
        local inner = dec.Data
        for _, v in pairs(inner) do
            if type(v) == "table" and #v > 0 and type(v[1]) == "table" then
                local fb = v[1]
                if fb.CFrame and (type(fb.CFrame) == "table" or type(fb.CFrame) == "string") then
                    return convertMcLaren(inner), "BH"
                end
            end
        end
    end
    if type(dec) == "table" and #dec >= 2 then
        local cats, dataObj = dec[1], dec[2]
        if type(cats) == "table" and type(dataObj) == "table" then
            for _, blocks in pairs(dataObj) do
                if type(blocks) == "table" and #blocks > 0 then
                    local fb = blocks[1]
                    if type(fb) == "table" and (fb.Position or fb.position) then
                        return dataObj, "Asu"
                    end
                end
            end
        end
    end
    if dec.format and dec.data then
        if dec.format == "Asu" then
            return dec.data, "Asu"
        end
        return dec.data, dec.format
    end
    if type(dec) == "table" and dec.b and type(dec.b) == "table" and dec.t then
        local dataObj = dec.b
        for _, blocks in pairs(dataObj) do
            if type(blocks) == "table" and #blocks > 0 then
                local fb = blocks[1]
                if type(fb) == "table" and (fb.p or fb.cl or fb.i) then
                    for bn, blist in pairs(dataObj) do
                        if type(blist) == "table" then
                            for _, b in ipairs(blist) do
                                if type(b) == "table" then
                                    if b.p then b.Position = b.p end
                                    if b.r then b.Rotation = b.r end
                                    if b.cl then b.Color = b.cl end
                                    if b.sz then b.Size = b.sz end
                                    if b.a ~= nil then b.Anchored = b.a end
                                    if b.cc ~= nil then b.CanCollide = b.cc end
                                    if b.ss ~= nil then b.ShowShadow = b.ss end
                                    if b.i then b.ID = b.i end
                                    if b.nv then b.NumberValues = b.nv end
                                    if b.sv then
                                        b.StringValues = b.sv
                                        if b.sv.ActionName then
                                            b.NumberValues = b.NumberValues or {}
                                        end
                                    end
                                    if b.bd then b.BindTable = b.bd end
                                end
                            end
                        end
                    end
                    return dataObj, "Asu"
                end
            end
        end
    end
    if type(dec) == "table" and not dec.format and #dec == 0 then
        local hasBlockData = false
        for _, v in pairs(dec) do
            if type(v) == "table" and #v > 0 and type(v[1]) == "table" then
                hasBlockData = true
                local fb = v[1]
                if fb.CFrame and type(fb.CFrame) == "string" then
                    return dec, "PRS"
                end
                if fb.CFrame and type(fb.CFrame) == "table" then
                    for _, blocks in pairs(dec) do
                        if type(blocks) == "table" then
                            for _, b in ipairs(blocks) do
                                if type(b) == "table" then
                                    if type(b.Size) == "table" then
                                        b.Size = table.concat({b.Size[1], b.Size[2], b.Size[3]}, ", ")
                                    end
                                    if b.MValues and type(b.MValues) == "table" then
                                        local mv_num, mv_bool = {}, {}
                                        for mk, mv in pairs(b.MValues) do
                                            if type(mv) == "boolean" then
                                                mv_bool[mk] = mv
                                            else
                                                mv_num[mk] = mv
                                            end
                                        end
                                        if next(mv_num) then b.NumberValues = mv_num end
                                        if next(mv_bool) then b.BoolValues = mv_bool end
                                    end
                                    if b.Binds then b.BindTable = b.Binds end
                                    if b.CastShadow ~= nil then b.ShowShadow = b.CastShadow end
                                end
                            end
                        end
                    end
                    return dec, "PRS"
                end
                if fb.Position or fb.position or fb.Pos or fb.pos then
                    return dec, "Asu"
                end
            end
        end
        if hasBlockData then
            return dec, "Asu"
        end
    end
    return dec, "PRS"
end
local _buildFilesCache = nil
local _buildFilesCacheTime = 0
local function equipAllTools()
    local ch = Character or LocalPlayer.Character
    if not ch or not LocalPlayer:FindFirstChild("Backpack") then return end
    local buildToolNames = {"BuildingTool", "PaintingTool", "PropertiesTool", "ScalingTool", "DeleteTool", "TrowelTool", "BindTool"}
    for _, tool in pairs(LocalPlayer.Backpack:GetChildren()) do
        if tool:IsA("Tool") then
            local isBuild = false
            for _, bn in ipairs(buildToolNames) do
                if tool.Name == bn then isBuild = true; break end
            end
            if isBuild then
                pcall(function() tool.Parent = ch end)
            end
        end
    end
    task.wait(0.03)
    for _, tool in pairs(ch:GetChildren()) do
        if tool:IsA("Tool") then
            pcall(function() tool:Activate() end)
        end
    end
end
local function calcSlots(sz)
    if not sz then return 1 end
    local vol = sz.X * sz.Y * sz.Z
    return math.max(1, math.ceil(vol / 8))
end
local function isRegularBlock(blockName)
    return blockName:sub(-5) == "Block"
end
local function buildDataToFlat(buildData, myZone)
    local regularFlat = {}
    local funcFlat = {}
    local sc = Settings.buildScale
    local off = Vector3.new(Settings.buildOffsetX, Settings.buildOffsetY, Settings.buildOffsetZ)
    local BASE_SKY = Settings.skyHeight or 500
    for blockName, blocks in pairs(buildData) do
        if Settings.excludedBlocks[blockName] then continue end
        local effectiveName = blockName
        if Settings.blockReplacements and Settings.blockReplacements[blockName] then
            effectiveName = Settings.blockReplacements[blockName]
        end
        local regular = isRegularBlock(effectiveName)
        for _, bi in pairs(blocks) do
            local relCF = getBlockCF(bi)
            local pos = (relCF.Position * sc) + off
            local scaledCF = CFrame.new(pos) * (relCF - relCF.Position)
            local worldCF = myZone.CFrame:ToWorldSpace(scaledCF)
            local hasSz = bi.Size ~= nil and bi.Size ~= ""
            local sz = hasSz and (strV3(bi.Size) * sc) or nil
            local hasCo = bi.Col ~= nil and bi.Col ~= ""
            local col = hasCo and strCol(bi.Col) or nil
            local mergedBoolValues, mergedNumberValues = mergePropertyMaps(bi.BoolValues, bi.NumberValues, bi.ASUExtra)
            local entry = {
                Name = effectiveName,
                ID = bi.ID,
                worldCF = worldCF,
                skyWorldCF = nil,
                Relative = myZone,
                Size = sz,
                Col = col,
                hasSz = hasSz,
                hasCo = hasCo,
                isRegular = regular,
                slotCount = regular and calcSlots(sz) or 1,
                Transparency = bi.Transparency,
                Anchored = bi.Anchored,
                CanCollide = bi.CanCollide,
                ShowShadow = bi.ShowShadow,
                BoolValues = mergedBoolValues,
                NumberValues = mergedNumberValues,
                BindTable = bi.BindTable,
                ASUExtra = bi.ASUExtra,
                IsTwoPart = (bi.SecondaryPartPosition ~= nil
                    or (bi.ASUExtra and bi.ASUExtra.SecondaryPartPosition ~= nil)
                    or (bi.SecCFrame ~= nil)
                    or (bi.ASUExtra and bi.ASUExtra.SecCFrame ~= nil)),
                SecondaryWorldCF = nil,
            }
            if entry.IsTwoPart then
                local rawSecCF = bi.SecCFrame or (bi.ASUExtra and bi.ASUExtra.SecCFrame)
                if rawSecCF and type(rawSecCF) == "table" and #rawSecCF >= 12 then
                    local secRelCF = CFrame.new(table.unpack(rawSecCF))
                    local secPos = secRelCF.Position
                    local scaledSecPos = Vector3.new(secPos.X * sc, secPos.Y * sc, secPos.Z * sc) + off
                    local secRotCF = secRelCF - secRelCF.Position
                    local secWorldCF = CFrame.new(scaledSecPos) * secRotCF
                    entry.SecondaryWorldCF = myZone.CFrame:ToWorldSpace(secWorldCF)
                else
                    local rawSecPos = bi.SecondaryPartPosition or (bi.ASUExtra and bi.ASUExtra.SecondaryPartPosition)
                    local secPos = parseNums(rawSecPos)
                    local secPosV = #secPos >= 3 and Vector3.new(secPos[1]*sc, secPos[2]*sc, secPos[3]*sc) + off or Vector3.zero
                    local ppRotCF = relCF - relCF.Position
                    local secCF = CFrame.new(secPosV) * ppRotCF
                    entry.SecondaryWorldCF = myZone.CFrame:ToWorldSpace(secCF)
                end
                entry.SpringProps = {}
                local extra = bi.ASUExtra or {}
                local numV = bi.NumberValues or {}
                local function getProp(k)
                    if bi[k] ~= nil then return bi[k] end
                    if numV[k] ~= nil then return numV[k] end
                    if extra[k] ~= nil then return extra[k] end
                    return nil
                end
                local stiff = getProp("Stiffness")
                if stiff then entry.SpringProps.Stiffness = tostring(stiff) end
                local damp = getProp("Damping")
                if damp then entry.SpringProps.Damping = tostring(damp) end
                local tl = getProp("TargetLength")
                if tl then entry.SpringProps.TargetLength = tostring(tl) end
                local mxl = getProp("MaxLength")
                if mxl then entry.SpringProps.MaxLength = tostring(mxl) end
                local mnl = getProp("MinLength")
                if mnl then entry.SpringProps.MinLength = tostring(mnl) end
                local ln = getProp("Length")
                if ln then entry.SpringProps.Length = tostring(ln) end
                local al = getProp("AngleLimit")
                if al then entry.SpringProps.AngleLimit = tostring(al) end
                local mr = getProp("MatchRotation")
                if mr ~= nil then entry.SpringProps.MatchRotation = mr end
                local sc2 = getProp("ShowConstraint")
                if sc2 ~= nil then entry.SpringProps.ShowConstraint = sc2 end
            end
            if regular then
                regularFlat[#regularFlat+1] = entry
            else
                entry.skyWorldCF = worldCF
                funcFlat[#funcFlat+1] = entry
            end
        end
    end
    local AREA = 25
    local HALF = AREA / 2
    local SPACING = 3
    local COLS = math.floor(AREA / SPACING)
    local PER_LAYER = COLS * COLS
    local cx = myZone.Position.X
    local cz = myZone.Position.Z
    local startY = myZone.Position.Y + 20
    for i, v in ipairs(regularFlat) do
        local idx = i - 1
        local layer = math.floor(idx / PER_LAYER)
        local inLayer = idx % PER_LAYER
        local col = inLayer % COLS
        local row = math.floor(inLayer / COLS)
        local x = cx - HALF + col * SPACING + math.random(0, 1)
        local z = cz - HALF + row * SPACING + math.random(0, 1)
        local y = startY + layer * SPACING
        v.skyWorldCF = CFrame.new(x, y, z) * (v.worldCF - v.worldCF.Position)
    end
    local flat = {}
    for _, v in ipairs(regularFlat) do flat[#flat+1] = v end
    for _, v in ipairs(funcFlat) do flat[#flat+1] = v end
    return flat
end
local BLOCKED_PROPS = {Health=true, LastGlobalTick=true, Anchored=true}
local function applyNumberValues(b, numVals, propRF)
    if not numVals or not b or type(numVals) ~= "table" then return end
    for propName, propVal in pairs(numVals) do
        if BLOCKED_PROPS[propName] then continue end
        local remotePropName = propName
        if b.Name == "Piston" and propName == "ExtendLength" then
            remotePropName = "Piston length"
        elseif b.Name == "Piston" and propName == "Speed" then
            remotePropName = "Piston speed"
        elseif b.Name == "Piston" and propName == "LastDirection" then
            remotePropName = "Piston direction"
        elseif b.Name == "Servo" and propName == "Angle" then
            remotePropName = "Servo angle"
        elseif b.Name == "Servo" and propName == "Speed" then
            remotePropName = "Servo speed"
        elseif b.Name == "JetTurbine" and propName == "Speed" then
            remotePropName = "Jet speed"
        elseif b.Name == "JetTurbine" and (propName == "Force" or propName == "JetForce" or propName == "MaxForce") then
            remotePropName = "Jet force"
        elseif b.Name == "Motor" and propName == "MaxSpeed" then
            remotePropName = "Max speed"
        elseif b.Name == "Motor" and propName == "WheelTorque" then
            remotePropName = "Wheel torque"
        elseif b.Name == "Motor" and propName == "ReverseSpin" then
            remotePropName = "Reverse spin"
        end
        local numericVal = tonumber(propVal)
        if numericVal == nil and type(propVal) == "boolean" then
            numericVal = propVal and 1 or 0
        end
        if numericVal == nil then numericVal = 0 end
        pcall(function()
            for _, target in ipairs({b, b.PPart}) do
                if target then
                    local pv = target:FindFirstChild(propName) or target:FindFirstChild(propName, true)
                    if not pv and remotePropName ~= propName then
                        pv = target:FindFirstChild(remotePropName) or target:FindFirstChild(remotePropName, true)
                    end
                    if pv then
                        if pv:IsA("NumberValue") or pv:IsA("IntValue") then
                            pv.Value = numericVal
                        elseif pv:IsA("BoolValue") then
                            pv.Value = numericVal ~= 0
                        end
                    end
                end
            end
        end)
        if propRF then
            task.spawn(function() pcall(function() propRF:InvokeServer(remotePropName, {b}, tostring(numericVal)) end) end)
        end
    end
end
local PROP_TIMEOUT = 0.5
local function invokeWithTimeout(rf, args, timeout)
    if not rf then return false end
    local done = false
    local ok = false
    task.spawn(function()
        ok = pcall(function() rf:InvokeServer(unpack(args)) end)
        done = true
    end)
    local t0 = tick()
    while not done and tick() - t0 < (timeout or PROP_TIMEOUT) do
        task.wait(0.05)
        if stopBuild then return false end
    end
    return ok
end
local function firePropertyRF(propRF, ...)
    if not propRF then return false end
    local args = {...}
    task.spawn(function() pcall(function() propRF:InvokeServer(unpack(args)) end) end)
    return true
end
local function activateButtonBlock(buttonBlock, pistonBlock)
    if not buttonBlock then return false end
    local inputLocalScript = ReplicatedStorage:FindFirstChild("InputLocalScript")
    if not inputLocalScript then return false end
    local queueRF = inputLocalScript:FindFirstChild("QueueBlocksRequest")
    if not queueRF then return false end
    local currentChar = LocalPlayer.Character or Character
    if not currentChar then return false end
    local args = {
        {
            pistonBlock or buttonBlock,
            true,
            false,
            buttonBlock,
            currentChar,
            true,
            false,
            true,
            true,
            false
        }
    }
    return pcall(function()
        queueRF:FireServer(args)
    end)
end
local function activatePistonViaQueue(pistonBlock, buttonBlock)
    if not pistonBlock then return false end
    local currentChar = LocalPlayer.Character or Character
    if not currentChar then return false end
    local inputLocalScript = ReplicatedStorage:FindFirstChild("InputLocalScript")
    if not inputLocalScript then return false end
    local queueRF = inputLocalScript:FindFirstChild("QueueBlocksRequest")
    if not queueRF then return false end
    local args = {
        {
            pistonBlock,
            true,
            false,
            buttonBlock or false,
            currentChar,
            true,
            false,
            true,
            true,
            false
        }
    }
    return pcall(function()
        queueRF:FireServer(args)
    end)
end
local function getPropertiesRF()
    local backpack = LocalPlayer:FindFirstChild("Backpack")
    local propTool = (Character and Character:FindFirstChild("PropertiesTool")) or (backpack and backpack:FindFirstChild("PropertiesTool"))
    if not propTool then
        equipAllTools()
        propTool = (Character and Character:FindFirstChild("PropertiesTool")) or (backpack and backpack:FindFirstChild("PropertiesTool"))
    end
    return propTool and propTool:FindFirstChild("SetPropertieRF")
end
local function getEntrySizeVector(v)
    if not v then return nil end
    local raw = v.Size or v.size
    if typeof(raw) == "Vector3" then return raw end
    if type(raw) == "table" then
        return Vector3.new(tonumber(raw[1]) or 0, tonumber(raw[2]) or 0, tonumber(raw[3]) or 0)
    end
    if type(raw) == "string" then
        local nums = parseNums(raw)
        if #nums >= 3 then return Vector3.new(nums[1], nums[2], nums[3]) end
    end
    return nil
end
local function shouldLegacySwitch(entry)
    if not entry or not entry.block or not entry.v or entry.block.Name ~= "Switch" then return false end
    local bv = entry.v.BoolValues
    if bv and bv.Legacy == false then return false end
    return true
end
local function applyLegacySwitches(styledList, propRF)
    propRF = propRF or getPropertiesRF()
    if not propRF then return 0 end
    local targets = {}
    for _, entry in ipairs(styledList or {}) do
        if shouldLegacySwitch(entry) then
            targets[#targets + 1] = entry.block
        end
    end
    if #targets == 0 then return 0 end
    for i = 1, #targets, 40 do
        local chunk = {}
        for j = i, math.min(i + 39, #targets) do chunk[#chunk + 1] = targets[j] end
        pcall(function() propRF:InvokeServer("Legacy", chunk) end)
        task.wait(0.05)
    end
    return #targets
end
local function applyBoolValues(b, boolVals, propRF)
    if not boolVals or not b or type(boolVals) ~= "table" then return end
    for propName, propVal in pairs(boolVals) do
        if BLOCKED_PROPS[propName] then continue end
        local desired = propVal == true
        local currentValue = nil
        pcall(function()
            for _, target in ipairs({b, b.PPart}) do
                if target then
                    local pv = target:FindFirstChild(propName) or target:FindFirstChild(propName, true)
                    if pv and pv:IsA("BoolValue") then
                        if currentValue == nil then currentValue = pv.Value end
                    end
                end
            end
        end)
        local needToggle = false
        if currentValue == nil then
            needToggle = desired
        else
            needToggle = currentValue ~= desired
        end
        if propRF and needToggle then
            firePropertyRF(propRF, propName, {b})
        end
    end
end
local TRANSPARENCY_STEPS = {0, 0.25, 0.5, 0.75, 1}
local function getTransparencyStepIndex(value)
    local bestIndex = 1
    local bestDiff = math.huge
    for i, stepValue in ipairs(TRANSPARENCY_STEPS) do
        local diff = math.abs((tonumber(value) or 0) - stepValue)
        if diff < bestDiff then
            bestDiff = diff
            bestIndex = i
        end
    end
    return bestIndex
end
local function setBlockProperties(b, v, propRF, skipTransp)
    if not b or not b:FindFirstChild("PPart") then return end
    if not propRF then
        equipAllTools()
        local propTool = Character:FindFirstChild("PropertiesTool")
        propRF = propTool and propTool:FindFirstChild("SetPropertieRF")
        if not propRF then return end
    end
    if v.Transparency ~= nil and not skipTransp then
        local transparency = tonumber(v.Transparency)
        if transparency then
            transparency = math.clamp(transparency, 0, 1)
            if propRF then
                firePropertyRF(propRF, "Transparency", {b}, tostring(math.floor(transparency * 100 + 0.5)))
            end
        end
    end
    if v.CanCollide ~= nil and not isSpecialPropBlock(b.Name) then
        if propRF and b.PPart.CanCollide ~= (v.CanCollide == true) then firePropertyRF(propRF, "Collision", {b}) end
    end
    if v.ShowShadow ~= nil then
        if propRF and b.PPart.CastShadow ~= (v.ShowShadow == true) then firePropertyRF(propRF, "Cast shadow", {b}) end
    end
    applyBoolValues(b, v.BoolValues, propRF)
    applyNumberValues(b, v.NumberValues, propRF)
end
local function isMoveWeldBlock(name)
    return name == "Piston" or name == "Hinge"
end
local function isRotateConstraintBlock(name)
    return name == "Bar" or name == "Rope" or name == "Spring"
end
local function pasteBuild(buildData, statusCb, zoneOverride)
    if not buildData or isBuilding then return false end
    isBuilding = true
    stopBuild = false
    local teamLeaderName = nil
    local isTeamLeader = false
    pcall(function()
        local myTeam = LocalPlayer.Team
        if myTeam then
            local tlObj = myTeam:FindFirstChild("TeamLeader")
            if tlObj then
                teamLeaderName = tlObj.Value and tostring(tlObj.Value) or tostring(tlObj.Value)
                if not teamLeaderName or teamLeaderName == "" then
                    pcall(function()
                        teamLeaderName = tlObj.Value.Name
                    end)
                end
                isTeamLeader = (teamLeaderName == LocalPlayer.Name)
            end
        end
    end)
    shareBlocksOriginal = false
    pcall(function()
        local settingsFolder = LocalPlayer:FindFirstChild("Settings")
        if settingsFolder then
            local sbVal = settingsFolder:FindFirstChild("ShareBlocks")
            if sbVal then
                shareBlocksOriginal = (sbVal.Value == true)
            end
        end
    end)
    local shareBlocks = shareBlocksOriginal
    pcall(function()
        local settingsFolder = LocalPlayer:FindFirstChild("Settings")
        if settingsFolder then
            local sbVal = settingsFolder:FindFirstChild("ShareBlocks")
            if sbVal then
                shareBlocks = (sbVal.Value == true)
            end
        end
    end)
    if isTeamLeader and not shareBlocks then
        shareBlocks = true
        pcall(function()
            local settingsFolder = LocalPlayer:FindFirstChild("Settings")
            if not settingsFolder then
                settingsFolder = Instance.new("Folder")
                settingsFolder.Name = "Settings"
                settingsFolder.Parent = LocalPlayer
            end
            local sbVal = settingsFolder:FindFirstChild("ShareBlocks")
            if not sbVal then
                sbVal = Instance.new("BoolValue")
                sbVal.Name = "ShareBlocks"
                sbVal.Parent = settingsFolder
            end
            sbVal.Value = true
        end)
    end
    local buildTargetName = LocalPlayer.Name
    if not isTeamLeader and shareBlocks and teamLeaderName then
        buildTargetName = teamLeaderName
    end
    buildStartTime = tick()
    local myZone = zoneOverride or getPlayerZone(LocalPlayer)
    if not myZone then isBuilding = false ; return false end
    local flat = buildDataToFlat(buildData, myZone)
    local total = #flat
    buildTotalBlocks = total
    if total == 0 then isBuilding = false ; return false end
    local folder = BlocksFolder:FindFirstChild(buildTargetName)
    if not folder then
        folder = Instance.new("Folder")
        folder.Name = buildTargetName
        folder.Parent = BlocksFolder
    end
    equipAllTools()
    local placeTool = Character:FindFirstChild("BuildingTool")
    local scaleTool = Character:FindFirstChild("ScalingTool")
    local paintTool = Character:FindFirstChild("PaintingTool")
    local deleteTool = Character:FindFirstChild("DeleteTool") or Character:FindFirstChild("DeletingTool")
    local bindTool = Character:FindFirstChild("BindTool")
    local function updProg(msg, pct)
        if statusCb then statusCb(msg, pct) end
        local safePct = math.clamp(tonumber(pct) or 0, 0, 100)
        local pctInt = math.floor(safePct + 0.5)
        if StatusLabelRef then
            StatusLabelRef.Text = "  " .. tostring(msg or "")
        end
        if ProgressBarFillRef then
            TweenService:Create(ProgressBarFillRef, TweenInfo.new(0.12), {Size = UDim2.new(safePct / 100, 0, 1, 0)}):Play()
        end
        if DupePercentLabelRef then
            DupePercentLabelRef.Text = pctInt .. "%"
        end
        if DupeInfoLabelRef then
            local remaining = math.max(0, math.floor(buildTotalBlocks * (100 - safePct) / 100))
            local elapsed = buildStartTime > 0 and (tick() - buildStartTime) or 0
            local etaStr = ""
            if safePct > 2 and elapsed > 1 then
                local totalEst = elapsed / (safePct / 100)
                local eta = math.max(0, totalEst - elapsed)
                if eta >= 60 then
                    etaStr = string.format(" | ETA %dm %ds", math.floor(eta/60), math.floor(eta % 60))
                else
                    etaStr = string.format(" | ETA %ds", math.floor(eta))
                end
            end
            DupeInfoLabelRef.Text = "  " .. tostring(msg or "") .. "  |  " .. remaining .. " left" .. etaStr
        end
        if InfProgressLabelRef and InfProgressFillRef then
            local isInf = tostring(msg or ""):sub(1, 3) == "INF"
            InfProgressLabelRef.Visible = isInf
            InfProgressFillRef.Parent.Visible = isInf
            if isInf then
                InfProgressLabelRef.Text = string.format("INF %d%%", pctInt)
                TweenService:Create(InfProgressFillRef, TweenInfo.new(0.08), {Size = UDim2.new(safePct / 100, 0, 1, 0)}):Play()
            end
        end
    end
    local function waitForN(minN, maxWait)
        local t0 = tick()
        local lastN, sameFor = 0, 0
        local stableNeed = minN > 200 and 0.4 or 0.6
        repeat
            task.wait(0.15)
            local n = #folder:GetChildren()
            if n == lastN then sameFor = sameFor + 0.15 else sameFor = 0 end
            lastN = n
        until (lastN >= minN and sameFor >= stableNeed) or tick()-t0 > maxWait or stopBuild
        return lastN
    end
    local function findNearest(name, skyPos, list, used)
        local best, bestD = nil, math.huge
        for _, b in ipairs(list) do
            if b and b.Parent and not used[b] and b.Name == name then
                local ppart = b:FindFirstChild("PPart")
                if ppart and ppart.Parent then
                    local d = (ppart.Position - skyPos).Magnitude
                    if d < bestD then bestD = d ; best = b end
                end
            end
        end
        if best then used[best] = true end
        return best
    end
    local placeRF = placeTool and placeTool:FindFirstChild("RF")
    local scaleRF = scaleTool and scaleTool:FindFirstChild("RF")
    local function forceAnchorBlocks(baseList)
        if not propertiesRF then return end
        local needAnchor = {}
        for _, b in ipairs(baseList) do
            if b and b:FindFirstChild("PPart") and not b.PPart.Anchored then
                needAnchor[#needAnchor+1] = b
            end
        end
        if #needAnchor > 0 then
            local batchSize = 50
            for i = 1, #needAnchor, batchSize do
                local batch = {}
                for j = i, math.min(i + batchSize - 1, #needAnchor) do
                    batch[#batch+1] = needAnchor[j]
                end
                pcall(function() propertiesRF:InvokeServer("Anchored", batch) end)
                if i + batchSize <= #needAnchor then task.wait(0.03) end
            end
        end
    end
    local paintRF = (paintTool and paintTool:FindFirstChild("RF"))
        or (LocalPlayer.Backpack:FindFirstChild("PaintingTool") and LocalPlayer.Backpack.PaintingTool:FindFirstChild("RF"))
    local deleteRF = deleteTool and deleteTool:FindFirstChild("RF")
    local propertiesTool = Character:FindFirstChild("PropertiesTool")
    local propertiesRF = propertiesTool and propertiesTool:FindFirstChild("SetPropertieRF")
    local bindRF = bindTool and bindTool:FindFirstChild("RF")
    local placedById = {}
    local function fireScale(b, sz, cf)
        if not scaleRF or not b then return end
        task.spawn(function()
            pcall(function() scaleRF:InvokeServer(b, sz, cf) end)
        end)
    end
    local function fastPlace(v)
        if not placeRF then return end
        task.spawn(function()
            pcall(function()
                if v.IsTwoPart and v.SecondaryWorldCF then
                    placeRF:InvokeServer(
                        v.Name, getBlockID(v.Name), v.Relative,
                        v.Relative.CFrame:ToObjectSpace(v.skyWorldCF),
                        true,
                        v.SecondaryWorldCF,
                        v.skyWorldCF
                    )
                else
                    placeRF:InvokeServer(
                        v.Name, getBlockID(v.Name), v.Relative,
                        v.Relative.CFrame:ToObjectSpace(v.skyWorldCF),
                        true
                    )
                end
            end)
        end)
    end
    local function fastRescale(b, cf, sz)
        if not b or not b:FindFirstChild("PPart") then return false end
        pcall(function()
            b.PPart.Size = sz
            b.PPart.CFrame = cf
        end)
        if scaleRF then
            fireScale(b, sz, cf)
            return true
        end
        return false
    end
    local function batchPaintSync(pairs_list)
        if not paintRF or #pairs_list == 0 then return end
        task.spawn(function()
            pcall(function() paintRF:InvokeServer(pairs_list) end)
            task.wait(0.5)
            for _, pair in ipairs(pairs_list) do
                local b = pair[1]
                local col = pair[2]
                if b and b.Parent and col then
                    local c3 = strCol(tostring(col))
                    pcall(function()
                        for _, desc in ipairs(b:GetDescendants()) do
                            if desc:IsA("Decal") then
                                desc.Color3 = c3
                            end
                        end
                    end)
                end
            end
        end)
    end
    local function fastMove(b, cf)
        if not b or not b:FindFirstChild("PPart") then return end
        pcall(function() b.PPart.CFrame = cf end)
        if scaleRF then
            fireScale(b, b.PPart.Size, cf)
        end
    end
        local PLACE_BATCH = 60
    local STYLE_BATCH = 90
    local MOVE_BATCH = 90
    local function runPlacePhase(subset, label, p0, p1)
            local BATCH = 60
            local delayTime = Settings.buildSpeed > 0 and Settings.buildSpeed * 0.01 or 0
            for i = 1, #subset do
                    if stopBuild then break end
                    fastPlace(subset[i])
                    if delayTime > 0 and i % BATCH == 0 then
                        task.wait(delayTime)
                    end
            end
            updProg(label .. #subset .. " placed", p1)
    end
    local function runStylePhase(subset, baseList, used, p0, p1)
                local regularStyled = {}
                local funcStyled = {}
                local paintQueue = {}
                local unmatched = {}
                local nameGroups = {}
                for _, blk in ipairs(baseList) do
                        if blk and blk.Parent and blk.Name then
                                nameGroups[blk.Name] = nameGroups[blk.Name] or {}
                                table.insert(nameGroups[blk.Name], blk)
                        end
                end
                local nameIdx = {}
                for i = 1, #subset do
                        if stopBuild then break end
                        local v = subset[i]
                        local b = nil
                        nameIdx[v.Name] = (nameIdx[v.Name] or 0) + 1
                        local group = nameGroups[v.Name]
                        if group then
                                for j = nameIdx[v.Name], #group do
                                        local candidate = group[j]
                                        if candidate and candidate.Parent and not used[candidate] and candidate:FindFirstChild("PPart") then
                                                b = candidate
                                                used[b] = true
                                                nameIdx[v.Name] = j
                                                break
                                        end
                                end
                        end
                        if not b then
                                b = findNearest(v.Name, v.skyWorldCF.Position, baseList, used)
                        end
                        if b and b:FindFirstChild("PPart") then
                                if v.ID ~= nil then
                                        placedById[v.ID] = b
                                        placedById[tostring(v.ID)] = b
                                end
                                if v.isRegular then
                                        if v.hasCo and v.Col then
                                                paintQueue[#paintQueue+1] = {b, v.Col}
                                        end
                                        if v.hasSz and v.Size then
                                                fastRescale(b, v.skyWorldCF, v.Size)
                                                regularStyled[#regularStyled+1] = {block=b, worldCF=v.worldCF, v=v}
                                        else
                                                pcall(function() b.PPart.CFrame = v.skyWorldCF end)
                                                regularStyled[#regularStyled+1] = {block=b, worldCF=v.worldCF, v=v}
                                        end
                                else
                                        funcStyled[#funcStyled+1] = {block=b, worldCF=v.worldCF, v=v}
                                end
                        else
                                unmatched[#unmatched+1] = v
                        end
                end
                if #unmatched > 0 then
                        updProg("Retrying " .. #unmatched .. " unmatched blocks...", p0 + 60)
                        task.wait(1.5)
                        local refreshedBase = folder:GetChildren()
                        local refreshedGroups = {}
                        for _, blk in ipairs(refreshedBase) do
                                if blk and blk.Parent and blk.Name and not used[blk] then
                                        refreshedGroups[blk.Name] = refreshedGroups[blk.Name] or {}
                                        table.insert(refreshedGroups[blk.Name], blk)
                                end
                        end
                        for _, v in ipairs(unmatched) do
                                if stopBuild then break end
                                local b = nil
                                local grp = refreshedGroups[v.Name]
                                if grp then
                                        for j = 1, #grp do
                                                local candidate = grp[j]
                                                if candidate and candidate.Parent and not used[candidate] and candidate:FindFirstChild("PPart") then
                                                        b = candidate
                                                        used[b] = true
                                                        break
                                                end
                                        end
                                end
                                if not b then
                                        b = findNearest(v.Name, v.skyWorldCF and v.skyWorldCF.Position or v.worldCF.Position, refreshedBase, used)
                                end
                                if b and b:FindFirstChild("PPart") then
                                        used[b] = true
                                        if v.ID ~= nil then
                                                placedById[v.ID] = b
                                                placedById[tostring(v.ID)] = b
                                        end
                                        if v.isRegular then
                                                if v.hasCo and v.Col then
                                                        paintQueue[#paintQueue+1] = {b, v.Col}
                                                end
                                                if v.hasSz and v.Size then
                                                        fastRescale(b, v.skyWorldCF, v.Size)
                                                        regularStyled[#regularStyled+1] = {block=b, worldCF=v.worldCF, v=v}
                                                else
                                                        pcall(function() b.PPart.CFrame = v.skyWorldCF end)
                                                        regularStyled[#regularStyled+1] = {block=b, worldCF=v.worldCF, v=v}
                                                end
                                        else
                                                funcStyled[#funcStyled+1] = {block=b, worldCF=v.worldCF, v=v}
                                        end
                                end
                        end
                end
                updProg("Painting " .. #paintQueue .. " blocks...", p0 + 70)
                if #paintQueue > 0 then
                        batchPaintSync(paintQueue)
                end
                local allStyled = {}
                for _, e in ipairs(regularStyled) do allStyled[#allStyled+1] = e end
                for _, e in ipairs(funcStyled) do allStyled[#allStyled+1] = e end
                return allStyled
        end
    local function applyBindTables(styledList, p0, p1)
        if not bindTool or not bindTool.Parent then
            bindTool = Character:FindFirstChild("BindTool") or LocalPlayer.Backpack:FindFirstChild("BindTool")
            if bindTool and bindTool.Parent ~= Character then bindTool.Parent = Character ; task.wait(0.05) end
            bindRF = bindTool and bindTool:FindFirstChild("RF")
        end
        if not bindRF then updProg("No BindTool RF, skipping binds", p0) return end
        local unbindRF = bindTool and bindTool:FindFirstChild("UnbindRF")
        local hasAnyBinds = false
        for _, e in ipairs(styledList) do
            if e.v and type(e.v.BindTable) == "table" then
                local bt = e.v.BindTable
                local cnt = 0
                for _ in pairs(bt) do cnt = cnt + 1 end
                if cnt > 0 then hasAnyBinds = true break end
            end
        end
        if not hasAnyBinds then return end
        do
            local unbound = {}
            for _, entry in ipairs(styledList) do
                if stopBuild then break end
                local bt = entry.v and entry.v.BindTable
                if type(bt) == "table" then
                    local sb = entry.block
                    if sb and unbindRF and not unbound[sb] then
                        unbound[sb] = true
                        invokeWithTimeout(unbindRF, {{sb}})
                    end
                end
            end
        end
        local done = 0
        local total = 0
        for _, entry in ipairs(styledList) do
            local bt = entry.v and entry.v.BindTable
            if type(bt) == "table" then
                for _ in pairs(bt) do total = total + 1 end
            end
        end
        for i, entry in ipairs(styledList) do
            if stopBuild then break end
            local bindTable = entry.v and entry.v.BindTable
            if type(bindTable) ~= "table" then continue end
            local seatBlock = entry.block
            if not seatBlock then continue end
            local isSwitchType = seatBlock.Name:find("Switch") ~= nil
                or seatBlock.Name:find("Delay") ~= nil
                or seatBlock.Name:find("Sensor") ~= nil
            local actionMap = {}
            for _, bindRow in pairs(bindTable) do
                if type(bindRow) ~= "table" then continue end
                local targetBlock = placedById[bindRow[1]] or placedById[tostring(bindRow[1])]
                local bindName = bindRow[2]
                local bindValue = tonumber(bindRow[3]) or bindRow[3]
                if not targetBlock or not bindName then continue end
                local bindObject = targetBlock:FindFirstChild(bindName) or targetBlock:FindFirstChild(bindName, true)
                if not bindObject then
                    pcall(function() bindObject = targetBlock:WaitForChild(bindName, 3) end)
                    if not bindObject then
                        pcall(function() bindObject = targetBlock:FindFirstChild(bindName, true) end)
                    end
                end
                if not bindObject then continue end
                local actionName
                if bindName == "BindUp" then
                    actionName = "Push"
                elseif bindName == "BindDown" then
                    actionName = "Pull"
                elseif bindName == "BindFire" or bindName == "BindActivate" then
                    actionName = "Activate"
                else
                    actionName = bindName:gsub("^Bind", "")
                end
                if not actionMap[actionName] then
                    actionMap[actionName] = {objs = {}, keys = {}}
                end
                table.insert(actionMap[actionName].objs, bindObject)
                table.insert(actionMap[actionName].keys, bindValue)
                done = done + 1
            end
            for actName, group in pairs(actionMap) do
                local firstArg = {[actName] = group.objs}
                local keyVal = #group.keys == 1 and group.keys[1] or group.keys
                local thirdArg = isSwitchType and {} or {[actName] = keyVal}
                if isSwitchType then
                    task.spawn(function()
                        pcall(function() bindRF:InvokeServer(firstArg, seatBlock, thirdArg, false) end)
                    end)
                else
                    invokeWithTimeout(bindRF, {firstArg, seatBlock, thirdArg, false})
                end
            end
            if i % 5 == 0 then task.wait() end
        end
        if done > 0 then updProg("Bound " .. done .. " controls", p1) end
    end
    local function applyPropertiesPhase(styledList, p0, p1, skipTransp)
        if not propertiesRF then updProg("No PropertiesTool RF, skipping props", p0) return end
        task.wait(0.05)
        local pbTotal = 0
        for _, entry in ipairs(styledList) do
            if not entry.block or not entry.v then continue end
            local v = entry.v
            local isSwitch = entry.block.Name == "Switch"
            if isSwitch or (v.NumberValues and next(v.NumberValues)) or (v.BoolValues and next(v.BoolValues)) or (v.SpringProps and next(v.SpringProps)) then
                pbTotal = pbTotal + 1
            end
        end
        local pbDone = 0
        local numValBatch = {}
        for _, entry in ipairs(styledList) do
            if stopBuild then break end
            if not entry.block or not entry.v then continue end
            local v = entry.v
            local b = entry.block
            if b.Name == "Switch" and shouldLegacySwitch(entry) then
                v.BoolValues = v.BoolValues or {}
                if v.BoolValues.Legacy == nil then
                    v.BoolValues.Legacy = true
                end
            end
            if not ((v.NumberValues and next(v.NumberValues)) or (v.BoolValues and next(v.BoolValues)) or (v.SpringProps and next(v.SpringProps))) then continue end
            applyBoolValues(b, v.BoolValues, propertiesRF)
            applyNumberValues(b, v.NumberValues, propertiesRF)
            if v.SpringProps and next(v.SpringProps) then
                local sp = v.SpringProps
                if sp.Stiffness then firePropertyRF(propertiesRF, "Stiffness", {b}, sp.Stiffness) end
                if sp.Damping then firePropertyRF(propertiesRF, "Damping", {b}, sp.Damping) end
                if sp.TargetLength then firePropertyRF(propertiesRF, "Target length", {b}, sp.TargetLength) end
                if sp.MaxLength then firePropertyRF(propertiesRF, "Max length", {b}, sp.MaxLength) end
                if sp.MinLength then firePropertyRF(propertiesRF, "Min length", {b}, sp.MinLength) end
                if sp.Length then firePropertyRF(propertiesRF, "Length", {b}, sp.Length) end
                if sp.AngleLimit then firePropertyRF(propertiesRF, "Angle limit", {b}, sp.AngleLimit) end
                if sp.MatchRotation then firePropertyRF(propertiesRF, "Match rotation", {b}) end
                if sp.ShowConstraint then firePropertyRF(propertiesRF, "Show constraint", {b}) end
            end
            pbDone = pbDone + 1
            if pbDone % 30 == 0 then task.wait() end
        end
        updProg("Properties done", p1)
    end
    local function runMovePhase(styledList, p0, p1)
            local moveOpRF = nil
            local trowelTool = Character:FindFirstChild("TrowelTool") or LocalPlayer.Backpack:FindFirstChild("TrowelTool")
            if trowelTool then
                    moveOpRF = trowelTool:FindFirstChild("OperationRF")
                    if trowelTool.Parent ~= Character then trowelTool.Parent = Character ; task.wait(0.05) end
            end
            for i, entry in ipairs(styledList) do
                    if stopBuild then break end
                    local b = entry.block
                    if b and b:FindFirstChild("PPart") then
                            local cf = entry.worldCF
                            local isBlock = b.Name:sub(-5) == "Block"
                            pcall(function() b.PPart.CFrame = cf end)
                            if isBlock and scaleRF then
                                    task.spawn(function()
                                            pcall(function() scaleRF:InvokeServer(b, b.PPart.Size, cf) end)
                                    end)
                            elseif not isBlock and moveOpRF then
                                    task.spawn(function()
                                            pcall(function() moveOpRF:InvokeServer({b}, cf, cf, "Move") end)
                                    end)
                            end
                    end
            end
            updProg("Moved " .. #styledList .. " blocks", p1)
    end
    local function deleteBlock(b)
        if not b or not b.Parent then return false end
        local ok = false
        if deleteRF then
            ok = pcall(function() deleteRF:InvokeServer(b) end) or ok
            ok = pcall(function() deleteRF:InvokeServer({b}) end) or ok
            ok = pcall(function() deleteRF:InvokeServer({{b}}) end) or ok
        end
        if not ok then
            pcall(function() b:Destroy() end)
        end
        return true
    end
    local function deletePlacedEntries(entries, p0, p1)
        local baseList = folder:GetChildren()
        local used = {}
        local deleted = 0
        for i, v in ipairs(entries) do
            if stopBuild then break end
            local b = findNearest(v.Name, v.skyWorldCF.Position, baseList, used)
            if b and deleteBlock(b) then
                deleted = deleted + 1
            end
            if i % PLACE_BATCH == 0 then
                task.wait()
                updProg("INF deleting saved blocks " .. i .. "/" .. #entries, p0 + math.floor(i / #entries * (p1 - p0)))
            end
        end
        task.wait(0.15)
        return deleted
    end
    equipAllTools()
    placeTool = Character:FindFirstChild("BuildingTool")
    scaleTool = Character:FindFirstChild("ScalingTool")
    paintTool = Character:FindFirstChild("PaintingTool")
    deleteTool = Character:FindFirstChild("DeleteTool") or Character:FindFirstChild("DeletingTool")
    propertiesTool = Character:FindFirstChild("PropertiesTool")
    bindTool = Character:FindFirstChild("BindTool")
    placeRF = placeTool and placeTool:FindFirstChild("RF")
    scaleRF = scaleTool and scaleTool:FindFirstChild("RF")
    paintRF = (paintTool and paintTool:FindFirstChild("RF"))
        or (LocalPlayer.Backpack:FindFirstChild("PaintingTool") and LocalPlayer.Backpack.PaintingTool:FindFirstChild("RF"))
    deleteRF = deleteTool and deleteTool:FindFirstChild("RF")
    propertiesRF = propertiesTool and propertiesTool:FindFirstChild("SetPropertieRF")
    bindRF = bindTool and bindTool:FindFirstChild("RF")
    local pistonFlat, restFlat = {}, {}
    for _, v in ipairs(flat) do
        if v.Name == "Piston" then
            pistonFlat[#pistonFlat + 1] = v
        else
            restFlat[#restFlat + 1] = v
        end
    end
    local allStyled, styledPistons = {}, {}
    if #pistonFlat > 0 and not stopBuild then
        updProg("Placing " .. #pistonFlat .. " pistons...", 0)
        runPlacePhase(pistonFlat, "Pistons ", 0, 15)
        if stopBuild then isBuilding = false ; setStatus("Stopped") ; return false end
        updProg("Waiting for pistons...", 16)
        waitForN(math.floor(#pistonFlat * 0.95), math.max(5, #pistonFlat * 0.08))
        styledPistons = runStylePhase(pistonFlat, folder:GetChildren(), {}, 18, 30)
        if stopBuild then isBuilding = false ; setStatus("Stopped") ; return false end
        updProg("Moving " .. #styledPistons .. " pistons...", 30)
        runMovePhase(styledPistons, 30, 40)
        if stopBuild then isBuilding = false ; setStatus("Stopped") ; return false end
        updProg("Piston properties (no transparency)...", 40)
        applyPropertiesPhase(styledPistons, 40, 50, true)
        local pistonsToActivate = {}
        for _, entry in ipairs(styledPistons) do
            local ld = entry.v and entry.v.NumberValues and entry.v.NumberValues.LastDirection
            if entry.block and entry.block:FindFirstChild("PPart") and ld == 1 then
                pistonsToActivate[#pistonsToActivate + 1] = {block = entry.block, worldCF = entry.worldCF}
            end
        end
        if #pistonsToActivate >= 2 and not stopBuild then
            updProg("Pre-positioning pistons (moving up 10k studs)...", 48)
            local trowelTool = Character:FindFirstChild("TrowelTool") or LocalPlayer.Backpack:FindFirstChild("TrowelTool")
            if trowelTool then
                if trowelTool.Parent ~= Character then trowelTool.Parent = Character ; task.wait(0.05) end
                local moveOpRF = trowelTool:FindFirstChild("OperationRF")
                if moveOpRF then
                    for _, pd in ipairs(pistonsToActivate) do
                        local b = pd.block
                        if b and b:FindFirstChild("PPart") then
                            local currentCF = b:GetPivot()
                            local highCF = currentCF * CFrame.new(0, 10000, 0)
                            pcall(function() b.PPart.CFrame = highCF end)
                            task.spawn(function()
                                pcall(function() moveOpRF:InvokeServer({b}, currentCF, highCF, "Move") end)
                            end)
                            task.wait(0.1)
                        end
                    end
                    task.wait(0.5)
                    local pistonSet = {}
                    for _, pd in ipairs(pistonsToActivate) do pistonSet[pd.block] = true end
                    local otherPositions = {}
                    for _, b in ipairs(folder:GetChildren()) do
                        if not pistonSet[b] and b:FindFirstChild("PPart") then
                            otherPositions[#otherPositions + 1] = b.PPart.Position
                        end
                    end
                    local baseX = pistonsToActivate[1].block:FindFirstChild("PPart") and pistonsToActivate[1].block.PPart.Position.X or 0
                    local baseZ = pistonsToActivate[1].block:FindFirstChild("PPart") and pistonsToActivate[1].block.PPart.Position.Z or 0
                    local highY = pistonsToActivate[1].block:FindFirstChild("PPart") and pistonsToActivate[1].block.PPart.Position.Y or 10000
                    for idx, pd in ipairs(pistonsToActivate) do
                        local b = pd.block
                        if b and b:FindFirstChild("PPart") then
                            local targetX = baseX + (idx - 1) * 5
                            local targetZ = baseZ
                            local targetY = highY
                            local needsAdjust = true
                            local adjustOffset = 0
                            while needsAdjust and adjustOffset < 50 do
                                needsAdjust = false
                                local testPos = Vector3.new(targetX + adjustOffset, targetY, targetZ)
                                for _, op in ipairs(otherPositions) do
                                    if (testPos - op).Magnitude < 5 then
                                        needsAdjust = true
                                        adjustOffset = adjustOffset + 5
                                        break
                                    end
                                end
                                for prevIdx = 1, idx - 1 do
                                    local prevB = pistonsToActivate[prevIdx].block
                                    if prevB and prevB:FindFirstChild("PPart") then
                                        if (testPos - prevB.PPart.Position).Magnitude < 5 then
                                            needsAdjust = true
                                            adjustOffset = adjustOffset + 5
                                            break
                                        end
                                    end
                                end
                            end
                            targetX = targetX + adjustOffset
                            local currentCF = b:GetPivot()
                            local worldCF = pd.worldCF
                            local spacedCF = CFrame.new(targetX, targetY, targetZ) * (worldCF - worldCF.Position)
                            pcall(function() b.PPart.CFrame = spacedCF end)
                            task.spawn(function()
                                pcall(function() moveOpRF:InvokeServer({b}, currentCF, spacedCF, "Move") end)
                            end)
                            task.wait(0.1)
                        end
                    end
                    task.wait(0.5)
                end
            end
        end
        if #pistonsToActivate > 0 and not stopBuild and placeRF and myZone then
            updProg("Activating " .. #pistonsToActivate .. " pistons via button...", 50)
            local inputLocalScript = ReplicatedStorage:FindFirstChild("InputLocalScript")
            local queueBlocksRF = inputLocalScript and inputLocalScript:FindFirstChild("QueueBlocksRequest")
            if queueBlocksRF then
                for _, pd in ipairs(pistonsToActivate) do
                    if stopBuild then break end
                    local pistonBlock = pd.block
                    if pistonBlock and pistonBlock.Parent and pistonBlock:FindFirstChild("PPart") then
                        local foundBtn = nil
                        local bt = pd.v and pd.v.BindTable
                        if type(bt) == "table" then
                            for _, bindRow in pairs(bt) do
                                if type(bindRow) == "table" then
                                    local targetBlock = placedById[bindRow[1]] or placedById[tostring(bindRow[1])]
                                    if targetBlock and (targetBlock.Name == "Button" or targetBlock.Name == "Switch" or targetBlock.Name == "Sensor" or targetBlock.Name == "Delay") then
                                        foundBtn = targetBlock
                                        break
                                    end
                                end
                            end
                        end
                        activatePistonViaQueue(pistonBlock, foundBtn)
                        task.wait(3)
                    end
                end
                updProg("Pistons activated via QueueBlocksRequest", 55)
            else
                local buttonBlockID = getBlockID("Button")
                local activationBindTool = Character:FindFirstChild("BindTool") or LocalPlayer.Backpack:FindFirstChild("BindTool")
                local activationBindRF = activationBindTool and activationBindTool:FindFirstChild("RF")
                local activationUnbindRF = activationBindTool and activationBindTool:FindFirstChild("UnbindRF")
                if buttonBlockID > 0 and activationBindRF then
                    local beforeSet = {}
                    for _, b in ipairs(folder:GetChildren()) do beforeSet[b] = true end
                    local hrp = Character:FindFirstChild("HumanoidRootPart") or myZone
                    pcall(function() placeRF:InvokeServer("Button", buttonBlockID, myZone, myZone.CFrame:ToObjectSpace(CFrame.new(hrp.Position + Vector3.new(0, 5, 0))), true) end)
                    task.wait(0.5)
                    local placedBtn
                    for _, b in ipairs(folder:GetChildren()) do
                        if not beforeSet[b] and b.Name == "Button" and b:FindFirstChild("PPart") then placedBtn = b ; break end
                    end
                    if placedBtn then
                        local pushParts, pullParts = {}, {}
                        for _, pd in ipairs(pistonsToActivate) do
                            local bUp = pd.block:FindFirstChild("BindUp") or pd.block:FindFirstChild("BindUp", true)
                            local bDn = pd.block:FindFirstChild("BindDown") or pd.block:FindFirstChild("BindDown", true)
                            if bUp then pullParts[#pullParts + 1] = bUp end
                            if bDn then pushParts[#pushParts + 1] = bDn end
                        end
                        local bindFirstArg = {}
                        if #pushParts > 0 then bindFirstArg.Push = pushParts end
                        if #pullParts > 0 then bindFirstArg.Pull = pullParts end
                        if next(bindFirstArg) then
                            invokeWithTimeout(activationBindRF, {bindFirstArg, placedBtn, {}, false})
                            task.wait(0.3)
                            for _, pd in ipairs(pistonsToActivate) do
                                if stopBuild then break end
                                activatePistonViaQueue(pd.block, placedBtn)
                                task.wait(3)
                            end
                        end
                        pcall(function() deleteBlock(placedBtn) end)
                        updProg("Pistons activated", 55)
                    else
                        updProg("Piston activation: button not found", 55)
                    end
                end
            end
        end
        for _, entry in ipairs(styledPistons) do allStyled[#allStyled + 1] = entry end
        task.wait(0.2)
    end
    local restP0 = #pistonFlat > 0 and 60 or 0
    if #restFlat > 0 and not stopBuild then
        updProg("Placing " .. #restFlat .. " blocks...", restP0)
        runPlacePhase(restFlat, "Placing ", restP0, restP0 + 20)
        if stopBuild then isBuilding = false ; setStatus("Stopped") ; return false end
        updProg("Waiting for blocks...", restP0 + 21)
        waitForN(math.floor((#pistonFlat + #restFlat) * 0.95), math.max(10, (#pistonFlat + #restFlat) * 0.04))
        local rUsed = {}
        for _, entry in ipairs(allStyled) do if entry.block then rUsed[entry.block] = true end end
        local styledRest = runStylePhase(restFlat, folder:GetChildren(), rUsed, restP0 + 23, restP0 + 50)
        if stopBuild then isBuilding = false ; setStatus("Stopped") ; return false end
        updProg("Moving " .. #styledRest .. " blocks...", restP0 + 50)
        runMovePhase(styledRest, restP0 + 50, restP0 + 55)
        if stopBuild then isBuilding = false ; setStatus("Stopped") ; return false end
        applyPropertiesPhase(styledRest, restP0 + 55, restP0 + 60)
        for _, entry in ipairs(styledRest) do allStyled[#allStyled + 1] = entry end
    end
    local legacyCount = applyLegacySwitches(allStyled, propertiesRF)
    if legacyCount > 0 then
        updProg("Legacy switches: " .. legacyCount, 94)
        task.wait(0.25)
    end
    applyBindTables(allStyled, 95, 99)
    if stopBuild then isBuilding = false ; setStatus("Stopped") ; return false end
    if #styledPistons > 0 and not stopBuild then
        updProg("Activating pistons via QueueBlocksRequest...", 99)
        for _, entry in ipairs(styledPistons) do
            if entry.block and entry.block.Parent and entry.block.Name == "Piston" and entry.block:FindFirstChild("PPart") then
                local ld = entry.v and entry.v.NumberValues and entry.v.NumberValues.LastDirection
                if ld == 1 then
                    local foundBtn = nil
                    local bt = entry.v and entry.v.BindTable
                    if type(bt) == "table" then
                        for _, bindRow in pairs(bt) do
                            if type(bindRow) == "table" then
                                local targetBlock = placedById[bindRow[1]] or placedById[tostring(bindRow[1])]
                                if targetBlock and (targetBlock.Name == "Button" or targetBlock.Name == "Switch" or targetBlock.Name == "Sensor" or targetBlock.Name == "Delay") then
                                    foundBtn = targetBlock
                                    break
                                end
                            end
                        end
                    end
                    if not foundBtn then
                        for _, otherEntry in ipairs(allStyled) do
                            if otherEntry.block and otherEntry.block.Name == "Button" and otherEntry.v and type(otherEntry.v.BindTable) == "table" then
                                local obBt = otherEntry.v.BindTable
                                for _, bindRow in pairs(obBt) do
                                    if type(bindRow) == "table" and (bindRow[1] == entry.v.ID or bindRow[1] == tostring(entry.v.ID)) then
                                        foundBtn = otherEntry.block
                                        break
                                    end
                                end
                                if foundBtn then break end
                            end
                        end
                    end
                    local ok, err = activatePistonViaQueue(entry.block, foundBtn)
                    if not ok then
                        pcall(function()
                            activatePistonViaQueue(entry.block, foundBtn)
                        end)
                    end
                    task.wait(3)
                end
            end
        end
    end
    if not stopBuild and #allStyled > 0 then
        updProg("Waiting for blocks to settle...", 97)
        local totalCount = #allStyled
        local maxWait = 12
        local startT = tick()
        local function countSettled()
            local settledCount = 0
            for _, entry in ipairs(allStyled) do
                local b = entry.block
                if b and b.Parent and b:FindFirstChild("PPart") then
                    local pp = b.PPart
                    local target = entry.worldCF
                    if target and (pp.Position - target.Position).Magnitude < 1.5 then
                        settledCount = settledCount + 1
                    end
                else
                    settledCount = settledCount + 1
                end
            end
            return settledCount
        end
        while countSettled() < totalCount * 0.9 and tick() - startT < maxWait do
            if stopBuild then break end
            task.wait(0.2)
        end
        updProg("Weld fix: ensuring collision ON on everything...", 97)
        if propertiesRF then
            local needCCOn = {}
            for _, entry in ipairs(allStyled) do
                if entry.block and entry.block.Parent and entry.block:FindFirstChild("PPart") and not isSpecialPropBlock(entry.block.Name) then
                    if not entry.block.PPart.CanCollide then
                        needCCOn[#needCCOn+1] = entry.block
                    end
                end
            end
            if #needCCOn > 0 then
                for i = 1, #needCCOn, 50 do
                    local chunk = {}
                    for j = i, math.min(i + 49, #needCCOn) do
                        chunk[#chunk+1] = needCCOn[j]
                    end
                    pcall(function() propertiesRF:InvokeServer("Collision", chunk) end)
                end
                task.wait(0.2)
            end
        end
        for _, entry in ipairs(allStyled) do
            if entry.v and entry.v.IsTwoPart and entry.block and entry.block.Parent and entry.block:FindFirstChild("PPart") and not isSpecialPropBlock(entry.block.Name) then
                pcall(function()
                    entry.block.PPart.CanCollide = true
                    for _, desc in ipairs(entry.block:GetDescendants()) do
                        if desc:IsA("BasePart") then
                            desc.CanCollide = true
                        end
                    end
                end)
            end
        end
        updProg("Weld fix (non-Block, batch Rotate)...", 98)
        local nonBlockList = {}
        local trowelTool = Character:FindFirstChild("TrowelTool") or LocalPlayer.Backpack:FindFirstChild("TrowelTool")
        if trowelTool and trowelTool.Parent ~= Character then trowelTool.Parent = Character ; task.wait(0.05) end
        local weldOpRF = trowelTool and trowelTool:FindFirstChild("OperationRF")
        for _, entry in ipairs(allStyled) do
            if stopBuild then break end
            if entry.block and entry.block.Parent and entry.block:FindFirstChild("PPart") then
                local isBlock = entry.block.Name:sub(-5) == "Block"
                if not isBlock then
                    nonBlockList[#nonBlockList+1] = entry
                end
            end
        end
        if #nonBlockList > 0 and weldOpRF then
            local identityCF = CFrame.new(0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1)
            local BATCH = 15
            local moveNonBlockList = {}
            local rotateConstraintList = {}
            local otherNonBlockList = {}
            for _, entry in ipairs(nonBlockList) do
                if entry.block and isMoveWeldBlock(entry.block.Name) then
                    moveNonBlockList[#moveNonBlockList + 1] = entry
                elseif entry.block and isRotateConstraintBlock(entry.block.Name) then
                    rotateConstraintList[#rotateConstraintList + 1] = entry
                else
                    otherNonBlockList[#otherNonBlockList + 1] = entry
                end
            end
            if #otherNonBlockList > 0 then
                for pass = 1, 3 do
                    if stopBuild then break end
                    updProg("Weld fix Rotate pass " .. pass .. "/3 (" .. #otherNonBlockList .. " parts)", 98)
                    local rotated = 0
                    for i = 1, #otherNonBlockList, BATCH do
                        if stopBuild then break end
                        local batch = {}
                        for j = i, math.min(i + BATCH - 1, #otherNonBlockList) do
                            local e = otherNonBlockList[j]
                            if e.block and e.block.Parent and e.block:FindFirstChild("PPart") then
                                batch[#batch+1] = e.block
                            end
                        end
                        if #batch > 0 then
                            pcall(function() weldOpRF:InvokeServer(batch, identityCF, identityCF, "Rotate") end)
                            rotated = rotated + #batch
                            task.wait(0.08)
                        end
                    end
                    task.wait(0.25)
                    if rotated == 0 then break end
                end
            end
            if #rotateConstraintList > 0 then
                updProg("Weld fix Bar/Rope/Spring (" .. #rotateConstraintList .. " parts)...", 98)
                for i = 1, #rotateConstraintList, BATCH do
                    if stopBuild then break end
                    local batch = {}
                    local batchCFs = {}
                    for j = i, math.min(i + BATCH - 1, #rotateConstraintList) do
                        local e = rotateConstraintList[j]
                        if e.block and e.block.Parent and e.block:FindFirstChild("PPart") and e.worldCF then
                            batch[#batch+1] = e.block
                            batchCFs[#batchCFs+1] = e.worldCF
                        end
                    end
                    if #batch > 0 then
                        for k, b in ipairs(batch) do
                            pcall(function()
                                local cf = batchCFs[k]
                                local rotCF = cf - cf.Position
                                b.PPart.CFrame = cf * CFrame.Angles(0, 0.01, 0)
                                weldOpRF:InvokeServer({b}, rotCF, rotCF * CFrame.Angles(0, 0.01, 0), "Rotate")
                            end)
                            task.wait(0.08)
                        end
                        task.wait(0.1)
                        for k, b in ipairs(batch) do
                            pcall(function()
                                local cf = batchCFs[k]
                                local rotCF = cf - cf.Position
                                b.PPart.CFrame = cf
                                weldOpRF:InvokeServer({b}, rotCF * CFrame.Angles(0, 0.01, 0), rotCF, "Rotate")
                            end)
                            task.wait(0.08)
                        end
                        task.wait(0.1)
                    end
                end
            end
            if #moveNonBlockList > 0 then
                updProg("Weld fix constraint blocks (" .. #moveNonBlockList .. " parts)...", 98)
                for i = 1, #moveNonBlockList, BATCH do
                    if stopBuild then break end
                    local batch = {}
                    local batchCFs = {}
                    for j = i, math.min(i + BATCH - 1, #moveNonBlockList) do
                        local e = moveNonBlockList[j]
                        if e.block and e.block.Parent and e.block:FindFirstChild("PPart") and e.worldCF then
                            batch[#batch+1] = e.block
                            batchCFs[#batchCFs+1] = e.worldCF
                        end
                    end
                    if #batch > 0 then
                        for k, b in ipairs(batch) do
                            pcall(function()
                                local cf = batchCFs[k]
                                b.PPart.CFrame = cf * CFrame.new(0, 0.1, 0)
                                weldOpRF:InvokeServer({b}, cf, cf * CFrame.new(0, 0.1, 0), "Move")
                            end)
                            task.wait(0.08)
                        end
                        task.wait(0.1)
                        for k, b in ipairs(batch) do
                            pcall(function()
                                local cf = batchCFs[k]
                                b.PPart.CFrame = cf
                                weldOpRF:InvokeServer({b}, cf * CFrame.new(0, 0.1, 0), cf, "Move")
                            end)
                            task.wait(0.08)
                        end
                        task.wait(0.1)
                    end
                end
            end
            updProg("Weld fix: restoring positions...", 98)
            for i = 1, #nonBlockList, BATCH do
                if stopBuild then break end
                local batch = {}
                local batchCFs = {}
                for j = i, math.min(i + BATCH - 1, #nonBlockList) do
                    local e = nonBlockList[j]
                    if e.block and e.block.Parent and e.block:FindFirstChild("PPart") and e.worldCF
                        and not isRotateConstraintBlock(e.block.Name) then
                        batch[#batch+1] = e.block
                        batchCFs[#batchCFs+1] = e.worldCF
                    end
                end
                if #batch > 0 then
                    for k, b in ipairs(batch) do
                        pcall(function()
                            local targetCF = batchCFs[k]
                            local currentCF = b:GetPivot()
                            b.PPart.CFrame = targetCF
                            weldOpRF:InvokeServer({b}, currentCF, targetCF, "Move")
                        end)
                        task.wait(0.05)
                    end
                    task.wait(0.05)
                end
            end
            task.wait(0.3)
        end
        if #nonBlockList > 0 and not stopBuild then
            local propTool = Character:FindFirstChild("PropertiesTool") or LocalPlayer.Backpack:FindFirstChild("PropertiesTool")
            if propTool and propTool.Parent ~= Character then propTool.Parent = Character ; task.wait(0.05) end
            propertiesRF = propTool and propTool:FindFirstChild("SetPropertieRF") or propertiesRF
            if propertiesRF then
                local ccToggleOn = {}
                for _, entry in ipairs(nonBlockList) do
                    local b = entry.block
                    local pp = b.PPart
                    local isConstraint = isSpecialPropBlock(b.Name)
                    if not isConstraint and not pp.CanCollide then
                        ccToggleOn[#ccToggleOn+1] = b
                    end
                end
                if #ccToggleOn > 0 then
                    pcall(function() propertiesRF:InvokeServer("Collision", ccToggleOn) end)
                    task.wait(0.1)
                end
                local twoPartCCToggle = {}
                for _, entry in ipairs(nonBlockList) do
                    if entry.v and entry.v.IsTwoPart and entry.block and entry.block.Parent and not isSpecialPropBlock(entry.block.Name) then
                        pcall(function()
                            entry.block.PPart.CanCollide = true
                            for _, desc in ipairs(entry.block:GetDescendants()) do
                                if desc:IsA("BasePart") then
                                    desc.CanCollide = true
                                end
                            end
                        end)
                        if not entry.block.PPart.CanCollide then
                            twoPartCCToggle[#twoPartCCToggle+1] = entry.block
                        end
                    end
                end
                if #twoPartCCToggle > 0 then
                    pcall(function() propertiesRF:InvokeServer("Collision", twoPartCCToggle) end)
                end
                task.wait(0.15)
                local nbTransp = 0
                for _, entry in ipairs(nonBlockList) do
                    if stopBuild then break end
                    local v = entry.v
                    if v and v.Transparency ~= nil and not isSpecialPropBlock(entry.block.Name) then
                        local t = tonumber(v.Transparency)
                        if t then
                            t = math.clamp(t, 0, 1)
                            pcall(function()
                                propertiesRF:InvokeServer("Transparency", {entry.block}, tostring(math.floor(t * 100 + 0.5)))
                            end)
                            pcall(function()
                                for _, desc in ipairs(entry.block:GetDescendants()) do
                                    if desc:IsA("BasePart") and desc.Name ~= "PPart" then
                                        desc.Transparency = t
                                    end
                                end
                            end)
                            nbTransp = nbTransp + 1
                        end
                    end
                    if nbTransp % 10 == 0 then task.wait(0.05) end
                end
                if nbTransp > 0 then task.wait(0.1) end
            end
            updProg("Weld fix done (" .. #nonBlockList .. " non-Block rotated)", 99)
        else
            updProg("Weld fix done", 99)
        end
    end
    if not stopBuild and propertiesRF then
        updProg("Applying all properties post-weld-fix...", 99)
        local postAnchorOn, postAnchorOff = {}, {}
        local postCcOn, postCcOff = {}, {}
        for _, entry in ipairs(allStyled) do
            if not entry.block or not entry.block.Parent or not entry.v or not entry.block:FindFirstChild("PPart") then continue end
            local v = entry.v
            local b = entry.block
            local pp = b.PPart
            local isBlock = b.Name:sub(-5) == "Block"
            local wantAnchor
            if v.Anchored ~= nil then
                wantAnchor = v.Anchored == true
            elseif not isBlock then
                wantAnchor = true
            end
            if wantAnchor ~= nil and pp.Anchored ~= wantAnchor then
                if wantAnchor then postAnchorOn[#postAnchorOn+1] = b else postAnchorOff[#postAnchorOff+1] = b end
            end
            if not isSpecialPropBlock(b.Name) then
                if v.CanCollide == false and pp.CanCollide then
                    postCcOff[#postCcOff+1] = b
                elseif v.CanCollide ~= false and not pp.CanCollide then
                    postCcOn[#postCcOn+1] = b
                end
            end
        end
        if #postAnchorOn > 0 then pcall(function() propertiesRF:InvokeServer("Anchored", postAnchorOn) end) end
        task.wait(0.05)
        if #postAnchorOff > 0 then pcall(function() propertiesRF:InvokeServer("Anchored", postAnchorOff) end) end
        task.wait(0.05)
        if #postCcOn > 0 then pcall(function() propertiesRF:InvokeServer("Collision", postCcOn) end) end
        task.wait(0.05)
        local postTranspGroups = {}
        local postShadowGroups = {}
        for _, entry in ipairs(allStyled) do
            if not entry.block or not entry.block.Parent or not entry.v or not entry.block:FindFirstChild("PPart") then continue end
            local v = entry.v
            local b = entry.block
            if v.Transparency ~= nil and not isSpecialPropBlock(b.Name) then
                local t = tonumber(v.Transparency)
                if t then
                    t = math.clamp(t, 0, 1)
                    local tStr = tostring(math.floor(t * 100 + 0.5))
                    postTranspGroups[tStr] = postTranspGroups[tStr] or {}
                    table.insert(postTranspGroups[tStr], b)
                end
            end
            if v.ShowShadow ~= nil then
                local val = v.ShowShadow == true
                local key = val and "1" or "0"
                postShadowGroups[key] = postShadowGroups[key] or {}
                table.insert(postShadowGroups[key], b)
            end
        end
        for valKey, blocks in pairs(postTranspGroups) do
            if #blocks > 0 then pcall(function() propertiesRF:InvokeServer("Transparency", blocks, valKey) end) end
            task.wait(0.05)
        end
        for valKey, blocks in pairs(postShadowGroups) do
            if #blocks > 0 then pcall(function() propertiesRF:InvokeServer("Cast shadow", blocks, valKey) end) end
            task.wait(0.05)
        end
        if #postCcOff > 0 then
            for i = 1, #postCcOff, 50 do
                local chunk = {}
                for j = i, math.min(i + 49, #postCcOff) do chunk[#chunk+1] = postCcOff[j] end
                pcall(function() propertiesRF:InvokeServer("Collision", chunk) end)
            end
            task.wait(0.1)
        end
        updProg("Properties applied", 99)
    end
    if #styledPistons > 0 and propertiesRF and not stopBuild then
        updProg("Piston transparency...", 99)
        local pDone = 0
        for _, entry in ipairs(styledPistons) do
            if stopBuild then break end
            if entry.block and entry.v and entry.v.Transparency ~= nil and entry.block.Name == "Piston" and entry.block:FindFirstChild("PPart") then
                local transparency = tonumber(entry.v.Transparency)
                if transparency then
                    transparency = math.clamp(transparency, 0, 1)
                    pcall(function()
                        firePropertyRF(propertiesRF, "Transparency", {entry.block}, tostring(math.floor(transparency * 100 + 0.5)))
                    end)
                    pDone = pDone + 1
                end
            end
            if pDone > 0 and pDone % 30 == 0 then task.wait() end
        end
        if pDone > 0 then
            task.wait(0.3)
            updProg("Piston transparency done (" .. pDone .. ")", 99)
        end
    end
    if not stopBuild and propertiesRF then
        local hingeTranspDone = 0
        for _, entry in ipairs(allStyled) do
            if stopBuild then break end
            if entry.block and entry.v and entry.v.Transparency ~= nil and entry.block.Name == "Hinge" and entry.block:FindFirstChild("PPart") then
                local transparency = tonumber(entry.v.Transparency)
                if transparency then
                    transparency = math.clamp(transparency, 0, 1)
                    pcall(function()
                        firePropertyRF(propertiesRF, "Transparency", {entry.block}, tostring(math.floor(transparency * 100 + 0.5)))
                    end)
                    hingeTranspDone = hingeTranspDone + 1
                end
            end
            if hingeTranspDone > 0 and hingeTranspDone % 30 == 0 then task.wait() end
        end
        if hingeTranspDone > 0 then
            task.wait(0.3)
            updProg("Hinge transparency done (" .. hingeTranspDone .. ")", 99)
        end
    end
    if not stopBuild and propertiesRF then
        local brsTranspDone = 0
        for _, entry in ipairs(allStyled) do
            if stopBuild then break end
            if entry.block and entry.v and entry.v.Transparency ~= nil and isRotateConstraintBlock(entry.block.Name) and entry.block:FindFirstChild("PPart") then
                local transparency = tonumber(entry.v.Transparency)
                if transparency then
                    transparency = math.clamp(transparency, 0, 1)
                    pcall(function()
                        firePropertyRF(propertiesRF, "Transparency", {entry.block}, tostring(math.floor(transparency * 100 + 0.5)))
                    end)
                    brsTranspDone = brsTranspDone + 1
                end
            end
            if brsTranspDone > 0 and brsTranspDone % 30 == 0 then task.wait() end
        end
        if brsTranspDone > 0 then
            task.wait(0.3)
            updProg("Bar/Rope/Spring transparency done (" .. brsTranspDone .. ")", 99)
        end
    end
    if not stopBuild and propertiesRF then
        local ccOffConstraint = {}
        for _, entry in ipairs(allStyled) do
            if entry.block and entry.block.Parent and entry.block:FindFirstChild("PPart") then
                local b = entry.block
                local v = entry.v
                if isSpecialPropBlock(b.Name) and v and v.CanCollide == false then
                    if b.PPart.CanCollide then
                        ccOffConstraint[#ccOffConstraint+1] = b
                    end
                end
            end
        end
        if #ccOffConstraint > 0 then
            updProg("Disabling collision on " .. #ccOffConstraint .. " constraint blocks...", 99)
            for i = 1, #ccOffConstraint, 50 do
                local chunk = {}
                for j = i, math.min(i + 49, #ccOffConstraint) do
                    chunk[#chunk+1] = ccOffConstraint[j]
                end
                pcall(function() propertiesRF:InvokeServer("Collision", chunk) end)
            end
            task.wait(0.1)
        end
    end
    updProg(stopBuild and "Stopped" or "Done! " .. total .. " blocks", 100)
    isBuilding = false
    pcall(function()
        local settingsFolder = LocalPlayer:FindFirstChild("Settings")
        if settingsFolder then
            local sbVal = settingsFolder:FindFirstChild("ShareBlocks")
            if sbVal then
                sbVal.Value = shareBlocksOriginal
            end
        end
    end)
    return true, placedById
end
local api = {}
function api.stop() stopBuild = true end
function api.build(buildData, zone, callback)
	if isBuilding then error("Already building!", 0) end
	local offsetY = Settings.buildOffsetY
	if zone then Settings.buildOffsetY = 0 end
	local data = convertAsuToPRS(buildData)
	local ok, result = pcall(pasteBuild, data, callback, zone)
	isBuilding, stopBuild, Settings.buildOffsetY = false, false, offsetY
	pcall(function() LocalPlayer.Settings.ShareBlocks.Value = shareBlocksOriginal end)
	if not ok then error(result, 0) end
	return result
end
function api.loadFile(path, callback)
	if isBuilding then return "Already building!" end
	local name = path:gsub("%.[Bb][Uu][Ii][Ll][Dd]$", "")
	local data, format = loadBuildFromFile(name, path)
	if not data then return "Cannot read file" end
	if format == "Asu" then data = convertAsuToPRS(data) end
	if not data or not next(data) then return "Build empty" end
	local ok, result = pcall(pasteBuild, data, callback)
	local stopped = stopBuild
	isBuilding, stopBuild = false, false
	pcall(function() LocalPlayer.Settings.ShareBlocks.Value = shareBlocksOriginal end)
	if not ok then return "Build error: " .. tostring(result) end
	if stopped then return "Stopped" end
	return result and "Done!" or "Nothing built (zone or blocks missing)"
end
return api
end
do
	local loading = false
	Look.getLoader = function()
		while loading do task.wait() end
		if not Look.loader then
			loading = true
			local ok, result = pcall(initBuildLoader, { Text = "" }, nil)
			loading = false
			if not ok then error(result, 0) end
			Look.loader = result
		end
		return Look.loader
	end

	local holder = new("Frame", { Position = UDim2.fromOffset(8, 54), Size = UDim2.new(1, -16, 1, -62),
		BackgroundTransparency = 1, ClipsDescendants = true, Visible = false, ZIndex = 400 }, Main)
	local page = frame(holder, UDim2.fromScale(1, 0), UDim2.fromScale(1, 1), Neon.bg)
	page.Active = true
	label(page, "BUILD FILES", UDim2.fromOffset(10, 8), UDim2.fromOffset(200, 18), 11)
	local list = scroller(page, UDim2.fromOffset(8, 32), UDim2.new(0.6, -12, 1, -40))
	local side = frame(page, UDim2.new(0.6, 4, 0, 32), UDim2.new(0.4, -12, 0, 250))
	local chosen = label(side, "No file selected", UDim2.fromOffset(10, 8), UDim2.new(1, -20, 0, 34), 11)
	local info = label(side, "Select a .build file", UDim2.fromOffset(10, 46), UDim2.new(1, -20, 0, 52), 9, Neon.green)
	chosen.TextWrapped, info.TextWrapped = true, true
	local track = frame(side, UDim2.fromOffset(10, 106), UDim2.new(1, -20, 0, 6), Neon.track)
	local fill = frame(track, UDim2.fromScale(0, 0), UDim2.fromScale(0, 1), Neon.purple)
	local function setFill(x)
		TweenService:Create(fill, TweenInfo.new(0.3, Enum.EasingStyle.Quint), { Size = UDim2.fromScale(math.clamp(x, 0, 1), 1) }):Play()
	end

	local selectedPath, rows = nil, {}
	local function refreshFiles()
		for _, row in ipairs(rows) do row:Destroy() end
		rows, selectedPath, chosen.Text = {}, nil, "No file selected"
		if not listfiles or not isfile or not readfile then info.Text = "File functions unavailable!" return end
		local found, seen = {}, {}
		local function scan(dir, depth)
			local ok, items = pcall(listfiles, dir)
			if not ok or type(items) ~= "table" then return end
			for _, path in ipairs(items) do
				if isfolder and isfolder(path) then
					if depth < 3 then scan(path, depth + 1) end
				elseif path:lower():match("%.build$") then
					local key = path:gsub("\\", "/"):gsub("^%./", "")
					if not seen[key] then seen[key] = true table.insert(found, path) end
				end
			end
		end
		scan("", 0)
		table.sort(found)
		for i, path in ipairs(found) do
			local name = path:match("[^/\\]+$")
			local row
			row = button(list, name, UDim2.fromOffset(0, 0), UDim2.new(1, -6, 0, 24), Neon.panel2, function()
				selectedPath, chosen.Text = path, name
				for _, other in ipairs(rows) do
					TweenService:Create(other, TweenInfo.new(0.25, Enum.EasingStyle.Quint),
						{ BackgroundColor3 = other == row and Neon.purple or Neon.panel2 }):Play()
				end
			end)
			row.LayoutOrder = i
			table.insert(rows, row)
			local zoom = row:FindFirstChildOfClass("UIScale")
			if zoom and Neon.anim ~= false and i <= 20 then
				zoom.Scale = 0.85
				TweenService:Create(zoom, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out, 0, false, i * 0.025), { Scale = 1 }):Play()
			end
		end
		info.Text = #found == 0 and "No .build files found" or "Select a .build file"
	end

	local working = false
	button(side, "BUILD", UDim2.fromOffset(10, 126), UDim2.new(1, -20, 0, 34), Neon.ok, function()
		if working or activeJob then info.Text = "Already working..." return end
		if not selectedPath then info.Text = "Select a .build file" return end
		working = true
		setFill(0)
		info.Text = "Keep all tools until build finishes"
		local ok, result = pcall(function()
			return Look.getLoader().loadFile(selectedPath, function(message, percent)
				info.Text = message
				setFill((percent or 0) / 100)
			end)
		end)
		working = false
		info.Text = ok and result or ("Loader error: " .. tostring(result))
		if not ok then warn("[BALKON] " .. tostring(result)) end
	end)
	button(side, "STOP", UDim2.fromOffset(10, 168), UDim2.new(1, -20, 0, 26), Neon.danger, function()
		if Look.loader then Look.loader.stop() end
	end)
	button(side, "REFRESH", UDim2.fromOffset(10, 202), UDim2.new(1, -20, 0, 26), Neon.blue, refreshFiles)

	local tabs = frame(Header, UDim2.fromOffset(350, 7), UDim2.fromOffset(300, 26), Neon.dark)
	local marker = frame(tabs, UDim2.new(0, 2, 0, 2), UDim2.new(1/3, -4, 1, -4), Neon.purple)
	local current, turn = 1, 0
	local catHolder = new("Frame", { Position = UDim2.fromOffset(8, 54), Size = UDim2.new(1, -16, 1, -62),
		BackgroundTransparency = 1, ClipsDescendants = true, Visible = false, ZIndex = 401 }, Main)
	local catPage = frame(catHolder, UDim2.fromScale(1, 0), UDim2.fromScale(1, 1), Neon.bg)
	catPage.Active = true
	Look.catalog(catPage)
	local function show(index)
		if index == current then return end
		current = index
		turn += 1
		local mine = turn
		local time = Neon.anim == false and 0 or 0.4
		local ease = TweenInfo.new(time, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
		TweenService:Create(marker, ease, { Position = UDim2.new((index - 1) / 3, 2, 0, 2) }):Play()
		if index ~= 1 then FileMenu.Visible, MaterialMenu.Visible = false, false end
		for i, pair in pairs({ [2] = { holder, page }, [3] = { catHolder, catPage } }) do
			if i == index then pair[1].Visible = true end
			TweenService:Create(pair[2], ease, { Position = UDim2.fromScale(i == index and 0 or 1, 0) }):Play()
			task.delay(time, function()
				if mine == turn and i ~= index then pair[1].Visible = false end
			end)
		end
		if index == 2 then refreshFiles() end
	end
	for i, title in ipairs({ ".OBJ", ".BUILD", "CATALOGS" }) do
		local tab = button(tabs, title, UDim2.new((i - 1) / 3, 0, 0, 0), UDim2.new(1/3, 0, 1, 0), nil, function() show(i) end)
		tab.BackgroundTransparency, tab.ZIndex = 1, 3
	end
end
print("[BALKON] Loaded")

;(function() -- TOOLS: 24 extra converter functions
	local panel = frame(Main, UDim2.fromOffset(8, 54), UDim2.new(1, -16, 1, -62), Neon.bg)
	panel.Visible, panel.ZIndex, panel.Active = false, 1900, true
	label(panel, "CONVERTER TOOLS", UDim2.fromOffset(12, 8), UDim2.fromOffset(300, 20), 13)
	local info = label(panel, "Selected objects, or all if none", UDim2.fromOffset(12, 410), UDim2.new(1, -24, 0, 36), 10, Neon.green)
	info.TextWrapped = true
	connect(Status:GetPropertyChangedSignal("Text"), function() info.Text = Status.Text end)

	local function ready()
		if activeJob or not model or not previewFolder then Status.Text = "Preview first!" return false end
		return true
	end
	local function targets()
		local any = next(selected) ~= nil
		local list = {}
		for _, o in ipairs(model.objects) do
			if not o.hidden and (not any or selected[o]) then table.insert(list, o) end
		end
		return list
	end
	local function rebuild()
		local count, low, high = 0, Vector3.one * math.huge, -Vector3.one * math.huge
		for _, o in ipairs(model.objects) do
			for _, r in ipairs(o.records) do
				count += 1
				low, high = low:Min(r.cf.Position), high:Max(r.cf.Position)
			end
		end
		model.count, model.low, model.high = count, low, high
		respawn()
		refreshObjects()
		updateStats()
	end
	-- fn возвращает false, чтобы удалить блок; records копируются ради UNDO
	local function edit(list, fn)
		Look.push()
		local removed = 0
		for _, o in ipairs(list) do
			local out = {}
			for _, r in ipairs(o.records) do
				local copy = table.clone(r)
				if fn(copy) == false then removed += 1 else table.insert(out, copy) end
			end
			o.records = out
		end
		rebuild()
		return removed
	end
	local function extents()
		local low, high = Vector3.one * math.huge, -Vector3.one * math.huge
		for _, o in ipairs(model.objects) do
			if not o.hidden then
				for _, r in ipairs(o.records) do
					local cf, h = worldCF(r), r.size / 2
					local x, y, z = (cf.RightVector * h.X):Abs(), (cf.UpVector * h.Y):Abs(), (cf.LookVector * h.Z):Abs()
					low, high = low:Min(cf.Position - x - y - z), high:Max(cf.Position + x + y + z)
				end
			end
		end
		if low.X > high.X then return Vector3.zero, Vector3.zero end
		return low, high
	end
	local function zone()
		local z = findZone()
		if not z then Status.Text = "Zone not found!" end
		return z
	end
	local function shift(delta)
		previewOffset += delta
		applyTransform()
		Status.Text = "Model moved!"
	end
	local function resize(k)
		edit(model.objects, function(r)
			r.cf = r.cf.Rotation + (model.pivot + (r.cf.Position - model.pivot) * k)
			r.size = (r.size * k):Max(Vector3.one * MIN_BLOCK_SIZE)
		end)
	end
	local function paint(fn)
		Look.push()
		for _, o in ipairs(targets()) do
			local out = {}
			for i, r in ipairs(o.records) do
				local copy = table.clone(r)
				copy.paint = fn(colorFor(r), r)
				out[i] = copy
			end
			o.records = out
		end
		rebuild()
		Status.Text = "Color applied"
	end
	local function removedText(n) Status.Text = "Removed blocks: " .. n end
	local bounds

	-- склеивает соосные блоки с одинаковым поворотом, сечением и цветом
	local function mergeBlocks(records)
		local function q(n) return math.round(n * 1000) end
		for _, axis in ipairs({ "X", "Y", "Z" }) do
			local u, v = axis == "X" and "Y" or "X", axis == "Z" and "Y" or "Z"
			local lines, out = {}, {}
			for _, r in ipairs(records) do
				local rot = r.cf.Rotation
				local p = rot:PointToObjectSpace(r.cf.Position)
				local a, b = rot.RightVector, rot.UpVector
				local key = table.concat({ q(a.X), q(a.Y), q(a.Z), q(b.X), q(b.Y), q(b.Z),
					q(r.size[u]), q(r.size[v]), q(p[u]), q(p[v]), tostring(r.paint), tostring(r.alpha) }, " ")
				lines[key] = lines[key] or {}
				table.insert(lines[key], { r = r, lo = p[axis] - r.size[axis] / 2, hi = p[axis] + r.size[axis] / 2 })
			end
			for _, line in pairs(lines) do
				table.sort(line, function(a, b) return a.lo < b.lo end)
				local i = 1
				while i <= #line do
					local first = line[i]
					local lo, hi, j = first.lo, first.hi, i + 1
					while j <= #line and line[j].lo <= hi + 0.001 and math.max(hi, line[j].hi) - lo <= 2048 do
						hi = math.max(hi, line[j].hi)
						j += 1
					end
					local r = first.r
					if j > i + 1 then
						r = table.clone(r)
						local rot = r.cf.Rotation
						local p = rot:PointToObjectSpace(r.cf.Position)
						local c = { X = p.X, Y = p.Y, Z = p.Z }
						local size = { X = r.size.X, Y = r.size.Y, Z = r.size.Z }
						c[axis], size[axis] = (lo + hi) / 2, hi - lo
						r.cf = rot + rot:PointToWorldSpace(Vector3.new(c.X, c.Y, c.Z))
						r.size = Vector3.new(size.X, size.Y, size.Z)
					end
					table.insert(out, r)
					i = j
				end
				breathe()
			end
			records = out
		end
		return records
	end
	local function batchConvert()
		if activeJob then Status.Text = "Already working..." return end
		if not (listfiles and readfile and writefile and isfile) then Status.Text = "File functions unavailable!" return end
		currentJob += 1
		local job = currentJob
		activeJob, lastWait = job, os.clock()
		local done, skipped, failed = 0, 0, 0
		local ok, err = pcall(function()
			local files = listfiles("")
			for i, file in ipairs(files) do
				local base, ext = file:match("^(.*)%.(%w+)$")
				ext = ext and ext:lower()
				if ext == "glb" or ext == "stl" or ext == "ply" then
					local out = base .. "_" .. ext .. ".obj"
					if isfile(out) then
						skipped += 1
					else
						Status.Text = string.format("Batch %d/%d: %s", i, #files, file)
						local good = pcall(function()
							local obj = Formats.toOBJ(file, readfile(file), breathe)
							assert(obj:find("\nf ", 1, true), "no faces")
							writefile(out, obj)
						end)
						if good then done += 1 else failed += 1 end
					end
				end
				progress(i / #files)
				breathe()
			end
		end)
		local cache = Formats.cache
		cache.path, cache.data, cache.result = nil, nil, nil
		if activeJob == job then activeJob = nil end
		Status.Text = ok and string.format("Batch: %d converted, %d already done, %d failed", done, skipped, failed)
			or "Batch stopped: " .. tostring(err)
	end
	local function exportSTL()
		if not writefile then Status.Text = "File functions unavailable!" return end
		local out, count = {}, 0
		local faces = { { 1, 2, 4, 3 }, { 5, 7, 8, 6 }, { 1, 5, 6, 2 }, { 3, 4, 8, 7 }, { 1, 3, 7, 5 }, { 2, 6, 8, 4 } }
		for _, o in ipairs(targets()) do
			for _, r in ipairs(o.records) do
				local h, p = r.size / 2, {}
				for _, x in ipairs({ -1, 1 }) do
					for _, y in ipairs({ -1, 1 }) do
						for _, z in ipairs({ -1, 1 }) do
							table.insert(p, r.cf * Vector3.new(x * h.X, y * h.Y, z * h.Z) - model.pivot)
						end
					end
				end
				for _, f in ipairs(faces) do
					for k = 2, 3 do
						local a, b, c = p[f[1]], p[f[k]], p[f[k + 1]]
						table.insert(out, string.pack("<ffffffffffffI2", 0, 0, 0, a.X, a.Y, a.Z, b.X, b.Y, b.Z, c.X, c.Y, c.Z, 0))
						count += 1
					end
				end
			end
		end
		writefile("balkon_export.stl", string.rep("\0", 80) .. string.pack("<I4", count) .. table.concat(out))
		Status.Text = "Exported: balkon_export.stl (" .. count .. " triangles)"
	end

	local tools = {
		{ "REMOVE DUPLICATES", function()
			local seen = {}
			removedText(edit(targets(), function(r)
				local p, s = r.cf.Position, r.size
				local u, l = r.cf.UpVector, r.cf.LookVector
				local key = string.format("%.3f %.3f %.3f %.3f %.3f %.3f %.2f %.2f %.2f %.2f %.2f %.2f",
					p.X, p.Y, p.Z, s.X, s.Y, s.Z, u.X, u.Y, u.Z, l.X, l.Y, l.Z)
				if seen[key] then return false end
				seen[key] = true
				return true
			end))
		end },
		{ "REMOVE TINY BLOCKS", function()
			removedText(edit(targets(), function(r) return math.max(r.size.X, r.size.Y, r.size.Z) >= 0.25 end))
		end },
		{ "SNAP TO GRID", function()
			local function snap(v) return Vector3.new(math.round(v.X * 20), math.round(v.Y * 20), math.round(v.Z * 20)) / 20 end
			edit(targets(), function(r)
				r.cf = r.cf.Rotation + (model.pivot + snap(r.cf.Position - model.pivot))
				r.size = snap(r.size):Max(Vector3.one * MIN_BLOCK_SIZE)
			end)
			Status.Text = "Snapped to grid"
		end },
		{ "THICKEN THIN BLOCKS", function()
			edit(targets(), function(r) r.size = r.size:Max(Vector3.one * 0.2) end)
			Status.Text = "Thin blocks thickened"
		end },
		{ "FIT TO ZONE", function()
			local z = zone()
			if not z then return end
			local low, high = extents()
			local k = math.min(1, z.Size.X * 0.95 / math.max(high.X - low.X, 0.01), z.Size.Z * 0.95 / math.max(high.Z - low.Z, 0.01))
			if k < 1 then resize(k) end
			low, high = extents()
			local mid = (low + high) / 2
			shift(Vector3.new(z.Position.X - mid.X, z.Position.Y + z.Size.Y / 2 - low.Y, z.Position.Z - mid.Z))
		end },
		{ "BRING TO ME", function()
			local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
			if not root then Status.Text = "No Character!" return end
			local low, high = extents()
			Look.push()
			shift(root.Position + Vector3.new(0, (high.Y - low.Y) / 2 + 8, 0) - (low + high) / 2)
		end },
		{ "DROP TO FLOOR", function()
			local z = zone()
			if not z then return end
			local low = extents()
			Look.push()
			shift(Vector3.new(0, z.Position.Y + z.Size.Y / 2 - low.Y, 0))
		end },
		{ "STAND UP (Z-UP)", function()
			Look.push()
			previewRotation = CFrame.Angles(-math.pi / 2, 0, 0) * previewRotation
			applyTransform()
			Status.Text = "Model rotated!"
		end },
		{ "DOUBLE SIZE", function() resize(2) Status.Text = "Size changed" end },
		{ "HALF SIZE", function() resize(0.5) Status.Text = "Size changed" end },
		{ "GRAYSCALE", function()
			paint(function(c)
				local g = c.R * 0.299 + c.G * 0.587 + c.B * 0.114
				return Color3.new(g, g, g)
			end)
		end },
		{ "INVERT COLORS", function() paint(function(c) return Color3.new(1 - c.R, 1 - c.G, 1 - c.B) end) end },
		{ "BRIGHTEN", function() paint(function(c) return c:Lerp(Color3.new(1, 1, 1), 0.2) end) end },
		{ "DARKEN", function() paint(function(c) return c:Lerp(Color3.new(0, 0, 0), 0.2) end) end },
		{ "HEIGHT STRIPES", function()
			paint(function(_, r)
				return math.floor((r.cf.Position.Y - model.low.Y) / 2) % 2 == 0 and Color1 or Color2
			end)
		end },
		{ "CLEAR BLOCK PAINT", function()
			edit(targets(), function(r) r.paint = nil end)
			Status.Text = "Color reset"
		end },
		{ "MODEL INFO", function()
			local low, high = extents()
			local s = high - low
			Status.Text = string.format("Size: %.1f x %.1f x %.1f | Blocks: %d", s.X, s.Y, s.Z, model.count)
		end },
		{ "CHECK ZONE FIT", function()
			local z = zone()
			if not z then return end
			local n = 0
			for _, o in ipairs(model.objects) do
				for _, r in ipairs(o.hidden and {} or o.records) do
					local p = z.CFrame:PointToObjectSpace(worldCF(r).Position)
					if math.abs(p.X) > z.Size.X / 2 or math.abs(p.Z) > z.Size.Z / 2 then n += 1 end
				end
			end
			Status.Text = "Blocks outside zone: " .. n
		end },
		{ "SHOW BOUNDS", function()
			if bounds then bounds:Destroy() bounds = nil Status.Text = "Bounds hidden" return end
			local low, high = extents()
			bounds = new("Part", { Anchored = true, CanCollide = false, CanQuery = false, CanTouch = false,
				Transparency = 1, Size = high - low, CFrame = CFrame.new((low + high) / 2) }, previewFolder)
			new("SelectionBox", { Adornee = bounds, LineThickness = 0.1, Color3 = Neon.green }, bounds)
			Status.Text = "Bounds shown"
		end },
		{ "MERGE BLOCKS", function()
			currentJob += 1
			local job = currentJob
			activeJob, lastWait = job, os.clock()
			local before, after, results = 0, 0, {}
			local ok = pcall(function()
				for _, o in ipairs(targets()) do
					results[o] = mergeBlocks(o.records)
					before += #o.records
					after += #results[o]
				end
			end)
			if activeJob == job then activeJob = nil end
			if not ok then Status.Text = "Merge stopped" return end
			Look.push()
			for o, records in pairs(results) do o.records = records end
			rebuild()
			Status.Text = string.format("Merged: %d -> %d blocks (UNDO restores)", before, after)
		end },
		{ "CHECK GEOMETRY", function()
			local bad, small, big = 0, 0, 0
			for _, o in ipairs(targets()) do
				for _, r in ipairs(o.records) do
					local p, s = r.cf.Position, r.size
					local sum = p.X + p.Y + p.Z + s.X + s.Y + s.Z
					if sum ~= sum or math.abs(sum) == math.huge then bad += 1
					elseif math.min(s.X, s.Y, s.Z) < MIN_BLOCK_SIZE - TOL then small += 1
					elseif math.max(s.X, s.Y, s.Z) > 2048 then big += 1 end
				end
			end
			Status.Text = string.format("Invalid: %d | Too thin: %d | Over 2048: %d", bad, small, big)
		end },
		{ "BATCH TO OBJ", batchConvert, true },
		{ "EXPORT STL", exportSTL },
		{ "EXPORT OBJ", function()
			if not writefile then Status.Text = "File functions unavailable!" return end
			local out, base = {}, 0
			for _, o in ipairs(targets()) do
				table.insert(out, "o " .. o.name)
				for _, r in ipairs(o.records) do
					local h = r.size / 2
					for _, x in ipairs({ -1, 1 }) do
						for _, y in ipairs({ -1, 1 }) do
							for _, z in ipairs({ -1, 1 }) do
								local v = r.cf * Vector3.new(x * h.X, y * h.Y, z * h.Z) - model.pivot
								table.insert(out, string.format("v %.4f %.4f %.4f", v.X, v.Y, v.Z))
							end
						end
					end
					for _, f in ipairs({ { 1, 2, 4, 3 }, { 5, 7, 8, 6 }, { 1, 5, 6, 2 }, { 3, 4, 8, 7 }, { 1, 3, 7, 5 }, { 2, 6, 8, 4 } }) do
						table.insert(out, string.format("f %d %d %d %d", base + f[1], base + f[2], base + f[3], base + f[4]))
					end
					base += 8
				end
			end
			writefile("balkon_export.obj", table.concat(out, "\n"))
			Status.Text = "Exported: balkon_export.obj"
		end },
	}
	for i, tool in ipairs(tools) do
		local col, row = (i - 1) % 4, (i - 1) // 4
		local b = button(panel, tool[1], UDim2.new(col / 4, 8, 0, 40 + row * 60), UDim2.new(1 / 4, -14, 0, 50), Neon.panel2, function()
			if tool[3] or ready() then tool[2]() end
		end)
		b.TextSize, b.TextWrapped = 10, true
	end
	button(Header, "★ TOOLS", UDim2.fromOffset(262, 7), UDim2.fromOffset(80, 26), Neon.violet, function()
		panel.Visible = not panel.Visible
		if panel.Visible then
			panel.Position = UDim2.fromOffset(8, 74)
			TweenService:Create(panel, TweenInfo.new(0.2, Enum.EasingStyle.Quad), { Position = UDim2.fromOffset(8, 54) }):Play()
		end
	end)
end)()
