local HttpService = game:GetService("HttpService")

local ParticleFingerprint = {}

-- I was too lazy to write these so I asked ai
local CAPTURE_PROPS = {
	"Name",
	"Enabled",
	"Texture",
	"EmissionDirection",
	"Rate",
	"Speed",
	"SpeedInheritance",
	"Lifetime",
	"Size",
	"Color",
	"Transparency",
	"Rotation",
	"RotSpeed",
	"LightEmission",
	"LightInfluence",
	"VelocitySpread",
	"Drag",
	"Acceleration",
	"LockedToPart",
	"Brightness",
	"Orientation",
	"FlipbookLayout",
	"FlipbookFramerate",
	"FlipbookRows",
	"FlipbookColumns",
	"FlipbookMode",
	"FlipbookStartRandom",
}

-- who's my little helper
local function serializeNumberRange(nr)
	if not nr then return nil end
	return {min = nr.Min, max = nr.Max}
end

local function deserializeNumberRange(tbl)
	if not tbl then return nil end
	return NumberRange.new(tbl.min, tbl.max)
end

local function serializeNumberSequence(ns)
	if not ns then return nil end
	local out = {}
	for i, k in ipairs(ns.Keypoints) do
		table.insert(out, {Time = k.Time, Value = k.Value, Envelope = k.Envelope})
	end
	return out
end

local function deserializeNumberSequence(tbl)
	if not tbl then return nil end
	local kp = {}
	for i, v in ipairs(tbl) do
		table.insert(kp, NumberSequenceKeypoint.new(v.Time, v.Value, v.Envelope or 0))
	end
	return NumberSequence.new(kp)
end

local function serializeColorSequence(cs)
	if not cs then return nil end
	local out = {}
	for i, k in ipairs(cs.Keypoints) do
		table.insert(out, {Time = k.Time, Color = {k.Value.r, k.Value.g, k.Value.b}})
	end
	return out
end

local function deserializeColorSequence(tbl)
	if not tbl then return nil end
	local kp = {}
	for i, v in ipairs(tbl) do
		local c = Color3.new(unpack(v.Color))
		table.insert(kp, ColorSequenceKeypoint.new(v.Time, c))
	end
	return ColorSequence.new(kp)
end

