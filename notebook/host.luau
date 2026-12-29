--!strict

local configMod = require("./lib/config")
local dateMod = require("./lib/date")
local noteMod = require("./lib/note")
local providersMod = require("./lib/providers")
local stickyMod = require("./lib/sticky")

type StickyNote = stickyMod.StickyNote

type ModelUsage = {
	input: number,
	cache_read: number,
	output: number,
}

type DayUsage = {
	input: number,
	cache_read: number,
	output: number,
	models: { [string]: ModelUsage },
}

type UsageByDate = { [string]: DayUsage }

type Thresholds = {
	non_cache: { number },
	total: { number },
}

type NotebookConfig = {
	journal_dir: string,
	stickies_file: string,
	start_date: string,
	refresh_interval_sec: number,
	thresholds: Thresholds,
	providers: any,
}

type CalendarCell = {
	date: string,
	day: number,
	inMonth: boolean,
	isToday: boolean,
}

type NoteStatus = "saved" | "dirty" | "empty" | "error"
type PanelMode = "edit" | "preview"
type MetricMode = "non_cache" | "total"

type NoteState = {
	date: string,
	path: string,
	exists: boolean,
	content: string,
	revision: number,
	dirty: boolean,
	status: NoteStatus,
	statusText: string,
}

type State = {
	config: NotebookConfig,
	today: string,
	selectedDate: string,
	viewMonth: string,
	mode: PanelMode,
	metric: MetricMode,
	calendarCollapsed: boolean,
	detailOpen: boolean,
	splitBasis: number,
	note: NoteState,
	grid: { CalendarCell },
	noteDatesInMonth: { [string]: boolean },
	activeStickyId: string?,
	stickyRevision: number,
	stickyStatus: "saved" | "dirty" | "error",
	stickyStatusText: string,
}

type InstanceEntry = {
	state: State,
	cx: BlockCx,
}

local DEFAULT_SPLIT_BASIS = 6200
local MIN_SPLIT_BASIS = 2000
local MAX_SPLIT_BASIS = 8500
local DEFAULT_EMPTY_PREVIEW = "_暂无内容，切换至编辑模式开始记录_"
local MONTH_NAMES = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }

local function split_view_month(ym: string): (string, string)
	local yearStr, monthStr = string.match(ym, "^(%d%d%d%d)%-(%d%d)$")
	if yearStr == nil or monthStr == nil then
		return ym, ""
	end
	local monthNum = tonumber(monthStr)
	local monthShort = if monthNum ~= nil and MONTH_NAMES[monthNum] ~= nil then MONTH_NAMES[monthNum] else monthStr
	return monthShort, yearStr
end

-- Shared host-level usage and sticky-notes coordinator
local instances: { [number]: InstanceEntry } = {}
local sharedUsage: UsageByDate = {}
local sharedLoading = false
local sharedLastRefreshed: string? = nil
local scanInFlight = false
local refreshTimer: TimerHandle? = nil
local activeConfig: NotebookConfig? = nil

local sharedStickies: { StickyNote } = {}
local sharedStickiesLoaded = false
local sharedStickiesPath = ""

local function find_sticky_index(id: string): number?
	for i, item in ipairs(sharedStickies) do
		if item.id == id then
			return i
		end
	end
	return nil
end

local function stickies_signature(items: { StickyNote }): string
	local parts: { string } = {}
	for _, s in ipairs(items) do
		table.insert(parts, table.concat({
			s.id,
			s.title,
			s.content,
			tostring(s.color),
			tostring(s.tilt),
			tostring(s.lift),
			s.updated_at,
		}, "\0"))
	end
	return table.concat(parts, "\1")
end

local function ensure_stickies_loaded(path: string)
	if not sharedStickiesLoaded or sharedStickiesPath ~= path then
		sharedStickies = stickyMod.read_stickies(path)
		sharedStickiesLoaded = true
		sharedStickiesPath = path
	end
end

local function reload_stickies_if_clean(state: State): boolean
	for _, inst in pairs(instances) do
		if inst.state.activeStickyId ~= nil then
			return false
		end
	end
	local path = state.config.stickies_file
	local fresh = stickyMod.read_stickies(path)
	if sharedStickiesPath ~= path or stickies_signature(fresh) ~= stickies_signature(sharedStickies) then
		sharedStickies = fresh
		sharedStickiesLoaded = true
		sharedStickiesPath = path
		return true
	end
	return false
end

