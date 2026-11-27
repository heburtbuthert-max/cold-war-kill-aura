if type(rawget(_G, "KA")) == "table" then
	pcall(function()
		rawget(_G, "KA").on = false
	end)
end

local KA = {
	on = false,
	range = 400,
	singleGap = 1.0,
	claimEvery = 1,
	claimSeq = 0,
	near = false,
	consec = 0,
	badTargets = {},
	reloading = false,
	shots = 0,
	claims = 0,
	lastTarget = nil,
	lastKind = nil,
	lastErr = nil,
	claimErr = nil,
}
_G.KA = KA

local ok, CS, Net, WCM, TRJ, INT = pcall(function()
	local RS = game:GetService("ReplicatedStorage")
	local Shared = RS:WaitForChild("Shared")
	local Ball = Shared:WaitForChild("Ballistics")
	return
		require(Ball:WaitForChild("ShotCodec")),
		require(Ball:WaitForChild("Net")),
		require(Shared:WaitForChild("WeaponConfigManager")),
		require(Ball:WaitForChild("Trajectory")),
		require(Ball:WaitForChild("Interactions"))
end)
if not ok then
	KA.lastErr = "setup: " .. tostring(CS)
	return
end

KA.SoundZones = nil
do
	local okZ, z = pcall(function()
		return require(game:GetService("ReplicatedStorage"):WaitForChild("Client")
			:WaitForChild("Audio"):WaitForChild("SoundZones"))
	end)
	if okZ and type(z) == "table" and type(z.resolve) == "function" then
		KA.SoundZones = z
	end
end

KA.template = nil
do
	local okH, herr = pcall(function()
		if not (type(CS) == "table" and type(CS.encodeFire) == "function") then
			return "encodeFire missing"
		end
		if rawget(CS, "__cwHookV3") then
			return "already hooked"
		end
		local orig = CS.encodeFire
		CS.encodeFire = function(muzzle, bullet, origin, fireTime, pellets, sound)
			pcall(function()
				if not KA.__firing and type(muzzle) == "number" then
					local seed = nil
					if type(pellets) == "table" and type(pellets[1]) == "table" then
						seed = pellets[1].Seed
					end
					KA.template = { sound = sound, muzzle = muzzle,
						bullet = bullet, seed = seed, t = os.clock() }
					if type(rawget(_G, "__cw_realseeds")) == "table" then
						local rec = rawget(_G, "__cw_realseeds")
						rec[#rec + 1] = { seed = seed, muzzle = muzzle,
							bullet = bullet, sound = sound, t = os.clock() }
						if #rec > 12 then
							table.remove(rec, 1)
						end
					end
				end
			end)
			return orig(muzzle, bullet, origin, fireTime, pellets, sound)
		end
		rawset(CS, "__cwHookV3", true)
	end)
	if not okH then
		KA.lastErr = "hook: " .. tostring(herr)
	end
end

local CONSUMABLE = {
	["RDG-2"] = true, Bandage = true, ["Ammo Crate"] = true,
	["M67"] = true, ["M-67"] = true, Radio = true, Binoculars = true,
	Disguise = true, MedicBag = true,
}
local function isGun(t)
	return t and not CONSUMABLE[t.Name] and not t.Name:find("Grenade", 1, true)
end

