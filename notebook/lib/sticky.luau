--!strict
-- Global sticky notes storage and presentation helpers.
-- Persists sticky notes as JSON inside Obsidian Vault (default <journal_dir>/_stickies.json).

export type StickyNote = {
	id: string,
	title: string,
	content: string,
	color: number,
	tilt: number,
	lift: number,
	created_at: string,
	updated_at: string,
}

local MAX_STICKIES_BYTES = 2 * 1024 * 1024
local COLOR_COUNT = 8
local TILT_COUNT = 5
local LIFT_COUNT = 3
local DEFAULT_PREVIEW_LINES = 4
local MAX_LABEL_CHARS = 10
local MAX_PREVIEW_LINE_CHARS = 28

local M = {}

local seeded = false
local id_seq = 0

local function ensure_seeded()
	if not seeded then
		seeded = true
		local t = os.time()
		local c = math.floor(os.clock() * 100000)
		math.randomseed(t + c)
		-- Warm up Luau PRNG
		local _ = math.random()
		local _ = math.random()
	end
end

local function trim(s: string): string
	local start_idx = string.find(s, "[^%s]")
	if start_idx == nil then
		return ""
	end
	local end_idx = string.find(s, "[^%s]%s*$")
	if end_idx == nil then
		return string.sub(s, start_idx)
	end
	return string.sub(s, start_idx, end_idx)
end

local function clamp_int(v: any, min_v: number, max_v: number, fallback: number): number
	if type(v) ~= "number" or v ~= v then
		return fallback
	end
	local n = math.floor(v)
	if n < min_v or n > max_v then
		return fallback
	end
	return n
end

local function parent_dir(path: string): string?
	local idx = string.match(path, "^(.*)/[^/]+$")
	if idx == nil or #idx == 0 then
		return nil
	end
	return idx
end

-- UTF-8 safe truncation by codepoint count.
local function truncate_utf8(s: string, max_chars: number): string
	if #s <= max_chars then
		return s
	end
	local count = 0
	local byte_len = #s
	local i = 1
	while i <= byte_len do
		local b = string.byte(s, i)
		local char_len = 1
		if b >= 240 then
			char_len = 4
		elseif b >= 224 then
			char_len = 3
		elseif b >= 192 then
			char_len = 2
		end
		count += 1
		if count > max_chars then
			return string.sub(s, 1, i - 1) .. "…"
		end
		i += char_len
	end
	return s
end

local function strip_md_prefix(line: string): string
	local s = trim(line)
	s = string.gsub(s, "^#+%s*", "")
	s = string.gsub(s, "^[%-%*%+]%s+%[[ xX]%]%s*", "")
	s = string.gsub(s, "^[%-%*%+]%s+", "")
	s = string.gsub(s, "^%d+%.%s+", "")
	return trim(s)
end

function M.pick_random_color(avoid: number?): number
	ensure_seeded()
	if avoid ~= nil and avoid >= 0 and avoid < COLOR_COUNT then
		local idx = math.random(0, COLOR_COUNT - 2)
		if idx >= avoid then
			idx += 1
		end
		return idx
	end
	return math.random(0, COLOR_COUNT - 1)
end

function M.reroll_color(current: number): number
	return M.pick_random_color(current)
end

function M.new_sticky(existing: { StickyNote }, now_str: string): StickyNote
	ensure_seeded()
	id_seq += 1

	local prev: StickyNote? = if #existing > 0 then existing[#existing] else nil
	local prev_color: number? = if prev ~= nil then prev.color else nil
	local prev_tilt: number = if prev ~= nil then prev.tilt else -1
	local prev_lift: number = if prev ~= nil then prev.lift else -1

	local color = M.pick_random_color(prev_color)

	local tilt = math.random(0, TILT_COUNT - 1)
	if tilt == prev_tilt then
		tilt = (tilt + 1 + math.random(0, TILT_COUNT - 2)) % TILT_COUNT
	end

	local lift = math.random(0, LIFT_COUNT - 1)
	if lift == prev_lift then
		lift = (lift + 1) % LIFT_COUNT
	end

	local rand_hex = string.format("%04x", math.random(0, 65535))
	local id = string.format("st_%d_%d_%s", os.time(), id_seq, rand_hex)

	return {
		id = id,
		title = "",
		content = "",
		color = color,
		tilt = tilt,
		lift = lift,
		created_at = now_str,
		updated_at = now_str,
	}
