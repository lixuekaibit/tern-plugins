--!strict
-- Configuration loader and lightweight TOML subset parser for notebook plugin.
-- Reads ~/.config/tern/notebook.toml and persists first-run start_date in tern.kv.

export type ExternalProviderConfig = {
	name: string,
	command: { string },
	enabled: boolean,
}

export type NotebookConfig = {
	journal_dir: string,
	stickies_file: string,
	start_date: string,
	refresh_interval_sec: number,
	thresholds: {
		non_cache: { number },
		total: { number },
	},
	providers: { ExternalProviderConfig },
}

local DEFAULT_JOURNAL_DIR = "~/Documents/Obsidian Vault/Brain Evolution/Journal"
local CONFIG_PATH = "~/.config/tern/notebook.toml"
local MAX_CONFIG_BYTES = 1024 * 1024
local DEFAULT_REFRESH_SEC = 3600
local MIN_REFRESH_SEC = 15
local DEFAULT_THRESHOLDS_NON_CACHE = { 200000, 1000000, 3000000 }
local DEFAULT_THRESHOLDS_TOTAL = { 2000000, 10000000, 30000000 }
local MONTH_DAYS = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }

local M = {}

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

local function is_valid_ymd(s: any): boolean
	if type(s) ~= "string" then
		return false
	end
	local ys, ms, ds = string.match(s, "^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
	if ys == nil or ms == nil or ds == nil then
		return false
	end
	local y = tonumber(ys)
	local m = tonumber(ms)
	local d = tonumber(ds)
	if y == nil or m == nil or d == nil or m < 1 or m > 12 or d < 1 then
		return false
	end
	local dim = MONTH_DAYS[m]
	if m == 2 and (y % 4 == 0) and (y % 100 ~= 0 or y % 400 == 0) then
		dim = 29
	end
	return d <= dim
end

local function strip_trailing_slash(path: string): string
	local p = path
	while #p > 1 and string.sub(p, -1) == "/" do
		p = string.sub(p, 1, -2)
	end
	return p
end

function M.expand_home(path: string): string
	if path == "~" or string.sub(path, 1, 2) == "~/" then
		local home = tern.getenv("HOME")
		if type(home) == "string" and #home > 0 then
			local base = strip_trailing_slash(home)
			if path == "~" then
				return if base == "" then "/" else base
			end
			local rest = string.sub(path, 2)
			if base == "/" then
				return strip_trailing_slash(rest)
			end
			return strip_trailing_slash(base .. rest)
		end
	end
	return strip_trailing_slash(path)
end

-- Strips inline `#` comments outside quoted strings and reports bracket depth delta.
local function strip_comment_and_scan_brackets(line: string, in_dq: boolean, in_sq: boolean): (string, boolean, boolean, number)
	local n = #line
	local i = 1
	local delta = 0
	while i <= n do
		local c = string.sub(line, i, i)
		if in_dq then
			if c == "\\" then
				i += 2
				continue
			elseif c == '"' then
				in_dq = false
			end
		elseif in_sq then
			if c == "'" then
				in_sq = false
			end
		else
			if c == '"' then
				in_dq = true
			elseif c == "'" then
				in_sq = true
			elseif c == "#" then
				return string.sub(line, 1, i - 1), in_dq, in_sq, delta
			elseif c == "[" then
				delta += 1
			elseif c == "]" then
				delta -= 1
			end
		end
		i += 1
	end
	return line, in_dq, in_sq, delta
end

local function parse_double_quoted(raw: string): (string, boolean)
	local n = #raw
	if n < 2 or string.sub(raw, 1, 1) ~= '"' or string.sub(raw, -1) ~= '"' then
		return "", false
	end
	local out: { string } = {}
	local i = 2
	while i < n do
		local c = string.sub(raw, i, i)
		if c == "\\" then
			if i + 1 >= n then
				return "", false
			end
			local next_c = string.sub(raw, i + 1, i + 1)
			if next_c == "n" then
				table.insert(out, "\n")
			elseif next_c == "t" then
				table.insert(out, "\t")
			elseif next_c == '"' then
				table.insert(out, '"')
			elseif next_c == "\\" then
				table.insert(out, "\\")
			elseif next_c == "r" then
				table.insert(out, "\r")
			else
				table.insert(out, next_c)
			end
			i += 2
		else
			table.insert(out, c)
			i += 1
		end
	end
	return table.concat(out), true
end

local function parse_scalar(raw: string): (any, boolean)
	local s = trim(raw)
	if #s == 0 then
		return nil, false
	end
	local first = string.sub(s, 1, 1)
	if first == '"' then
		return parse_double_quoted(s)
	elseif first == "'" then
		if #s >= 2 and string.sub(s, -1) == "'" then
			return string.sub(s, 2, -2), true
		end
		return nil, false
	elseif s == "true" then
		return true, true
	elseif s == "false" then
		return false, true
	else
		local num_str = string.gsub(s, "_", "")
		if string.match(num_str, "^[+-]?%d+$") or string.match(num_str, "^[+-]?%d+%.%d+$") then
			local n = tonumber(num_str)
			if n ~= nil then
				return n, true
			end
		end
	end
	return nil, false
end

local function parse_array(raw: string): ({ any }?, boolean)
	local s = trim(raw)
	if #s < 2 or string.sub(s, 1, 1) ~= "[" or string.sub(s, -1) ~= "]" then
		return nil, false
	end
	local inner = trim(string.sub(s, 2, -2))
	if #inner == 0 then
		return {}, true
	end

	local items: { any } = {}
	local n = #inner
	local i = 1
	local start = 1
	local in_dq = false
	local in_sq = false
	local depth = 0

	local function push_token(tok_end: number): boolean
		local tok = trim(string.sub(inner, start, tok_end))
		if #tok == 0 then
			return true -- allow trailing comma
		end
		if string.sub(tok, 1, 1) == "[" then
			local sub, ok = parse_array(tok)
			if not ok then
				return false
			end
			table.insert(items, sub)
			return true
		end
		local val, ok = parse_scalar(tok)
		if not ok then
			return false
		end
		table.insert(items, val)
		return true
	end

	while i <= n do
		local c = string.sub(inner, i, i)
		if in_dq then
			if c == "\\" then
				i += 2
				continue
			elseif c == '"' then
				in_dq = false
			end
		elseif in_sq then
			if c == "'" then
				in_sq = false
			end
		else
			if c == '"' then
				in_dq = true
			elseif c == "'" then
				in_sq = true
			elseif c == "[" then
				depth += 1
			elseif c == "]" then
				depth -= 1
			elseif c == "," and depth == 0 then
				if not push_token(i - 1) then
					return nil, false
				end
				start = i + 1
			end
		end
		i += 1
	end

	if in_dq or in_sq or depth ~= 0 then
		return nil, false
	end
	if not push_token(n) then
		return nil, false
	end
	return items, true
end

local function parse_value(raw: string): (any, boolean)
	local s = trim(raw)
	if #s == 0 then
		return nil, false
	end
	if string.sub(s, 1, 1) == "[" then
		return parse_array(s)
	end
	return parse_scalar(s)
end

function M.parse_toml(text: string): { [string]: any }
	local root: { [string]: any } = {}
	local target: { [string]: any } = root

	local pos = 1
	local len = #text
	local pending_key: string? = nil
	local pending_val: string? = nil
	local pending_depth = 0
	local pending_dq = false
	local pending_sq = false

	local function assign_kv(key: string, val_str: string)
		local val, ok = parse_value(val_str)
		if ok then
			target[key] = val
		end
	end

	while pos <= len do
		local nl = string.find(text, "\n", pos, true)
		local line_end = if nl then nl - 1 else len
		local raw_line = string.sub(text, pos, line_end)
		if #raw_line > 0 and string.sub(raw_line, -1) == "\r" then
			raw_line = string.sub(raw_line, 1, -2)
		end
		pos = if nl then nl + 1 else len + 1

		if pending_key ~= nil then
			local cleaned, in_dq, in_sq, delta = strip_comment_and_scan_brackets(raw_line, pending_dq, pending_sq)
			pending_dq = in_dq
			pending_sq = in_sq
			pending_depth += delta
			pending_val = (pending_val :: string) .. "\n" .. cleaned
			if pending_depth <= 0 then
				assign_kv(pending_key, pending_val :: string)
				pending_key = nil
				pending_val = nil
				pending_depth = 0
				pending_dq = false
				pending_sq = false
			end
			continue
		end

		local cleaned = strip_comment_and_scan_brackets(raw_line, false, false)
		local line = trim(cleaned)
		if #line == 0 then
			continue
		end

		-- Array-of-tables header: [[name]]
		local array_sec = string.match(line, "^%[%[([A-Za-z0-9_%-]+)%]%]$")
		if array_sec ~= nil then
			if type(root[array_sec]) ~= "table" then
				root[array_sec] = {}
			end
			local entry: { [string]: any } = {}
			table.insert(root[array_sec], entry)
			target = entry
			continue
		end

		-- Table header: [name]
		local sec = string.match(line, "^%[([A-Za-z0-9_%-]+)%]$")
		if sec ~= nil then
			if type(root[sec]) ~= "table" then
				root[sec] = {}
			end
			target = root[sec]
			continue
		end

		-- Key = Value
		local eq = string.find(line, "=", 1, true)
		if eq ~= nil then
			local key = trim(string.sub(line, 1, eq - 1))
			if string.match(key, "^[A-Za-z0-9_%-]+$") then
				local val_part = trim(string.sub(line, eq + 1))
				local _, in_dq, in_sq, delta = strip_comment_and_scan_brackets(val_part, false, false)
				if string.sub(val_part, 1, 1) == "[" and delta > 0 then
					pending_key = key
					pending_val = val_part
					pending_depth = delta
					pending_dq = in_dq
					pending_sq = in_sq
				else
					assign_kv(key, val_part)
				end
			end
		end
	end

	return root
end

local function clone_thresholds(src: { number }): { number }
	return { src[1], src[2], src[3] }
end

local function validate_thresholds(val: any, fallback: { number }): { number }
	if type(val) ~= "table" or #val ~= 3 then
		return clone_thresholds(fallback)
	end
	local t1 = val[1]
	local t2 = val[2]
	local t3 = val[3]
	if type(t1) ~= "number" or type(t2) ~= "number" or type(t3) ~= "number" then
		return clone_thresholds(fallback)
	end
	if t1 ~= t1 or t2 ~= t2 or t3 ~= t3 then
		return clone_thresholds(fallback)
	end
	if t1 > 0 and t1 < t2 and t2 < t3 then
		return { t1, t2, t3 }
	end
	return clone_thresholds(fallback)
end

function M.load(today_ymd: string): NotebookConfig
	local default_journal = M.expand_home(DEFAULT_JOURNAL_DIR)
	local cfg: NotebookConfig = {
		journal_dir = default_journal,
		stickies_file = default_journal .. "/_stickies.json",
		start_date = "",
		refresh_interval_sec = DEFAULT_REFRESH_SEC,
		thresholds = {
			non_cache = clone_thresholds(DEFAULT_THRESHOLDS_NON_CACHE),
			total = clone_thresholds(DEFAULT_THRESHOLDS_TOTAL),
		},
		providers = {},
	}

	local raw: { [string]: any } = {}
	local env_cfg = tern.getenv("NOTEBOOK_CONFIG_PATH")
	local cfg_path = M.expand_home(if type(env_cfg) == "string" and #trim(env_cfg) > 0 then trim(env_cfg) else CONFIG_PATH)
	local ok_ex, exists = pcall(tern.fs.exists, cfg_path)
	if ok_ex and exists then
		local ok_read, content = pcall(tern.fs.read, cfg_path, MAX_CONFIG_BYTES)
		if ok_read and type(content) == "string" then
			local ok_parse, parsed = pcall(M.parse_toml, content)
			if ok_parse and type(parsed) == "table" then
				raw = parsed
			else
				tern.log.warn("notebook: failed to parse config", cfg_path, tostring(parsed))
			end
		else
			tern.log.warn("notebook: failed to read config", cfg_path, tostring(content))
		end
	end

	if type(raw.journal_dir) == "string" and #trim(raw.journal_dir) > 0 then
		cfg.journal_dir = M.expand_home(trim(raw.journal_dir))
	end

	if type(raw.stickies_file) == "string" and #trim(raw.stickies_file) > 0 then
		cfg.stickies_file = M.expand_home(trim(raw.stickies_file))
	else
		local base_dir = strip_trailing_slash(cfg.journal_dir)
		if base_dir == "/" then
			cfg.stickies_file = "/_stickies.json"
		else
			cfg.stickies_file = base_dir .. "/_stickies.json"
		end
	end

	if type(raw.refresh_interval_sec) == "number" then
		local sec = math.floor(raw.refresh_interval_sec)
		if sec == 0 then
			cfg.refresh_interval_sec = 0
		elseif sec > 0 then
			cfg.refresh_interval_sec = math.max(MIN_REFRESH_SEC, sec)
		end
	end

	if type(raw.thresholds) == "table" then
		cfg.thresholds.non_cache = validate_thresholds(raw.thresholds.non_cache, DEFAULT_THRESHOLDS_NON_CACHE)
		cfg.thresholds.total = validate_thresholds(raw.thresholds.total, DEFAULT_THRESHOLDS_TOTAL)
	end

	if type(raw.providers) == "table" then
		for _, item in raw.providers do
			if type(item) == "table" and type(item.name) == "string" and #item.name > 0 and type(item.command) == "table" then
				local cmd: { string } = {}
				local valid_cmd = #item.command > 0
				for _, arg in item.command do
					if type(arg) ~= "string" or #arg == 0 then
						valid_cmd = false
						break
					end
					if arg == "~" or string.sub(arg, 1, 2) == "~/" then
						table.insert(cmd, M.expand_home(arg))
					else
						table.insert(cmd, arg)
					end
				end
				if valid_cmd then
					local enabled = if type(item.enabled) == "boolean" then item.enabled else true
					table.insert(cfg.providers, {
						name = item.name,
						command = cmd,
						enabled = enabled,
					})
				end
			end
		end
	end

	-- start_date resolution: config -> tern.kv -> persist today_ymd
	if is_valid_ymd(raw.start_date) then
		cfg.start_date = raw.start_date
	else
		local ok_kv, stored = pcall(tern.kv.get, "start_date")
		if ok_kv and is_valid_ymd(stored) then
			cfg.start_date = stored
		else
			cfg.start_date = today_ymd
			local ok_set, err_set = pcall(tern.kv.set, "start_date", today_ymd)
			if not ok_set then
				tern.log.warn("notebook: failed to persist start_date", tostring(err_set))
			end
		end
	end

	return cfg
end

return M