-- Minimal base64 encoder/decoder for compact storage
local b='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
local function base64Encode(data)
	return ((data:gsub('.', function(x) 
		local r,bits = '', x:byte()
		for i=8,1,-1 do r = r .. (bits%2^i - bits%2^(i-1) > 0 and '1' or '0') end
		return r
	end)..'0000'):gsub('%d%d%d?%d?%d?%d?', function(x)
		if #x < 6 then return '' end
		local c = 0
		for i=1,6 do c = c*2 + (x:sub(i,i) == '1' and 1 or 0) end
		return b:sub(c+1,c+1)
	end) .. ({ '', '==', '=' })[#data%3+1])
end

local function base64Decode(data)
	data = data:gsub('[^'..b..'=]', '')
	return (data:gsub('.', function(x)
		if x == '=' then return '' end
		local v = b:find(x)-1
		local s = ''
		for i = 6,1,-1 do s = s .. (v%2^i - v%2^(i-1) > 0 and '1' or '0') end
		return s
	end):gsub('%d%d%d?%d?%d?%d?%d?%d?', function(x)
		if #x ~= 8 then return '' end
		local c = 0
		for i=1,8 do c = c*2 + (x:sub(i,i)=='1' and 1 or 0) end
		return string.char(c)
	end))
end

-- Deterministic string hashing (FNV-1a 32-bit) for fingerprint id
local function fnv1a32(s)
	local hash = 0x811c9dc5
	for i = 1, #s do
		hash = bit32.bxor(hash, string.byte(s, i))
		hash = (hash * 0x01000193) % 2^32
	end
	return string.format("%08X", hash)
end

-- Don't ask me, I used ai for this function
local function propToSerializable(val)
	if typeof(val) == "Instance" then
		return {__type = "Instance", class = val.ClassName, name = val.Name}
	elseif typeof(val) == "Color3" then
		return {__type = "Color3", v = {val.R, val.G, val.B}}
	elseif typeof(val) == "NumberRange" then
		return {__type = "NumberRange", v = serializeNumberRange(val)}
	elseif typeof(val) == "NumberSequence" then
		return {__type = "NumberSequence", v = serializeNumberSequence(val)}
	elseif typeof(val) == "ColorSequence" then
		return {__type = "ColorSequence", v = serializeColorSequence(val)}
	elseif typeof(val) == "BrickColor" then
		local c = val.Color
		return {__type = "Color3", v = {c.R, c.G, c.B}}
	elseif typeof(val) == "EnumItem" then
		return {__type = "EnumItem", enumType = tostring(val.EnumType), name = val.Name}
	else
		return val
	end
end

local function serializableToProp(val)
	if type(val) == "table" and val.__type then
		if val.__type == "Color3" then
			return Color3.new(unpack(val.v))
		elseif val.__type == "NumberRange" then
			return deserializeNumberRange(val.v)
		elseif val.__type == "NumberSequence" then
			return deserializeNumberSequence(val.v)
		elseif val.__type == "ColorSequence" then
			return deserializeColorSequence(val.v)
		elseif val.__type == "EnumItem" then
			local ok, e = pcall(function() return Enum[val.enumType] end)
			if ok and e and e[val.name] then
				return e[val.name]
			end
			return nil
		elseif val.__type == "Instance" then
			return nil
		end
	end
	return val
end

-- I love to read, but always use protection
local function safeRead(inst, prop)
	local ok, val = pcall(function()
		return inst[prop]
	end)
	if not ok then return nil end
	return val
end

-- Capture single ParticleEmitter into a serializable table
function ParticleFingerprint.Capture(emitter)
	assert(typeof(emitter) == "Instance" and emitter:IsA("ParticleEmitter"), "Capture expects a ParticleEmitter instance")
	local data = {}
	for _, prop in ipairs(CAPTURE_PROPS) do
		local ok, val = pcall(function() return emitter[prop] end)
		if ok and val ~= nil then
			if typeof(val) == "NumberRange" then
				data[prop] = {__type = "NumberRange", v = serializeNumberRange(val)}
			elseif typeof(val) == "NumberSequence" then
				data[prop] = {__type = "NumberSequence", v = serializeNumberSequence(val)}
			elseif typeof(val) == "ColorSequence" then
				data[prop] = {__type = "ColorSequence", v = serializeColorSequence(val)}
			elseif typeof(val) == "Color3" then
				data[prop] = {__type = "Color3", v = {val.R, val.G, val.B}}
			elseif typeof(val) == "EnumItem" then
				data[prop] = {__type = "EnumItem", enumType = tostring(val.EnumType), name = val.Name}
			else
				data[prop] = val
			end
		end
	end

	data["_EmitterName"] = emitter.Name

	local json = HttpService:JSONEncode(data)
	local b64 = base64Encode(json)

	local id = "FP-" .. fnv1a32(json)

	return { id = id, data = b64 }
end

-- Capture a folder (or any parent) of ParticleEmitters into a single fingerprint (array)
function ParticleFingerprint.CaptureFolder(parent)
	assert(typeof(parent) == "Instance", "CaptureFolder expects an Instance")
	local arr = {}
	for _, child in ipairs(parent:GetDescendants()) do
		if child:IsA("ParticleEmitter") then
			local snap = ParticleFingerprint.Capture(child)
			table.insert(arr, {name = child.Name, id = snap.id, data = snap.data})
		end
	end
	local json = HttpService:JSONEncode(arr)
	local b64 = base64Encode(json)
	local id = "FPF-" .. fnv1a32(json)
	return { id = id, data = b64 }
end

-- Recreate single emitter from the data
function ParticleFingerprint.Recreate(parent, b64data)
	assert(typeof(parent) == "Instance", "Recreate expects a parent Instance")
	local json = base64Decode(b64data)
	local tbl = HttpService:JSONDecode(json)

	local newEmitter = Instance.new("ParticleEmitter")
	for k, v in pairs(tbl) do
		if k == "_EmitterName" then
			newEmitter.Name = v or "Particle"
		else
			local des = serializableToProp(v)
			if des ~= nil then
				pcall(function() newEmitter[k] = des end)
			end
		end
	end

	newEmitter.Parent = parent
	return newEmitter
end

-- Recreate multiple emitters from a folder fingerprint
function ParticleFingerprint.RecreateFolder(parent, b64data)
	local json = base64Decode(b64data)
	local arr = HttpService:JSONDecode(json)
	local created = {}
	for _, entry in ipairs(arr) do
		if entry and entry.data then
			local e = ParticleFingerprint.Recreate(parent, entry.data)
			if entry.name then
				e.Name = entry.name
			end
			table.insert(created, e)
		end
	end
	return created
end

-- quick pretty print of snapshot (for debugging)
function ParticleFingerprint.Pretty(snapshot)
	if not snapshot or not snapshot.data then return nil end
	local json = base64Decode(snapshot.data)
	local tbl = HttpService:JSONDecode(json)
	return tbl
end

return ParticleFingerprint
