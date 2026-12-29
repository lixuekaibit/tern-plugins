--!strict
-- Daily Markdown note storage helpers for Obsidian Vault Journal directory.
-- Never overwrites existing note files when ensuring or creating from template.

export type NoteReadResult = {
	date: string,
	path: string,
	exists: boolean,
	content: string,
}

local MAX_NOTE_BYTES = 4 * 1024 * 1024

local M = {}

local function strip_trailing_slash(dir: string): string
	local p = dir
	while #p > 1 and string.sub(p, -1) == "/" do
		p = string.sub(p, 1, -2)
	end
	return p
end

function M.ensure_dir(dir: string): (boolean, string?)
	local ok_ex, exists = pcall(tern.fs.exists, dir)
	if ok_ex and exists then
		return true, nil
	end
	local ok, err = pcall(tern.fs.mkdir, dir)
	if ok then
		return true, nil
	end
	return false, tostring(err)
end

function M.note_path(dir: string, ymd: string): string
	local clean_dir = strip_trailing_slash(dir)
	if clean_dir == "/" then
		return "/" .. ymd .. "_note.md"
	end
	return clean_dir .. "/" .. ymd .. "_note.md"
end

function M.default_template(ymd: string): string
	return "---\n"
		.. "date: " .. ymd .. "\n"
		.. "tags:\n"
		.. "  - journal\n"
		.. "---\n\n"
		.. "## 今日计划\n\n"
		.. "## 随手记\n\n"
		.. "## 总结\n"
end

function M.read_note(dir: string, ymd: string): NoteReadResult
	local path = M.note_path(dir, ymd)
	local ok_ex, exists = pcall(tern.fs.exists, path)
	if not ok_ex or not exists then
		return {
			date = ymd,
			path = path,
			exists = false,
			content = "",
		}
	end
	local ok_read, content = pcall(tern.fs.read, path, MAX_NOTE_BYTES)
	if not ok_read or type(content) ~= "string" then
		tern.log.warn("notebook: failed to read note", path, tostring(content))
		return {
			date = ymd,
			path = path,
			exists = true,
			content = "",
		}
	end
	return {
		date = ymd,
		path = path,
		exists = true,
		content = content,
	}
end

function M.write_note(dir: string, ymd: string, content: string): (boolean, string?)
	local ok_dir, err_dir = M.ensure_dir(dir)
	if not ok_dir then
		return false, err_dir
	end
	local path = M.note_path(dir, ymd)
	local ok, err = pcall(tern.fs.write, path, content)
	if ok then
		return true, nil
	end
	return false, tostring(err)
end

function M.create_from_template(dir: string, ymd: string): NoteReadResult
	local path = M.note_path(dir, ymd)
	local ok_ex, exists = pcall(tern.fs.exists, path)
	if ok_ex and exists then
		return M.read_note(dir, ymd)
	end
	local tmpl = M.default_template(ymd)
	local ok_w, err_w = M.write_note(dir, ymd, tmpl)
	if not ok_w then
		tern.log.warn("notebook: failed to create note", path, tostring(err_w))
		return {
			date = ymd,
			path = path,
			exists = false,
			content = tmpl,
		}
	end
	return {
		date = ymd,
		path = path,
		exists = true,
		content = tmpl,
	}
end

function M.ensure_today_note(dir: string, today_ymd: string): NoteReadResult
	return M.create_from_template(dir, today_ymd)
end

function M.scan_month_notes(dir: string, ym: string, visible_dates: { [string]: boolean }?): { [string]: boolean }
	local found: { [string]: boolean } = {}
	local ok, entries = pcall(tern.fs.list, dir)
	if not ok or type(entries) ~= "table" then
		return found
	end
	local ym_prefix = ym .. "-"
	for _, name in entries do
		if type(name) == "string" then
			local d = string.match(name, "^(%d%d%d%d%-%d%d%-%d%d)_note%.md$")
			if d ~= nil then
				if visible_dates ~= nil then
					if visible_dates[d] then
						found[d] = true
					end
				elseif string.sub(d, 1, #ym_prefix) == ym_prefix then
					found[d] = true
				end
			end
		end
	end
	return found
end

return M