local function render_other_instances(exceptPane: number?, bumpStickyId: string?)
	for paneId, inst in pairs(instances) do
		if paneId ~= exceptPane then
			if bumpStickyId ~= nil and inst.state.activeStickyId == bumpStickyId then
				inst.state.stickyRevision = inst.state.stickyRevision + 1
			end
			inst.cx:render()
		end
	end
end

local function now_stamp(): string
	return dateMod.today() .. " " .. dateMod.now_hms()
end

local function clamp_split_basis(v: number): number
	if v < MIN_SPLIT_BASIS then
		return MIN_SPLIT_BASIS
	end
	if v > MAX_SPLIT_BASIS then
		return MAX_SPLIT_BASIS
	end
	return math.floor(v + 0.5)
end

local function has_any_instance(): boolean
	return next(instances) ~= nil
end

local function cancel_timer()
	if refreshTimer ~= nil then
		refreshTimer:cancel()
		refreshTimer = nil
	end
end

local function metric_value(dayUsage: DayUsage | ModelUsage | nil, metric: MetricMode): number
	if dayUsage == nil then
		return 0
	end
	if metric == "total" then
		return (dayUsage.input or 0) + (dayUsage.cache_read or 0) + (dayUsage.output or 0)
	end
	return (dayUsage.input or 0) + (dayUsage.output or 0)
end

local function heatmap_level(val: number, thresholds: { number }): number
	if val <= 0 then
		return 0
	end
	local t1 = thresholds[1] or 200000
	local t2 = thresholds[2] or 1000000
	local t3 = thresholds[3] or 3000000
	if val < t1 then
		return 1
	end
	if val < t2 then
		return 2
	end
	if val < t3 then
		return 3
	end
	return 4
end

local function format_tokens(n: number): string
	if n <= 0 then
		return "0"
	end
	if n < 1000 then
		return tostring(math.floor(n + 0.5))
	end
	if n < 1000000 then
		if n >= 100000 then
			return string.format("%.0fK", n / 1000)
		end
		local s = string.format("%.1f", n / 1000)
		s = string.gsub(s, "%.0$", "")
		return s .. "K"
	end
	if n >= 10000000 then
		local s = string.format("%.1f", n / 1000000)
		s = string.gsub(s, "%.0$", "")
		return s .. "M"
	end
	local s = string.format("%.2f", n / 1000000)
	s = string.gsub(s, "%.?0+$", "")
	return s .. "M"
end

local function visible_dates_set(grid: { CalendarCell }): { [string]: boolean }
	local set: { [string]: boolean } = {}
	for _, cell in ipairs(grid) do
		set[cell.date] = true
	end
	return set
end

local function refresh_month_grid_and_notes(state: State)
	local grid = dateMod.build_month_grid(state.viewMonth, state.today)
	state.grid = grid
	state.noteDatesInMonth = noteMod.scan_month_notes(state.config.journal_dir, state.viewMonth, visible_dates_set(grid))
end

local function reload_note_if_clean(state: State): boolean
	if state.note.dirty then
		return false
	end
	local res = noteMod.read_note(state.config.journal_dir, state.note.date)
	if res.exists ~= state.note.exists or res.content ~= state.note.content then
		state.note.exists = res.exists
		state.note.path = res.path
		state.note.content = res.content
		state.note.revision = state.note.revision + 1
		state.note.status = if res.exists then "saved" else "empty"
		state.note.statusText = if res.exists then "已加载" else "未创建"
		if res.exists then
			state.noteDatesInMonth[state.note.date] = true
		else
			state.noteDatesInMonth[state.note.date] = nil
		end
		return true
	end
	return false
end

local function trigger_usage_scan(cfg: NotebookConfig?)
	if scanInFlight then
		return
	end
	local useCfg = cfg or activeConfig
	if useCfg == nil then
		return
	end

	scanInFlight = true
	sharedLoading = true

	local tz = dateMod.local_tz_name()
	local ok, err = pcall(function()
		providersMod.collect(useCfg, tz, function(result: UsageByDate?)
			scanInFlight = false
			sharedLoading = false
			if type(result) == "table" then
				sharedUsage = result
			end
			sharedLastRefreshed = dateMod.now_hms()

			local nowToday = dateMod.today()
			for _, inst in pairs(instances) do
				if inst.state.today ~= nowToday then
					inst.state.today = nowToday
					inst.state.grid = dateMod.build_month_grid(inst.state.viewMonth, nowToday)
				end
				inst.cx:render()
			end
		end)
	end)

	if not ok then
		scanInFlight = false
		sharedLoading = false
		tern.log.warn("notebook: usage scan failed:", tostring(err))
		for _, inst in pairs(instances) do
			inst.cx:render()
		end
	end