local function findWeaponTool()
	local me = game:GetService("Players").LocalPlayer
	local candidates = {}
	local eq = me:FindFirstChildOfClass("Tool")
	if eq then
		candidates[#candidates + 1] = { t = eq, src = "equipped" }
	end
	local ch = me.Character
	if ch then
		local ct = ch:FindFirstChildOfClass("Tool")
		if ct then
			candidates[#candidates + 1] = { t = ct, src = "character" }
		end
	end
	local bp = me:FindFirstChild("Backpack")
	if bp then
		for _, x in bp:GetChildren() do
			if x:IsA("Tool") then
				candidates[#candidates + 1] = { t = x, src = "backpack" }
			end
		end
	end
	for _, c in candidates do
		if isGun(c.t) then
			return c.t, c.src
		end
	end
	if #candidates > 0 then
		return candidates[1].t, candidates[1].src .. ":noGun"
	end
	return nil, nil
end

local function weaponInfo()
	local t, source = findWeaponTool()
	if not t then
		return nil
	end
	local v0, k, firerate = 3428.57, 0.9, 800
	local penetration = 0.4
	local reloadTime = 5
	local auto = false
	local okc, m = pcall(function()
		return WCM:GetMuzzleConfig(t.Name, 1)
	end)
	if okc and m then
		if m.BulletSettings and m.BulletSettings[1] then
			local b = m.BulletSettings[1]
			v0 = b.MuzzleVelocity or v0
			k = b.Drag or k
			penetration = b.Penetration or penetration
		end
		firerate = m.Firerate or firerate
		reloadTime = m.ReloadTime or reloadTime
		if type(m.Firemodes) == "table" then
			for _, mode in m.Firemodes do
				if tostring(mode) == "Automatic" then
					auto = true
				end
			end
		end
	end
	local muzzle = nil
	if source == "equipped" or source == "character" then
		local okm, att = pcall(function()
			local h = t:FindFirstChild("Handle")
			return h and h:FindFirstChild("Muzzle1")
		end)
		if okm and att then
			muzzle = att.WorldPosition
		end
	end
	return {
		name = t.Name, source = source, gun = isGun(t), auto = auto,
		v0 = v0, k = k, firerate = firerate, penetration = penetration,
		muzzle = muzzle, reloadTime = reloadTime,
	}
end

local wcache = { t = 0, w = nil }
local function weaponInfoFast()
	local now = os.clock()
	if now - wcache.t < 0.5 then
		return wcache.w
	end
	local w = weaponInfo()
	wcache.t, wcache.w = now, w
	return w
end

local WeaponRemote = nil
do
	local okR, r = pcall(function()
		return game:GetService("ReplicatedStorage"):WaitForChild("Remotes"):FindFirstChild("Weapon")
	end)
	if okR then
		WeaponRemote = r
	end
end

local function findLogical(name)
	local t = findWeaponTool()
	if not t then
		return nil
	end
	for _, x in t:GetDescendants() do
		if x.Name == name and x:IsA("Folder") then
			return x
		end
	end
	return nil
end

local function clipState()
	local mag = findLogical("Magazine")
	if not mag then
		return nil
	end
	local clip = #mag:GetChildren()
	local reserve = 0
	local bullets = findLogical("Bullets")
	if bullets then
		for _, v in bullets:GetChildren() do
			if v:IsA("ValueBase") and typeof(v.Value) == "number" then
				reserve += v.Value
			end
		end
	end
	return { clip = clip, reserve = reserve }
end

local function sendReload()
	if not (WeaponRemote and typeof(WeaponRemote) == "Instance") then
		return false, "no Weapon remote"
	end
	local okR, errR = pcall(function()
		local buf = buffer.create(3)
		buffer.writeu8(buf, 0, 1)
		buffer.writeu8(buf, 1, 1)
		buffer.writeu8(buf, 2, 1)
		WeaponRemote:FireServer(buf)
	end)
	return okR, errR
end

local function timeForDistance(flat, v0, k)
	if flat <= 0 then
		return 0
	end
	if (k or 0) > 1e-6 then
		local x = flat * k / v0
		if x >= 1 then
			return nil
		end
		return -(1 / k) * math.log(1 - x)
	end
	return flat / v0
end

local function topBodyPart(char, inst)
	local p = inst
	while p and p ~= char do
		p = p.Parent
	end
	if p == char then
		return inst
	end
	return nil
end

local function findExitServer(origin, dir, inst, budget)
	local rp = RaycastParams.new()
	rp.FilterType = Enum.RaycastFilterType.Include
	rp.FilterDescendantsInstances = { inst }
	local h = workspace:Raycast(origin + dir * budget, -dir * budget, rp)
	if h then
		return h.Position, (h.Position - origin).Magnitude
	end
	return nil, nil
end

local function aimDir(p0, p1, v0, k)
	local flat = math.sqrt((p1.X - p0.X) ^ 2 + (p1.Z - p0.Z) ^ 2)
	if flat < 2 then
		return (p1 - p0).Unit, 0.02
	end
	local g = workspace.Gravity or 75
	local t = math.max(0.01, flat / (v0 * 0.8))
	local u = (p1 - p0).Unit
	for _ = 1, 12 do
		local s = (v0 / k) * (1 - math.exp(-k * t))
		local dy = (p1.Y - p0.Y) + 0.5 * g * t * t
		u = Vector3.new(p1.X - p0.X, dy, p1.Z - p0.Z) / s
		u = u.Unit
		local sh = math.sqrt(u.X * u.X + u.Z * u.Z)
		if sh < 1e-6 then
			break
		end
		local a = math.min(0.9999, (flat / sh) * (k / v0))
		t = -math.log(1 - a) / k
	end
	return u, t
end

local function planShot(p0, victimChar, w, seed)
	if not (TRJ and victimChar) then
		return { ok = false, reason = "no trj/char" }
	end
	local head = victimChar:FindFirstChild("Head")
	local root = victimChar:FindFirstChild("HumanoidRootPart")
	if not head then
		return { ok = false, reason = "no head" }
	end
	local v0, k = w.v0, w.k
	local g = workspace.Gravity or 75
	local pen = w.penetration or 0.4
	local UP = Vector3.new(0, 1, 0)
	local Weapon = {
		MuzzleSpeed = v0, K = k, PenetrationPower = pen, Explosive = false,
		PierceFloorSpeedMultiplier = 0.05, PierceMaxDeflectionDeg = 6,
		RicochetMinSpeedMultiplier = 0.35, RicochetMaxDeflectionDeg = 10,
		MaxRicochetAngleDeg = 75,
	}

	local aimParts = { head }
	local torso = victimChar:FindFirstChild("Torso")
	if not torso then
		torso = victimChar:FindFirstChild("UpperTorso")
	end
	if not torso then
		torso = victimChar:FindFirstChild("LowerTorso")
	end
	if torso then
		aimParts[#aimParts + 1] = torso
	end

	local me = game:GetService("Players").LocalPlayer
	local baseIgnore = { me.Character }
	pcall(function()
		local ig = workspace:FindFirstChild("Ignore")
		if ig then
			baseIgnore[#baseIgnore + 1] = ig
		end
	end)

	local vf = nil
	pcall(function()
		vf = workspace:FindFirstChild("Vehicles")
	end)

	local function sweep(traj, extraIgnore)
		local desc = {}
		for _, x in ipairs(baseIgnore) do
			desc[#desc + 1] = x
		end
		for _, x in ipairs(extraIgnore) do
			desc[#desc + 1] = x
		end
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = desc
		local prev = traj.Origin
		local dt = 0.004
		for i = 1, 700 do
			local ti = i * dt
			local cur = TRJ.GetPositionAtTime(traj, ti)
			local rel = cur - prev
			if rel.Magnitude < 0.01 then
				prev = cur
				continue
			end
			local hit = workspace:Raycast(prev, rel, params)
			if hit then
				local off = hit.Position - traj.Origin
				local dxx = traj.Dir.X * traj.Dir.X + traj.Dir.Z * traj.Dir.Z
				local fd
				if dxx > 1e-6 then
					fd = (off.X * traj.Dir.X + off.Z * traj.Dir.Z) / dxx
				else
					fd = rel.Magnitude
				end
				if fd < 0 then
					fd = 0
				end
				local tExact = TRJ.GetTimeForDistance(traj, fd) or ti
				return { hit = hit, tExact = tExact }
			end
			prev = cur
		end
		return nil
	end

	local vt = Vector3.zero
	if root and root.Parent then
		local okV, vel = pcall(function()
			return root.AssemblyLinearVelocity
		end)
		if okV and typeof(vel) == "vector3" then
			vt = vel
		end
	end

	local function ledAim(part)
		local aimPoint = part.Position
		local t = 0.05
		for _ = 1, 6 do
			local flat = math.sqrt((aimPoint.X - p0.X) ^ 2 + (aimPoint.Z - p0.Z) ^ 2)
			local nt = timeForDistance(flat, v0, k)
			if not nt then
				break
			end
			t = nt
			aimPoint = part.Position + vt * t
		end
		return aimPoint
	end

	local NUDGES = { 0, 0.75, -0.75, 1.5, -1.5, 2.25, -2.25 }
	local MAX_PLANS = 10
	local first = nil
	local plansTried = 0
	for _, aimPart in aimParts do
		for _, off in NUDGES do
			if plansTried >= MAX_PLANS then
				break
			end
			plansTried += 1
			local aimPoint = ledAim(aimPart)
			if off ~= 0 then
				local flatDir = Vector3.new(aimPoint.X - p0.X, 0, aimPoint.Z - p0.Z)
				if flatDir.Magnitude > 0.1 then
					flatDir = flatDir.Unit
				end
				local perp = Vector3.new(-flatDir.Z, 0, flatDir.X)
				aimPoint = aimPoint + perp * off
			end
			local dir = aimDir(p0, aimPoint, v0, k)

			local rng = Random.new(seed)
			local budget = pen
			local pierceCount = 0
			local origin, cdir, cspeed = p0, dir, v0
			local extraIgnore = {}
			local totalTime = 0
			local wallBanged = false
			local vehicle = false
			local firstBlk = nil
			local reason, blk = "no-hit", nil
			local okHit, partId, impact, partName = false, nil, nil, nil
			for _stage = 1, 5 do
				local traj = TRJ.new({
					Origin = origin, Direction = cdir, MuzzleSpeed = cspeed,
					K = k, Gravity = g, Up = UP,
				})
				local res = sweep(traj, extraIgnore)
				if not res then
					reason = "no-hit"
					break
				end
				totalTime += res.tExact
				local hit = res.hit
				local body = topBodyPart(victimChar, hit.Instance)
				if body then
					okHit = true
					partId = CS.partIdOf(body.Name) or 1
					impact = hit.Position
					partName = body.Name
					reason = "ok"
					break
				end
				if firstBlk == nil then
					firstBlk = hit.Instance.Name
				end
				if not vehicle and vf and hit.Instance:IsDescendantOf(vf) then
					vehicle = true
				end
				local fireP = {
					Weapon = Weapon, PierceCount = pierceCount,
					PenetrationBudget = budget, RicochetCount = 0,
				}
				local vel = TRJ.GetVelocityAtTime(traj, res.tExact)
				local incomingDir = (vel.Magnitude > 0.001) and vel.Unit or cdir
				local speedAtEnd = TRJ.GetForwardSpeed(traj, res.tExact)
				local decOk, dec = pcall(function()
					return INT.resolve(fireP, {
						Result = hit, IncomingDir = incomingDir, SpeedAtEnd = speedAtEnd,
						Rng = rng, FindExit = findExitServer, MuzzleSpeed = v0,
					})
				end)
				if not decOk then
					reason = "resolve:" .. tostring(dec)
					break
				end
				if dec.Outcome == "Pierce" then
					budget -= dec.Thickness or 0
					pierceCount += 1
					extraIgnore[#extraIgnore + 1] = hit.Instance
					origin = dec.NewOrigin
					cdir = dec.NewDirection
					cspeed = dec.NewSpeed
					wallBanged = true
					if cspeed <= 1 or budget <= 0.001 then
						reason = "spent"
						break
					end
				else
					reason = "blocked"
					blk = hit.Instance.Name
					break
				end
			end
			if okHit then
				return {
					ok = true, dir = dir, partId = partId, impact = impact,
					partName = partName, aimPart = aimPart.Name, tof = totalTime,
					wallBanged = wallBanged, vehicle = vehicle,
					firstBlk = firstBlk, aimPoint = aimPoint,
				}
			elseif first == nil then
				first = {
					ok = false, reason = reason, blk = blk,
					wallBanged = wallBanged, aimPoint = aimPoint,
					dir = dir, vehicle = vehicle, firstBlk = firstBlk,
				}
			end
		end
	end
	if first then
		return first
	end
	return { ok = false, reason = "no-hit" }
end

local function aliveCandidates(p0)
	local me = game:GetService("Players").LocalPlayer
	local out = {}
	local now = os.clock()
	for n, t0 in next, KA.badTargets do
		if now - t0 > 12 then
			KA.badTargets[n] = nil
		end
	end
	for _, pl in game:GetService("Players"):GetPlayers() do
		if pl ~= me and pl.Team ~= me.Team and not KA.badTargets[pl.Name] then
			local c = pl.Character
			local ph = c and c:FindFirstChild("Humanoid")
			local vh = c and c:FindFirstChild("Head")
			local slot = c and pl:GetAttribute("NetSlot")
			local cv = c and c:FindFirstChild("CharacterValues")
			local unc = cv and cv:FindFirstChild("Unconscious")
				and cv:FindFirstChild("Unconscious").Value
			if ph and ph.Health > 0 and unc ~= true and vh and slot then
				local d = (vh.Position - p0).Magnitude
				if d > 2 and d <= KA.range then
					KA.near = true
					out[#out + 1] = { t = pl, char = c, slot = slot, d = d }
				end
			end
		end
	end
	table.sort(out, function(a, b)
		return a.d < b.d
	end)
	return out
end

local function soundByte(p0)
	local ok = pcall(function()
		if KA.SoundZones and type(CS.packSound) == "function" then
			local zone, _, mix = KA.SoundZones.resolve(p0)
			if type(zone) == "number" then
				KA.soundCalc = CS.packSound(zone, (mix and mix.mixStep) or 0, true, false)
			end
		end
	end)
	if ok and type(KA.soundCalc) == "number" then
		return KA.soundCalc
	end
	return (KA.template and KA.template.sound) or 0
end

local function tick()
	local me = game:GetService("Players").LocalPlayer
	local ch = me.Character
	local hum = ch and ch:FindFirstChild("Humanoid")
	if not (ch and hum and hum.Health > 0) then
		return
	end
	local w = weaponInfoFast()
	if not w then
		KA.lastErr = "no tool found"
		return
	end
	if not w.gun then
		KA.lastErr = "holding " .. w.name .. " (not a gun)"
		return
	end
	local csOk, cs = pcall(clipState)
	if csOk and cs and cs.clip <= 0 then
		if not KA.reloading then
			KA.reloading = true
			KA.lastKind = "reload"
			local rok, rerr = sendReload()
			if not rok then
				KA.lastErr = "reload: " .. tostring(rerr)
			end
		end
		local waitEnd = os.clock() + math.min((w.reloadTime or 5) + 1.5, 15)
		while KA.on and os.clock() < waitEnd do
			task.wait(0.2)
			local cs2 = clipState()
			if cs2 and cs2.clip > 0 then
				KA.reloading = false
				break
			end
		end
		KA.reloading = false
		return
	end
	local head = ch:FindFirstChild("Head")
	local p0 = w.muzzle or (head and head.Position)
	if not p0 then
		return
	end
	local cands = aliveCandidates(p0)
	local fired = false
	local maxTry = math.min(#cands, 6)
	for i = 1, maxTry do
		local cand = cands[i]
		local seed = math.random(0, 2147483647)
		local ok, plan = pcall(planShot, p0, cand.char, w, seed)
		if not (ok and type(plan) == "table") then
			KA.lastErr = "plan: " .. tostring(plan)
			break
		end
		if plan.ok then
			local snd = soundByte(p0)
			local tmpl = KA.template
			local muz = (tmpl and tmpl.muzzle) or 1
			local blt = (tmpl and tmpl.bullet) or 1
			KA.__firing = true
			local okF, errF = pcall(function()
				Net.Fire:FireServer(CS.encodeFire(muz, blt, p0,
					workspace:GetServerTimeNow(), { { Direction = plan.dir, Seed = seed } }, snd))
			end)
			KA.__firing = false
			if not okF then
				KA.lastErr = "fire: " .. tostring(errF)
				break
			end
			KA.shots += 1
			KA.lastTarget = cand.t.Name
			KA.lastKind = (plan.vehicle and "vehicle") or (plan.wallBanged and "wall") or "clear"
			KA.lastPart = plan.partName
			KA.lastBlk = plan.firstBlk
			KA.claimSeq += 1
			if KA.claimSeq % (KA.claimEvery or 1) == 0 then
				task.delay(plan.tof + 0.03, function()
					local sent = false
					local cok, cerr = pcall(function()
						local c2 = cand.t.Character
						local hum2 = c2 and c2:FindFirstChild("Humanoid")
						if not (hum2 and hum2.Health > 0) then
							return
						end
						local cv2 = c2:FindFirstChild("CharacterValues")
						local unc2 = cv2 and cv2:FindFirstChild("Unconscious")
							and cv2:FindFirstChild("Unconscious").Value
						if unc2 == true then
							return
						end
						Net.HitClaim:FireServer(CS.encodeClaim(seed, cand.slot,
							plan.partId, plan.impact))
						sent = true
					end)
					if cok and sent then
						KA.claims += 1
					elseif not cok and not KA.claimErr then
						KA.claimErr = tostring(cerr)
					end
				end)
			end
			fired = true
			break
		else
			KA.lastKind = "blocked:" .. tostring(plan.blk or plan.reason)
			KA.lastBlk = plan.firstBlk
		end
	end
	return fired
end

local HARD_MAX = 2000
local function maxReach()
	local okw, w = pcall(weaponInfo)
	local reach = HARD_MAX
	if okw and w and w.v0 and w.k and w.k > 0 then
		reach = math.min(math.floor(w.v0 / w.k), HARD_MAX)
	end
	return math.floor(reach * 0.9)
end

KA.start = function(range)
	KA.on = false
	KA.shots = 0
	KA.claims = 0
	KA.lastTarget = nil
	KA.lastErr = nil
	KA.claimErr = nil
	KA.range = (range and range > 0) and range or maxReach()
	KA.consec = 0
	KA.claimSeq = 0
	KA.badTargets = {}
	KA.reloading = false
	KA.lastKind = nil
	KA.on = true
	task.spawn(function()
		while KA.on do
			local tok, fired = pcall(tick)
			if not tok then
				KA.lastErr = tostring(fired)
			end
			if fired == true then
				KA.consec += 1
				local rest
				local tok2, w2 = pcall(weaponInfoFast)
				local fr = (tok2 and w2 and w2.firerate) or 800
				if KA.consec >= 8 then
					KA.consec = 0
					rest = 0.12 + math.random() * 0.12
				else
					local base = KA.singleGap or math.max(60 / fr, 0.08)
					rest = base * (0.85 + math.random() * 0.3)
				end
				task.wait(math.max(rest, 60 / fr))
			else
				KA.consec = 0
				task.wait(KA.near and 0.03 or 0.15)
			end
		end
	end)
	return { started = true, range = KA.range }
end

KA.stop = function()
	KA.on = false
	return {
		stopped = true, shots = KA.shots,
		claims = KA.claims, lastTarget = KA.lastTarget,
	}
end

KA.state = function()
	local okw, w = pcall(weaponInfo)
	local okc, c = pcall(clipState)
	return {
		clip = (okc and c and c.clip) or nil,
		reserve = (okc and c and c.reserve) or nil,
		reloading = KA.reloading,
		claimEvery = KA.claimEvery,
		near = KA.near,
		on = KA.on,
		range = KA.range,
		shots = KA.shots,
		claims = KA.claims,
		lastTarget = KA.lastTarget,
		lastKind = KA.lastKind,
		lastPart = KA.lastPart,
		lastBlk = KA.lastBlk,
		consec = KA.consec,
		badTargets = (function()
			local n = 0
			for _ in pairs(KA.badTargets) do
				n += 1
			end
			return n
		end)(),
		lastErr = KA.lastErr,
		claimErr = KA.claimErr,
		sound = KA.template and KA.template.sound or nil,
		tmplMuzzle = KA.template and KA.template.muzzle or nil,
		tmplBullet = KA.template and KA.template.bullet or nil,
		soundCalc = KA.soundCalc,
		soundZones = KA.SoundZones ~= nil,
		weapon = (okw and w and w.name) or nil,
		source = (okw and w and w.source) or nil,
		gun = (okw and w and w.gun) or nil,
		auto = (okw and w and w.auto) or nil,
		penetration = (okw and w and w.penetration) or nil,
		v0 = (okw and w and w.v0) or nil,
		drag = (okw and w and w.k) or nil,
		firerate = (okw and w and w.firerate) or nil,
	}
end

KA.diag = function()
	local me = game:GetService("Players").LocalPlayer
	local back = {}
	local bp = me:FindFirstChild("Backpack")
	if bp then
		for _, x in bp:GetChildren() do
			back[#back + 1] = x.Name .. ":" .. x.ClassName
		end
	end
	local ptools = {}
	for _, x in me:GetChildren() do
		ptools[#ptools + 1] = x.Name .. ":" .. x.ClassName
	end
	local enemies = 0
	for _, pl in game:GetService("Players"):GetPlayers() do
		if pl ~= me and pl.Team ~= me.Team and pl.Character then
			enemies += 1
		end
	end
	return {
		myTeam = tostring(me.Team),
		enemiesInGame = enemies,
		players = #game:GetService("Players"):GetPlayers(),
		weapon = KA.state().weapon,
		source = KA.state().source,
		backpack = back,
		playerKids = ptools,
		state = KA.state(),
	}
end

KA.test = function(vname, n)
	local ok, res = pcall(function()
		local Players = game:GetService("Players")
		local me = Players.LocalPlayer
		local pl = Players:FindFirstChild(vname)
		if not pl then
			return { err = "no such player" }
		end
		local c = pl.Character
		local vh = c and c:FindFirstChild("Head")
		local slot = pl:GetAttribute("NetSlot")
		if not (vh and slot) then
			return { err = "victim has no head/slot" }
		end
		local w = weaponInfo()
		if not w then
			return { err = "no equipped weapon" }
		end
		local ch = me.Character
		local head = ch and ch:FindFirstChild("Head")
		local p0 = w.muzzle or (head and head.Position)
		local out = { n = n, snd = soundByte(p0) }
		for i = 1, n do
			local dir, tof = aimDir(p0, vh.Position, w.v0, w.k)
			local seed = math.random(0, 2147483647)
			KA.__firing = true
			local okF = pcall(function()
				Net.Fire:FireServer(CS.encodeFire(1, 1, p0,
					workspace:GetServerTimeNow(), { { Direction = dir, Seed = seed } }, out.snd))
			end)
			KA.__firing = false
			if not okF then
				return { err = "fire failed", done = i - 1 }
			end
			task.wait(math.clamp(tof + 0.02, 0.02, 0.8))
			Net.HitClaim:FireServer(CS.encodeClaim(seed, slot, 1, vh.Position))
			task.wait(0.075)
			out[#out + 1] = { d = math.floor((vh.Position - p0).Magnitude) }
		end
		return out
	end)
	if not ok then
		return { err = tostring(res) }
	end
	return res
end

KA.robust = function(vname, n)
	local ok, res = pcall(function()
		local me = game:GetService("Players").LocalPlayer
		local pl = game:GetService("Players"):FindFirstChild(vname)
		if not pl or not pl.Character then
			return { err = "victim not found" }
		end
		local w = weaponInfo()
		if not w or not w.gun then
			return { err = "no gun" }
		end
		local ch = me.Character
		local head = ch and ch:FindFirstChild("Head")
		local p0 = w.muzzle or (head and head.Position)
		if not p0 then
			return { err = "no p0" }
		end
		local out = { n = n }
		for i = 1, n do
			local pok, plan = pcall(planShot, p0, pl.Character, w)
			if not (pok and type(plan) == "table") then
				return { err = "plan: " .. tostring(plan), done = i - 1 }
			end
			if not plan.ok then
				return {
					err = "not reachable: " .. tostring(plan.reason)
						.. (" blk=" .. tostring(plan.blk)),
					done = i - 1,
				}
			end
			local snd = soundByte(p0)
			local seed = math.random(0, 2147483647)
			KA.__firing = true
			local okF = pcall(function()
				Net.Fire:FireServer(CS.encodeFire(1, 1, p0,
					workspace:GetServerTimeNow(),
					{ { Direction = plan.dir, Seed = seed } }, snd))
			end)
			KA.__firing = false
			if not okF then
				return { err = "fire failed", done = i - 1 }
			end
			task.wait(plan.tof + 0.03)
			Net.HitClaim:FireServer(CS.encodeClaim(seed,
				pl:GetAttribute("NetSlot"), plan.partId, plan.impact))
			out[#out + 1] = {
				part = plan.partName, pid = plan.partId,
				impact = string.format("%.1f,%.1f,%.1f",
					plan.impact.X, plan.impact.Y, plan.impact.Z),
				wall = plan.wallBanged and 1 or 0,
			}
			task.wait(0.08)
		end
		return out
	end)
	if not ok then
		return { err = tostring(res) }
	end
	return res
end

task.defer(function()
	pcall(function()
		KA.start()
	end)
end)

return { installed = true, autoStarted = true }