end

function M.tab_label(item: StickyNote): string
	local t = trim(item.title or "")
	if #t > 0 then
		return truncate_utf8(t, MAX_LABEL_CHARS)
	end
	local content = item.content or ""
	local pos = 1
	local len = #content
	while pos <= len do
		local nl = string.find(content, "\n", pos, true)
		local line_end = if nl ~= nil then nl - 1 else len
		local line = strip_md_prefix(string.sub(content, pos, line_end))
		if #line > 0 then
			return truncate_utf8(line, MAX_LABEL_CHARS)
		end
		pos = if nl ~= nil then nl + 1 else len + 1
	end
	return "便签"
end

function M.preview_lines(item: StickyNote, max_lines: number?): { string }
	local limit = max_lines or DEFAULT_PREVIEW_LINES
	local lines: { string } = {}
	local content = item.content or ""
	local pos = 1
	local len = #content
	while pos <= len and #lines < limit do
		local nl = string.find(content, "\n", pos, true)
		local line_end = if nl ~= nil then nl - 1 else len
		local raw_line = string.sub(content, pos, line_end)
		if #raw_line > 0 and string.sub(raw_line, -1) == "\r" then
			raw_line = string.sub(raw_line, 1, -2)
		end
		local cleaned = trim(raw_line)
		if #cleaned > 0 then
			table.insert(lines, truncate_utf8(cleaned, MAX_PREVIEW_LINE_CHARS))
		end
		pos = if nl ~= nil then nl + 1 else len + 1
	end
	return lines
end

function M.read_stickies(path: string): { StickyNote }
	local ok_ex, exists = pcall(tern.fs.exists, path)
	if not ok_ex or not exists then
		return {}
	end
	local ok_read, raw = pcall(tern.fs.read, path, MAX_STICKIES_BYTES)
	if not ok_read or type(raw) ~= "string" or #raw == 0 then
		return {}
	end
	local ok_dec, decoded = pcall(tern.json.decode, raw)
	if not ok_dec or type(decoded) ~= "table" then
		tern.log.warn("notebook: failed to decode stickies file, backing up:", path)
		pcall(tern.fs.write, path .. ".corrupt.bak", raw)
		return {}
	end

	local raw_items = if type(decoded.items) == "table" then decoded.items else decoded
	if type(raw_items) ~= "table" then
		return {}
	end

	local out: { StickyNote } = {}
	local seen: { [string]: boolean } = {}
	for i, entry in ipairs(raw_items) do
		if type(entry) == "table" and type(entry.id) == "string" and #entry.id > 0 and not seen[entry.id] then
			seen[entry.id] = true
			local color = clamp_int(entry.color, 0, COLOR_COUNT - 1, (i - 1) % COLOR_COUNT)
			local tilt = clamp_int(entry.tilt, 0, TILT_COUNT - 1, (i - 1) % TILT_COUNT)
			local lift = clamp_int(entry.lift, 0, LIFT_COUNT - 1, (i - 1) % LIFT_COUNT)
			table.insert(out, {
				id = entry.id,
				title = if type(entry.title) == "string" then entry.title else "",
				content = if type(entry.content) == "string" then entry.content else "",
				color = color,
				tilt = tilt,
				lift = lift,
				created_at = if type(entry.created_at) == "string" then entry.created_at else "",
				updated_at = if type(entry.updated_at) == "string" then entry.updated_at else "",
			})
		end
	end
	return out
end

function M.write_stickies(path: string, items: { StickyNote }): (boolean, string?)
	local dir = parent_dir(path)
	if dir ~= nil then
		local ok_ex, exists = pcall(tern.fs.exists, dir)
		if not ok_ex or not exists then
			local ok_mk, err_mk = pcall(tern.fs.mkdir, dir)
			if not ok_mk then
				return false, tostring(err_mk)
			end
		end
	end

	local payload = {
		version = 1,
		items = tern.json.array(items),
	}
	local ok_enc, encoded = pcall(tern.json.encode, payload)
	if not ok_enc or type(encoded) ~= "string" then
		return false, tostring(encoded)
	end

	local ok_w, err_w = pcall(tern.fs.write, path, encoded)
	if not ok_w then
		return false, tostring(err_w)
	end
	return true, nil
end

return M
