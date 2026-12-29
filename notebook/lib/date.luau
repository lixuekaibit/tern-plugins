--!strict
-- Local-timezone date helpers and Monday-first month grid builder.
-- Zero-allocation Sakamoto weekday calculation avoids DST midnight glitches.

export type CalendarCell = {
	date: string,
	day: number,
	inMonth: boolean,
	isToday: boolean,
}

local MONTH_DAYS = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
local SAKAMOTO_T = { 0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4 }

local M = {}

local function is_leap_year(y: number): boolean
	return (y % 4 == 0) and (y % 100 ~= 0 or y % 400 == 0)
end

function M.today(): string
	return os.date("%Y-%m-%d") :: string
end

function M.now_hms(): string
	return os.date("%H:%M:%S") :: string
end

function M.local_tz_name(): string
	local ok, tz = pcall(os.date, "%z")
	if ok and type(tz) == "string" then
		return tz
	end
	return ""
end

function M.days_in_month(y: number, m: number): number
	if m < 1 or m > 12 then
		return 0
	end
	if m == 2 and is_leap_year(y) then
		return 29
	end
	return MONTH_DAYS[m]
end

function M.parse_ymd(ymd: string): (number?, number?, number?)
	if type(ymd) ~= "string" then
		return nil, nil, nil
	end
	local ys, ms, ds = string.match(ymd, "^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
	if ys == nil or ms == nil or ds == nil then
		return nil, nil, nil
	end
	return tonumber(ys), tonumber(ms), tonumber(ds)
end

function M.is_valid_ymd(s: any): boolean
	if type(s) ~= "string" then
		return false
	end
	local y, m, d = M.parse_ymd(s)
	if y == nil or m == nil or d == nil then
		return false
	end
	if m < 1 or m > 12 then
		return false
	end
	local dim = M.days_in_month(y, m)
	return d >= 1 and d <= dim
end

function M.format_ymd(y: number, m: number, d: number): string
	return string.format("%04d-%02d-%02d", y, m, d)
end

function M.year_month_of(ymd: string): string
	if #ymd >= 7 then
		return string.sub(ymd, 1, 7)
	end
	return ymd
end

function M.shift_month(ym: string, delta: number): string
	local ys, ms = string.match(ym, "^(%d%d%d%d)%-(%d%d)$")
	local y = tonumber(ys)
	local m = tonumber(ms)
	if y == nil or m == nil or m < 1 or m > 12 then
		return ym
	end
	local total = y * 12 + (m - 1) + math.floor(delta)
	local ny = math.floor(total / 12)
	local nm = (total % 12) + 1
	return string.format("%04d-%02d", ny, nm)
end

-- Returns 1 = Monday .. 7 = Sunday using Sakamoto's algorithm.
function M.weekday_mon1(y: number, m: number, d: number): number
	local yy = if m < 3 then y - 1 else y
	local dow0 = (yy + math.floor(yy / 4) - math.floor(yy / 100) + math.floor(yy / 400) + SAKAMOTO_T[m] + d) % 7
	return if dow0 == 0 then 7 else dow0
end

function M.build_month_grid(ym: string, today_ymd: string): { CalendarCell }
	local ys, ms = string.match(ym, "^(%d%d%d%d)%-(%d%d)$")
	local y = tonumber(ys)
	local m = tonumber(ms)
	if y == nil or m == nil or m < 1 or m > 12 then
		return {}
	end

	local dim = M.days_in_month(y, m)
	local first_wd = M.weekday_mon1(y, m, 1)
	local leading = first_wd - 1
	local total_needed = leading + dim
	local cell_count = if total_needed > 35 then 42 else 35

	local prev_y = if m == 1 then y - 1 else y
	local prev_m = if m == 1 then 12 else m - 1
	local prev_dim = M.days_in_month(prev_y, prev_m)

	local next_y = if m == 12 then y + 1 else y
	local next_m = if m == 12 then 1 else m + 1

	local cells: { CalendarCell } = table.create(cell_count)

	-- Leading days from previous month
	for i = 1, leading do
		local d = prev_dim - leading + i
		local date_str = M.format_ymd(prev_y, prev_m, d)
		table.insert(cells, {
			date = date_str,
			day = d,
			inMonth = false,
			isToday = date_str == today_ymd,
		})
	end

	-- Current month days
	for d = 1, dim do
		local date_str = M.format_ymd(y, m, d)
		table.insert(cells, {
			date = date_str,
			day = d,
			inMonth = true,
			isToday = date_str == today_ymd,
		})
	end

	-- Trailing days from next month
	local trailing = cell_count - total_needed
	for d = 1, trailing do
		local date_str = M.format_ymd(next_y, next_m, d)
		table.insert(cells, {
			date = date_str,
			day = d,
			inMonth = false,
			isToday = date_str == today_ymd,
		})
	end

	return cells
end

return M