end

local function ensure_timer(intervalSec: number)
	cancel_timer()
	if not has_any_instance() or intervalSec <= 0 then
		return
	end
	local ms = math.max(1000, math.floor(intervalSec * 1000))
	refreshTimer = tern.timer(ms, function(_cx)
		refreshTimer = nil
		if not has_any_instance() then
			return
		end
		local cfg = activeConfig
		if cfg ~= nil then
			trigger_usage_scan(cfg)
			ensure_timer(cfg.refresh_interval_sec)
		end
	end)
end

local function preview_markdown_text(content: string): string
	if content == "" then
		return DEFAULT_EMPTY_PREVIEW
	end
	local body = string.match(content, "^%-%-%-\r?\n.-\r?\n%-%-%-\r?\n*(.*)$")
	if body ~= nil then
		local trimmed = string.match(body, "^%s*(.-)%s*$")
		if trimmed ~= nil and trimmed ~= "" then
			return body
		end
	end
	return content
end

local def: BlockDef<State> = {
	init = function(cx: BlockCx, _args: { string }, saved: any): State
		local today = dateMod.today()
		local cfg: NotebookConfig = configMod.load(today)
		activeConfig = cfg

		local dirOk, dirErr = noteMod.ensure_dir(cfg.journal_dir)
		if not dirOk then
			tern.log.warn("notebook: failed to ensure journal dir:", tostring(dirErr))
		end

		local mode: PanelMode = "edit"
		local metric: MetricMode = "non_cache"
		local calendarCollapsed = false
		local splitBasis = DEFAULT_SPLIT_BASIS

		if type(saved) == "table" then
			if saved.mode == "preview" or saved.mode == "edit" then
				mode = saved.mode
			end
			if saved.metric == "total" or saved.metric == "non_cache" then
				metric = saved.metric
			end
			if type(saved.calendarCollapsed) == "boolean" then
				calendarCollapsed = saved.calendarCollapsed
			end
			if type(saved.splitBasis) == "number" then
				splitBasis = clamp_split_basis(saved.splitBasis)
			end
		end

		local todayNote = noteMod.ensure_today_note(cfg.journal_dir, today)
		local viewMonth = dateMod.year_month_of(today)
		local grid = dateMod.build_month_grid(viewMonth, today)
		local noteDatesInMonth = noteMod.scan_month_notes(cfg.journal_dir, viewMonth, visible_dates_set(grid))
		ensure_stickies_loaded(cfg.stickies_file)

		local state: State = {
			config = cfg,
			today = today,
			selectedDate = today,
			viewMonth = viewMonth,
			mode = mode,
			metric = metric,
			calendarCollapsed = calendarCollapsed,
			detailOpen = false,
			splitBasis = splitBasis,
			note = {
				date = todayNote.date,
				path = todayNote.path,
				exists = todayNote.exists,
				content = todayNote.content,
				revision = 1,
				dirty = false,
				status = if todayNote.exists then "saved" else "empty",
				statusText = if todayNote.exists then "已保存" else "未创建",
			},
			grid = grid,
			noteDatesInMonth = noteDatesInMonth,
			activeStickyId = nil,
			stickyRevision = 1,
			stickyStatus = "saved",
			stickyStatusText = "已保存",
		}

		instances[cx.pane] = { state = state, cx = cx }

		if not scanInFlight then
			trigger_usage_scan(cfg)
		end
		if refreshTimer == nil then
			ensure_timer(cfg.refresh_interval_sec)
		end

		return state
	end,

	save = function(state: State): any
		return {
			mode = state.mode,
			metric = state.metric,
			calendarCollapsed = state.calendarCollapsed,
			splitBasis = state.splitBasis,
		}
	end,

	title = function(state: State): string?
		return "Notebook · " .. state.selectedDate
	end,

	model = function(state: State, _cx: BlockCx): any
		local thresholds = if state.metric == "total"
			then state.config.thresholds.total
			else state.config.thresholds.non_cache

		local todayUsage = sharedUsage[state.today]
		local todayVal = metric_value(todayUsage, state.metric)

		local cellItems: { any } = {}
		for _, cell in ipairs(state.grid) do
			local usage = sharedUsage[cell.date]
			local val = metric_value(usage, state.metric)
			table.insert(cellItems, {
				date = cell.date,
				day = cell.day,
				inMonth = cell.inMonth,
				isToday = cell.isToday,
				isSelected = cell.date == state.selectedDate,
				hasNote = state.noteDatesInMonth[cell.date] == true,
				level = heatmap_level(val, thresholds),
			})
		end

		local selUsage = sharedUsage[state.selectedDate]
		local selInput = if selUsage ~= nil then (selUsage.input or 0) else 0
		local selCacheRead = if selUsage ~= nil then (selUsage.cache_read or 0) else 0
		local selOutput = if selUsage ~= nil then (selUsage.output or 0) else 0
		local selTotal = metric_value(selUsage, state.metric)

		local modelItems: { any } = {}
		if selUsage ~= nil and type(selUsage.models) == "table" then
			for modelName, mUsage in pairs(selUsage.models) do
				local rawTotal = metric_value(mUsage, state.metric)
				if rawTotal > 0 or (mUsage.input or 0) > 0 or (mUsage.cache_read or 0) > 0 or (mUsage.output or 0) > 0 then
					table.insert(modelItems, {
						name = modelName,
						totalText = format_tokens(rawTotal),
						rawTotal = rawTotal,
					})
				end
			end
			table.sort(modelItems, function(a, b)
				if a.rawTotal == b.rawTotal then
					return a.name < b.name
				end
				return a.rawTotal > b.rawTotal
			end)
		end

		local hasData = selUsage ~= nil and (selInput > 0 or selCacheRead > 0 or selOutput > 0 or #modelItems > 0)
		local viewMonthShort, viewYear = split_view_month(state.viewMonth)

		local stickyItems: { any } = {}
		local activeStickyModel: any = nil
		for _, s in ipairs(sharedStickies) do
			table.insert(stickyItems, {
				id = s.id,
				title = s.title,
				label = stickyMod.tab_label(s),
				previewLines = tern.json.array(stickyMod.preview_lines(s, 4)),
				color = s.color,
				tilt = s.tilt,
				lift = s.lift,
				updatedAt = s.updated_at,
			})
			if state.activeStickyId == s.id then
				activeStickyModel = {
					id = s.id,
					title = s.title,
					content = s.content,
					color = s.color,
					revision = state.stickyRevision,
					status = state.stickyStatus,
					statusText = state.stickyStatusText,
				}
			end
		end

		return {
			today = state.today,
			selectedDate = state.selectedDate,
			viewMonth = state.viewMonth,
			viewMonthShort = viewMonthShort,
			viewYear = viewYear,
			mode = state.mode,
			metric = state.metric,
			calendarCollapsed = state.calendarCollapsed,
			detailOpen = state.detailOpen,
			splitBasis = state.splitBasis,
			loadingUsage = sharedLoading,
			lastRefreshedAt = sharedLastRefreshed or "",
			todaySummaryText = format_tokens(todayVal),
			note = {
				date = state.note.date,
				exists = state.note.exists,
				content = state.note.content,
				revision = state.note.revision,
				status = state.note.status,
				statusText = state.note.statusText,
			},
			stickies = tern.json.array(stickyItems),
			activeSticky = activeStickyModel,
			cells = tern.json.array(cellItems),
			detail = {
				date = state.selectedDate,
				hasData = hasData,
				totalText = format_tokens(selTotal),
				inputText = format_tokens(selInput),
				cacheReadText = format_tokens(selCacheRead),
				outputText = format_tokens(selOutput),
				models = tern.json.array(modelItems),
			},
			nativeLeaves = if state.mode == "preview" then {
				preview = {
					kind = "markdown",
					text = preview_markdown_text(state.note.content),
				},
			} else nil,
		}
	end,

	event = function(state: State, ev: UiEvent, cx: BlockCx)
		local name = ev.ev

		if name == "edit_content" then
			local raw = ev.value
			if type(raw) ~= "string" or #raw < 11 or string.sub(raw, 11, 11) ~= "\n" then
				return
			end
			local incomingDate = string.sub(raw, 1, 10)
			local content = string.sub(raw, 12)
			if incomingDate ~= state.note.date or incomingDate ~= state.selectedDate then
				return
			end
			if not state.note.exists and content == "" then
				return
			end
			local ok, err = noteMod.write_note(state.config.journal_dir, state.note.date, content)
			if ok then
				state.note.content = content
				state.note.exists = true
				state.note.dirty = false
				state.note.status = "saved"
				state.note.statusText = "已保存"
				state.noteDatesInMonth[state.note.date] = true
			else
				state.note.status = "error"
				state.note.statusText = "保存失败"
				tern.log.warn("notebook: failed to save note:", tostring(err))
			end

		elseif name == "create_note" then
			local res = noteMod.create_from_template(state.config.journal_dir, state.selectedDate)
			state.note.date = res.date
			state.note.path = res.path
			state.note.exists = res.exists
			state.note.content = res.content
			state.note.revision = state.note.revision + 1
			state.note.dirty = false
			state.note.status = if res.exists then "saved" else "error"
			state.note.statusText = if res.exists then "已创建" else "创建失败"
			if res.exists then
				state.noteDatesInMonth[state.selectedDate] = true
			end
			state.mode = "edit"

		elseif name == "toggle_mode" then
			state.mode = if state.mode == "edit" then "preview" else "edit"

		elseif name == "select_date" then
			local target = ev.value
			if type(target) ~= "string" or not dateMod.is_valid_ymd(target) then
				return
			end
			if target == state.selectedDate then
				if state.detailOpen then
					state.detailOpen = false
				else
					reload_note_if_clean(state)
					state.activeStickyId = nil
					state.detailOpen = true
				end
				return
			end
			state.selectedDate = target
			state.activeStickyId = nil
			state.detailOpen = true
			local res = noteMod.read_note(state.config.journal_dir, target)
			state.note.date = res.date
			state.note.path = res.path
			state.note.exists = res.exists
			state.note.content = res.content
			state.note.revision = state.note.revision + 1
			state.note.dirty = false
			state.note.status = if res.exists then "saved" else "empty"
			state.note.statusText = if res.exists then "已加载" else "未创建"
			if res.exists then
				state.noteDatesInMonth[target] = true
			else
				state.noteDatesInMonth[target] = nil
			end
			local targetMonth = dateMod.year_month_of(target)
			if targetMonth ~= state.viewMonth then
				state.viewMonth = targetMonth
				refresh_month_grid_and_notes(state)
			end

		elseif name == "change_month" then
			local delta = tonumber(ev.value)
			if delta == nil or delta == 0 then
				return
			end
			local step = if delta > 0 then 1 else -1
			state.viewMonth = dateMod.shift_month(state.viewMonth, step)
			refresh_month_grid_and_notes(state)

		elseif name == "jump_today" then
			state.today = dateMod.today()
			state.selectedDate = state.today
			state.viewMonth = dateMod.year_month_of(state.today)
			local res = noteMod.ensure_today_note(state.config.journal_dir, state.today)
			state.note.date = res.date
			state.note.path = res.path
			state.note.exists = res.exists
			state.note.content = res.content
			state.note.revision = state.note.revision + 1
			state.note.dirty = false
			state.note.status = if res.exists then "saved" else "empty"
			state.note.statusText = if res.exists then "已保存" else "未创建"
			refresh_month_grid_and_notes(state)
			state.detailOpen = false

		elseif name == "focus_panel" then
			reload_note_if_clean(state)
			reload_stickies_if_clean(state)

		elseif name == "create_sticky" then
			local created = stickyMod.new_sticky(sharedStickies, now_stamp())
			table.insert(sharedStickies, created)
			local ok, err = stickyMod.write_stickies(state.config.stickies_file, sharedStickies)
			state.activeStickyId = created.id
			state.detailOpen = false
			state.stickyRevision = state.stickyRevision + 1
			if ok then
				state.stickyStatus = "saved"
				state.stickyStatusText = "已创建"
			else
				state.stickyStatus = "error"
				state.stickyStatusText = "保存失败"
				tern.log.warn("notebook: failed to save new sticky:", tostring(err))
			end
			render_other_instances(cx.pane, nil)

		elseif name == "open_sticky" then
			local targetId = ev.value
			if type(targetId) ~= "string" or #targetId == 0 then
				return
			end
			if state.activeStickyId == nil then
				if reload_stickies_if_clean(state) then
					render_other_instances(cx.pane, nil)
				end
			end
			local idx = find_sticky_index(targetId)
			if idx == nil then
				return
			end
			state.activeStickyId = targetId
			state.detailOpen = false
			state.stickyRevision = state.stickyRevision + 1
			state.stickyStatus = "saved"
			state.stickyStatusText = "已保存"

		elseif name == "close_sticky" then
			state.activeStickyId = nil

		elseif name == "save_sticky_title" or name == "save_sticky_body" then
			local raw = ev.value
			if type(raw) ~= "string" then
				return
			end
			local nl = string.find(raw, "\n", 1, true)
			if nl == nil or nl <= 1 then
				return
			end
			local targetId = string.sub(raw, 1, nl - 1)
			local val = string.sub(raw, nl + 1)
			local idx = find_sticky_index(targetId)
			if idx == nil then
				return
			end
			local item = sharedStickies[idx]
			if name == "save_sticky_title" then
				item.title = val
			else
				item.content = val
			end
			item.updated_at = now_stamp()
			local ok_w, err_w = stickyMod.write_stickies(state.config.stickies_file, sharedStickies)
			if ok_w then
				state.stickyStatus = "saved"
				state.stickyStatusText = "已保存"
			else
				state.stickyStatus = "error"
				state.stickyStatusText = "保存失败"
				tern.log.warn("notebook: failed to save sticky:", tostring(err_w))
			end
			render_other_instances(cx.pane, targetId)

		elseif name == "reroll_sticky_color" then
			local targetId = ev.value
			if type(targetId) ~= "string" or #targetId == 0 then
				return
			end
			local idx = find_sticky_index(targetId)
			if idx == nil then
				return
			end
			local item = sharedStickies[idx]
			item.color = stickyMod.reroll_color(item.color)
			item.updated_at = now_stamp()
			local ok_w, err_w = stickyMod.write_stickies(state.config.stickies_file, sharedStickies)
			if ok_w then
				state.stickyStatus = "saved"
				state.stickyStatusText = "已换色"
			else
				state.stickyStatus = "error"
				state.stickyStatusText = "保存失败"
				tern.log.warn("notebook: failed to save recolored sticky:", tostring(err_w))
			end
			render_other_instances(cx.pane, nil)

		elseif name == "delete_sticky" then
			local targetId = ev.value
			if type(targetId) ~= "string" or #targetId == 0 then
				return
			end
			local idx = find_sticky_index(targetId)
			if idx == nil then
				return
			end
			table.remove(sharedStickies, idx)
			local ok_w, err_w = stickyMod.write_stickies(state.config.stickies_file, sharedStickies)
			if not ok_w then
				tern.log.warn("notebook: failed to persist sticky deletion:", tostring(err_w))
			end
			if state.activeStickyId == targetId then
				state.activeStickyId = nil
			end
			for paneId, inst in pairs(instances) do
				if paneId ~= cx.pane then
					if inst.state.activeStickyId == targetId then
						inst.state.activeStickyId = nil
					end
					inst.cx:render()
				end
			end

		elseif name == "toggle_metric" then
			state.metric = if state.metric == "non_cache" then "total" else "non_cache"

		elseif name == "close_detail" then
			state.detailOpen = false

		elseif name == "toggle_calendar" then
			state.calendarCollapsed = not state.calendarCollapsed
			if state.calendarCollapsed then
				state.detailOpen = false
			end

		elseif name == "resize_split" then
			local basis = tonumber(ev.value)
			if basis ~= nil then
				state.splitBasis = clamp_split_basis(basis)
			end

		elseif name == "refresh_usage" then
			local refreshedCfg: NotebookConfig = configMod.load(state.today)
			activeConfig = refreshedCfg
			for _, inst in pairs(instances) do
				inst.state.config = refreshedCfg
			end
			ensure_stickies_loaded(refreshedCfg.stickies_file)
			trigger_usage_scan(refreshedCfg)
			ensure_timer(refreshedCfg.refresh_interval_sec)
		end
	end,

	unmount = function(_state: State, cx: BlockCx)
		instances[cx.pane] = nil
		if not has_any_instance() then
			cancel_timer()
		end
	end,
}

tern.block.define("panel", def)

tern.on("message", function(ev: HostMessage, _cx: EffectCx): any
	if type(ev.data) == "table" and ev.data.type == "focus_pane" and type(ev.data.pane) == "number" then
		local inst = instances[ev.data.pane]
		if inst ~= nil then
			local changedNote = reload_note_if_clean(inst.state)
			local changedStickies = reload_stickies_if_clean(inst.state)
			if changedNote or changedStickies then
				inst.cx:render()
			end
		end
		return { ok = true }
	end
	return nil
end)

tern.on("unload", function(_cx: EffectCx)
	cancel_timer()
	sharedStickiesLoaded = false
	sharedStickiesPath = ""
	for k in pairs(instances) do
		instances[k] = nil
	end
end)
