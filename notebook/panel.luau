--!strict
-- Restricted PaneUI client for Tern notebook plugin.
-- Pure view logic: no I/O, no clocks, no process APIs.

type CellModel = {
	date: string,
	day: number,
	inMonth: boolean,
	isToday: boolean,
	isSelected: boolean,
	hasNote: boolean,
	level: number,
}

type ModelBreakdownItem = {
	name: string,
	totalText: string,
	rawTotal: number,
}

type SelectedDetailModel = {
	date: string,
	hasData: boolean,
	totalText: string,
	inputText: string,
	cacheReadText: string,
	outputText: string,
	models: { ModelBreakdownItem },
}

type NoteModel = {
	date: string,
	exists: boolean,
	content: string,
	revision: number,
	status: "saved" | "dirty" | "empty" | "error",
	statusText: string,
}

type PanelModel = {
	today: string,
	selectedDate: string,
	viewMonth: string,
	viewMonthShort: string?,
	viewYear: string?,
	mode: "edit" | "preview",
	metric: "non_cache" | "total",
	calendarCollapsed: boolean,
	detailOpen: boolean?,
	splitBasis: number,
	loadingUsage: boolean,
	lastRefreshedAt: string,
	todaySummaryText: string,
	note: NoteModel,
	cells: { CellModel },
	detail: SelectedDetailModel,
	nativeLeaves: any?,
}

local WEEKDAYS = { "MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN" }
local MONTH_SHORT = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }

local CALENDAR_SVG = '<svg viewBox="0 0 16 16" width="13" height="13" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="3" width="12" height="11" rx="2"/><line x1="2" y1="6.5" x2="14" y2="6.5"/><line x1="5.5" y1="1.5" x2="5.5" y2="4"/><line x1="10.5" y1="1.5" x2="10.5" y2="4"/></svg>'

local prevModel: PanelModel? = nil
local calDockMode: ("expanded" | "collapsed")? = nil
local drawerMounted = false
local editorMounted = false
local previewMounted = false
local createBtnMounted = false
local noteViewMode: ("edit" | "preview")? = nil
local lastRevision: number? = nil
local currentNoteDate = ""
local hasFocus = false

local cellDates: { [number]: string } = {}
local cellCount = 0
local prevCellState: { [number]: { day: string, classes: string, level: string } } = {}

local modelRowCount = 0
local emptyRowMounted = false
local prevModelRowState: { [number]: { name: string, total: string } } = {}

local prevTexts: { [string]: string } = {}
local prevClasses: { [string]: string } = {}
local prevAttrs: { [string]: string } = {}

local function clearKeyCache(key: string)
	prevTexts[key] = nil
	prevClasses[key] = nil
	local prefix = key .. "\0"
	local toClear: { string } = {}
	for k in pairs(prevAttrs) do
		if string.sub(k, 1, #prefix) == prefix then
			table.insert(toClear, k)
		end
	end
	for _, k in ipairs(toClear) do
		prevAttrs[k] = nil
	end
end

local function clearKeysCache(keys: { string })
	for _, k in ipairs(keys) do
		clearKeyCache(k)
	end
end

local function resetAllCaches()
	prevTexts = {}
	prevClasses = {}
	prevAttrs = {}
	cellDates = {}
	cellCount = 0
	prevCellState = {}
	modelRowCount = 0
	emptyRowMounted = false
	prevModelRowState = {}
	calDockMode = nil
	drawerMounted = false
	editorMounted = false
	previewMounted = false
	createBtnMounted = false
	noteViewMode = nil
	lastRevision = nil
end

local function resetDrawerCache()
	clearKeysCache({
		"detail_drawer",
		"detail_head",
		"detail_head_left",
		"detail_head_right",
		"detail_date",
		"btn_drawer_metric",
		"detail_total",
		"btn_close_detail",
		"detail_metrics",
		"metric_input_box",
		"metric_input_lbl",
		"metric_input_val",
		"metric_cache_box",
		"metric_cache_lbl",
		"metric_cache_val",
		"metric_output_box",
		"metric_output_lbl",
		"metric_output_val",
		"detail_models",
		"model_empty",
	})
	modelRowCount = 0
	emptyRowMounted = false
	prevModelRowState = {}
	drawerMounted = false
end

local function resetExpandedCalCache()
	local keys = {
		"cal_expanded",
		"cal_util",
		"btn_collapse",
		"cal_util_icon",
		"cal_util_right",
		"btn_metric",
		"btn_refresh",
		"cal_body",
		"cal_header",
		"cal_title",
		"cal_month_short",
		"cal_year",
		"cal_nav",
		"btn_prev_month",
		"btn_today",
		"btn_next_month",
		"cal_weekdays",
		"cal_grid",
	}
	for i = 1, 7 do
		table.insert(keys, "wk_" .. tostring(i))
	end
	clearKeysCache(keys)
	cellDates = {}
	cellCount = 0
	prevCellState = {}
end

local function resetCollapsedBarCache()
	clearKeysCache({
		"cal_collapsed_bar",
		"collapsed_left",
		"collapsed_icon",
		"collapsed_label",
		"collapsed_summary",
		"btn_expand",
	})
end

local function setText(ui: PaneUI, key: string, value: string)
	if prevTexts[key] ~= value then
		prevTexts[key] = value
		ui.text(key, value)
	end
end

local function setClasses(ui: PaneUI, key: string, value: string)
	if prevClasses[key] ~= value then
		prevClasses[key] = value
		ui.classes(key, value)
	end
end

local function setAttr(ui: PaneUI, key: string, name: string, value: string)
	local cacheKey = key .. "\0" .. name
	if prevAttrs[cacheKey] ~= value then
		prevAttrs[cacheKey] = value
		ui.attr(key, name, value)
	end
end

local function metricLabel(metric: string): string
	if metric == "total" then
		return "含缓存"
	end
	return "非缓存"
end

local function statusDotClass(status: string): string
	if status == "saved" then
		return "nb-dot nb-dot-saved"
	elseif status == "dirty" then
		return "nb-dot nb-dot-dirty"
	elseif status == "error" then
		return "nb-dot nb-dot-error"
	end
	return "nb-dot nb-dot-empty"
end

local function statusTextClass(status: string): string
	if status == "dirty" then
		return "nb-note-status nb-status-dirty"
	elseif status == "error" then
		return "nb-note-status nb-status-error"
	end
	return "nb-note-status"
end

local function editorPlaceholder(exists: boolean): string
	if exists then
		return "写点什么… 停止输入 500ms 自动保存"
	end
	return "该日期暂无笔记，直接输入或点击「新建」创建"
end

local function resolveMonthYear(model: PanelModel): (string, string)
	local ms = model.viewMonthShort
	local yr = model.viewYear
	if ms and ms ~= "" and yr and yr ~= "" then
		return ms, yr
	end
	local yStr, mStr = string.match(model.viewMonth or "", "^(%d%d%d%d)%-(%d%d)$")
	local mNum = tonumber(mStr or "")
	if yStr and mNum and mNum >= 1 and mNum <= 12 then
		return MONTH_SHORT[mNum], yStr
	end
	return model.viewMonth or "", ""
end

local function buildNotePane(ui: PaneUI)
	ui.el("note_pane", "root", "div")
	setClasses(ui, "note_pane", "nb-note-pane")

	ui.el("note_header", "note_pane", "div")
	setClasses(ui, "note_header", "nb-note-header")

	ui.el("note_header_left", "note_header", "div")
	setClasses(ui, "note_header_left", "nb-header-left")

	ui.el("note_dot", "note_header_left", "span")
	ui.el("note_date", "note_header_left", "span")
	setClasses(ui, "note_date", "nb-note-date")
	ui.el("note_status", "note_header_left", "span")

	ui.el("note_header_right", "note_header", "div")
	setClasses(ui, "note_header_right", "nb-header-right")

	ui.el("btn_mode", "note_header_right", "button")
	setClasses(ui, "btn_mode", "nb-ghost-btn nb-btn-mode")
	ui.bind("btn_mode", "click")

	ui.el("note_body", "note_pane", "div")
	setClasses(ui, "note_body", "nb-note-body")
end

local function buildDetailDrawer(ui: PaneUI)
	ui.el("detail_drawer", "note_pane", "div")
	setClasses(ui, "detail_drawer", "nb-detail-drawer")
	ui.motion("detail_drawer", { flip = 240, bounce = 0.12, exit = 160 })

	ui.el("detail_head", "detail_drawer", "div")
	setClasses(ui, "detail_head", "nb-detail-head")

	ui.el("detail_head_left", "detail_head", "div")
	setClasses(ui, "detail_head_left", "nb-detail-head-left")

	ui.el("detail_date", "detail_head_left", "span")
	setClasses(ui, "detail_date", "nb-detail-date")

	ui.el("btn_drawer_metric", "detail_head_left", "button")
	setClasses(ui, "btn_drawer_metric", "nb-drawer-metric")
	ui.bind("btn_drawer_metric", "click")

	ui.el("detail_head_right", "detail_head", "div")
	setClasses(ui, "detail_head_right", "nb-detail-head-right")

	ui.el("detail_total", "detail_head_right", "span")
	setClasses(ui, "detail_total", "nb-detail-total")

	ui.el("btn_close_detail", "detail_head_right", "button")
	setClasses(ui, "btn_close_detail", "nb-btn-close")
	setText(ui, "btn_close_detail", "×")
	ui.bind("btn_close_detail", "click")

	ui.el("detail_metrics", "detail_drawer", "div")
	setClasses(ui, "detail_metrics", "nb-detail-metrics")

	ui.el("metric_input_box", "detail_metrics", "div")
	setClasses(ui, "metric_input_box", "nb-metric-box")
	ui.el("metric_input_lbl", "metric_input_box", "span")
	setClasses(ui, "metric_input_lbl", "nb-metric-lbl")
	setText(ui, "metric_input_lbl", "输入")
	ui.el("metric_input_val", "metric_input_box", "span")
	setClasses(ui, "metric_input_val", "nb-metric-val")

	ui.el("metric_cache_box", "detail_metrics", "div")
	setClasses(ui, "metric_cache_box", "nb-metric-box nb-metric-sep")
	ui.el("metric_cache_lbl", "metric_cache_box", "span")
	setClasses(ui, "metric_cache_lbl", "nb-metric-lbl")
	setText(ui, "metric_cache_lbl", "缓存读取")
	ui.el("metric_cache_val", "metric_cache_box", "span")
	setClasses(ui, "metric_cache_val", "nb-metric-val")

	ui.el("metric_output_box", "detail_metrics", "div")
	setClasses(ui, "metric_output_box", "nb-metric-box nb-metric-sep")
	ui.el("metric_output_lbl", "metric_output_box", "span")
	setClasses(ui, "metric_output_lbl", "nb-metric-lbl")
	setText(ui, "metric_output_lbl", "输出")
	ui.el("metric_output_val", "metric_output_box", "span")
	setClasses(ui, "metric_output_val", "nb-metric-val")

	ui.el("detail_models", "detail_drawer", "div")
	setClasses(ui, "detail_models", "nb-detail-models")

	drawerMounted = true
end

local function buildExpandedCalendar(ui: PaneUI)
	ui.el("cal_expanded", "cal_dock", "div")
	setClasses(ui, "cal_expanded", "nb-cal-expanded")

	-- Subtle top utility strip
	ui.el("cal_util", "cal_expanded", "div")
	setClasses(ui, "cal_util", "nb-cal-util")

	ui.el("btn_collapse", "cal_util", "button")
	setClasses(ui, "btn_collapse", "nb-cal-toggle")
	ui.bind("btn_collapse", "click")

	ui.el("cal_util_icon", "btn_collapse", "span")
	setClasses(ui, "cal_util_icon", "nb-icon-svg")
	ui.svg("cal_util_icon", CALENDAR_SVG)

	ui.el("cal_util_right", "cal_util", "div")
	setClasses(ui, "cal_util_right", "nb-cal-util-right")

	ui.el("btn_metric", "cal_util_right", "button")
	setClasses(ui, "btn_metric", "nb-btn-metric")
	ui.bind("btn_metric", "click")

	ui.el("btn_refresh", "cal_util_right", "button")
	setClasses(ui, "btn_refresh", "nb-btn-refresh")
	setText(ui, "btn_refresh", "↻")
	ui.bind("btn_refresh", "click")

	-- Calendar body
	ui.el("cal_body", "cal_expanded", "div")
	setClasses(ui, "cal_body", "nb-cal-body")

	-- Obsidian-inspired month header
	ui.el("cal_header", "cal_body", "div")
	setClasses(ui, "cal_header", "nb-cal-header")

	ui.el("cal_title", "cal_header", "div")
	setClasses(ui, "cal_title", "nb-cal-title")

	ui.el("cal_month_short", "cal_title", "span")
	setClasses(ui, "cal_month_short", "nb-cal-month-short")

	ui.el("cal_year", "cal_title", "span")
	setClasses(ui, "cal_year", "nb-cal-year")

	ui.el("cal_nav", "cal_header", "div")
	setClasses(ui, "cal_nav", "nb-cal-nav")

	ui.el("btn_prev_month", "cal_nav", "button")
	setClasses(ui, "btn_prev_month", "nb-nav-arrow")
	setText(ui, "btn_prev_month", "‹")
	ui.bind("btn_prev_month", "click")

	ui.el("btn_today", "cal_nav", "button")
	setClasses(ui, "btn_today", "nb-btn-today")
	setText(ui, "btn_today", "TODAY")
	ui.bind("btn_today", "click")

	ui.el("btn_next_month", "cal_nav", "button")
	setClasses(ui, "btn_next_month", "nb-nav-arrow")
	setText(ui, "btn_next_month", "›")
	ui.bind("btn_next_month", "click")

	-- Weekday strip (Monday first)
	ui.el("cal_weekdays", "cal_body", "div")
	setClasses(ui, "cal_weekdays", "nb-weekdays")
	for i, label in ipairs(WEEKDAYS) do
		local k = "wk_" .. tostring(i)
		ui.el(k, "cal_weekdays", "span")
		setClasses(ui, k, "nb-weekday")
		setText(ui, k, label)
	end

	-- 7-column heatmap day grid
	ui.el("cal_grid", "cal_body", "div")
	setClasses(ui, "cal_grid", "nb-grid")
end

local function buildCollapsedBar(ui: PaneUI)
	ui.el("cal_collapsed_bar", "cal_dock", "div")
	setClasses(ui, "cal_collapsed_bar", "nb-collapsed-bar")

	ui.el("collapsed_left", "cal_collapsed_bar", "div")
	setClasses(ui, "collapsed_left", "nb-collapsed-left")

	ui.el("collapsed_icon", "collapsed_left", "span")
	setClasses(ui, "collapsed_icon", "nb-icon-svg nb-collapsed-icon")
	ui.svg("collapsed_icon", CALENDAR_SVG)

	ui.el("collapsed_label", "collapsed_left", "span")
	setClasses(ui, "collapsed_label", "nb-collapsed-label")
	setText(ui, "collapsed_label", "TODAY")

	ui.el("collapsed_summary", "collapsed_left", "span")
	setClasses(ui, "collapsed_summary", "nb-collapsed-summary")

	ui.el("btn_expand", "cal_collapsed_bar", "button")
	setClasses(ui, "btn_expand", "nb-btn-expand")
	setText(ui, "btn_expand", "展开")
	ui.bind("btn_expand", "click")
end

local function syncNoteSection(ui: PaneUI, model: PanelModel)
	currentNoteDate = model.note.date or model.selectedDate

	local status = model.note.status or "empty"
	setClasses(ui, "note_dot", statusDotClass(status))
	setText(ui, "note_date", model.selectedDate)
	setClasses(ui, "note_status", statusTextClass(status))
	setText(ui, "note_status", model.note.statusText or "")

	local wantCreate = not model.note.exists
	if wantCreate and not createBtnMounted then
		ui.el("btn_create", "note_header_right", "button")
		ui.insert("btn_create", "note_header_right", "btn_mode")
		setClasses(ui, "btn_create", "nb-btn-accent")
		setText(ui, "btn_create", "新建")
		ui.bind("btn_create", "click")
		createBtnMounted = true
	elseif (not wantCreate) and createBtnMounted then
		ui.remove("btn_create")
		clearKeyCache("btn_create")
		createBtnMounted = false
	end

	setText(ui, "btn_mode", if model.mode == "edit" then "预览" else "源码")

	if model.mode == "edit" then
		if previewMounted then
			ui.remove("md_preview")
			clearKeyCache("md_preview")
			previewMounted = false
		end

		local freshlyMounted = false
		if not editorMounted then
			ui.el("editor", "note_body", "textarea")
			setClasses(ui, "editor", "nb-editor")
			setAttr(ui, "editor", "spellcheck", "false")
			ui.debounce("editor", 500)
			ui.bind("editor", "input")
			editorMounted = true
			freshlyMounted = true
		end

		setAttr(ui, "editor", "placeholder", editorPlaceholder(model.note.exists))

		-- Never overwrite textarea while user is typing unless revision changed or freshly mounted.
		if freshlyMounted or lastRevision ~= model.note.revision then
			ui.field("editor", model.note.content or "")
			lastRevision = model.note.revision
		end
	else
		if editorMounted then
			ui.remove("editor")
			clearKeyCache("editor")
			editorMounted = false
			lastRevision = nil
		end

		local freshlyMounted = false
		if not previewMounted then
			ui.el("md_preview", "note_body", "div")
			setClasses(ui, "md_preview", "nb-md-preview")
			previewMounted = true
			freshlyMounted = true
		end

		if freshlyMounted or noteViewMode ~= "preview" or lastRevision ~= model.note.revision then
			ui.embed("md_preview", "native", "preview")
			lastRevision = model.note.revision
		end
	end

	noteViewMode = model.mode
end

local function syncDetailDrawer(ui: PaneUI, model: PanelModel)
	local wantOpen = model.detailOpen == true
	if not wantOpen then
		if drawerMounted then
			ui.remove("detail_drawer")
			resetDrawerCache()
		end
		return
	end

	if not drawerMounted then
		buildDetailDrawer(ui)
	end

	local detail = model.detail
	setText(ui, "detail_date", detail.date or model.selectedDate)
	setText(ui, "btn_drawer_metric", metricLabel(model.metric))
	setText(ui, "detail_total", detail.totalText or "0")
	setText(ui, "metric_input_val", detail.inputText or "0")
	setText(ui, "metric_cache_val", detail.cacheReadText or "0")
	setText(ui, "metric_output_val", detail.outputText or "0")

	local models = detail.models or {}
	local hasModels = detail.hasData and (#models > 0)

	if hasModels then
		if emptyRowMounted then
			ui.remove("model_empty")
			clearKeyCache("model_empty")
			emptyRowMounted = false
		end

		local mc = #models
		for i = 1, mc do
			local item = models[i]
			local rowKey = "model_row_" .. tostring(i)
			local nameKey = "model_name_" .. tostring(i)
			local valKey = "model_val_" .. tostring(i)

			if i > modelRowCount then
				ui.el(rowKey, "detail_models", "div")
				ui.classes(rowKey, "nb-model-row")

				ui.el(nameKey, rowKey, "span")
				ui.classes(nameKey, "nb-model-name")

				ui.el(valKey, rowKey, "span")
				ui.classes(valKey, "nb-model-val")
			end

			local prevRow = prevModelRowState[i]
			if not prevRow then
				ui.text(nameKey, item.name)
				ui.text(valKey, item.totalText)
				prevModelRowState[i] = { name = item.name, total = item.totalText }
			else
				if prevRow.name ~= item.name then
					prevRow.name = item.name
					ui.text(nameKey, item.name)
				end
				if prevRow.total ~= item.totalText then
					prevRow.total = item.totalText
					ui.text(valKey, item.totalText)
				end
			end
		end

		if mc < modelRowCount then
			for i = mc + 1, modelRowCount do
				ui.remove("model_row_" .. tostring(i))
				prevModelRowState[i] = nil
			end
		end
		modelRowCount = mc
	else
		for i = 1, modelRowCount do
			ui.remove("model_row_" .. tostring(i))
			prevModelRowState[i] = nil
		end
		modelRowCount = 0

		if not emptyRowMounted then
			ui.el("model_empty", "detail_models", "div")
			ui.classes("model_empty", "nb-model-empty")
			ui.text("model_empty", "当日暂无消耗记录")
			emptyRowMounted = true
		end
	end
end

local function buildCellClasses(cell: CellModel): string
	local parts = { "nb-day" }
	if not cell.inMonth then
		table.insert(parts, "is-outside")
	end
	if cell.isToday then
		table.insert(parts, "is-today")
	end
	if cell.isSelected then
		table.insert(parts, "is-selected")
	end
	if cell.hasNote then
		table.insert(parts, "has-note")
	end
	return table.concat(parts, " ")
end

local function syncCalendarDock(ui: PaneUI, model: PanelModel)
	local wantMode: "expanded" | "collapsed" = if model.calendarCollapsed then "collapsed" else "expanded"
	if calDockMode ~= wantMode then
		if calDockMode == "expanded" then
			ui.remove("cal_expanded")
			resetExpandedCalCache()
		elseif calDockMode == "collapsed" then
			ui.remove("cal_collapsed_bar")
			resetCollapsedBarCache()
		end

		calDockMode = wantMode
		if wantMode == "collapsed" then
			buildCollapsedBar(ui)
		else
			buildExpandedCalendar(ui)
		end
	end

	if wantMode == "collapsed" then
		setText(ui, "collapsed_summary", model.todaySummaryText or "0")
		return
	end

	local monthShort, yearStr = resolveMonthYear(model)
	setText(ui, "cal_month_short", monthShort)
	setText(ui, "cal_year", yearStr)
	setText(ui, "btn_metric", metricLabel(model.metric))

	local refreshCls = if model.loadingUsage then "nb-btn-refresh is-loading" else "nb-btn-refresh"
	setClasses(ui, "btn_refresh", refreshCls)

	local cells = model.cells or {}
	local n = #cells

	for i = 1, n do
		local cell = cells[i]
		local key = "day_" .. tostring(i)
		local numKey = "day_num_" .. tostring(i)
		local dotKey = "day_dot_" .. tostring(i)

		if i > cellCount then
			ui.el(key, "cal_grid", "button")
			ui.bind(key, "click")

			ui.el(numKey, key, "span")
			ui.classes(numKey, "nb-day-num")

			ui.el(dotKey, key, "span")
			ui.classes(dotKey, "nb-day-dot")
		end

		cellDates[i] = cell.date

		local dayStr = tostring(cell.day)
		local cls = buildCellClasses(cell)
		local lvl = tostring(cell.level or 0)
		local prev = prevCellState[i]

		if not prev then
			ui.classes(key, cls)
			ui.attr(key, "data-level", lvl)
			ui.text(numKey, dayStr)
			prevCellState[i] = { day = dayStr, classes = cls, level = lvl }
		else
			if prev.classes ~= cls then
				prev.classes = cls
				ui.classes(key, cls)
			end
			if prev.level ~= lvl then
				prev.level = lvl
				ui.attr(key, "data-level", lvl)
			end
			if prev.day ~= dayStr then
				prev.day = dayStr
				ui.text(numKey, dayStr)
			end
		end
	end

	if n < cellCount then
		for i = n + 1, cellCount do
			ui.remove("day_" .. tostring(i))
			cellDates[i] = nil
			prevCellState[i] = nil
		end
	end
	cellCount = n
end

local function applyModel(ui: PaneUI, model: PanelModel)
	syncNoteSection(ui, model)
	syncDetailDrawer(ui, model)
	syncCalendarDock(ui, model)
	prevModel = model
end

local function mount(ui: PaneUI, model: PanelModel)
	prevModel = nil
	hasFocus = false
	resetAllCaches()

	ui.el("root", "", "div")
	ui.classes("root", "nb-root")
	ui.bind("root", "focusin")
	ui.bind("root", "focusout")
	ui.shortcut("root", "escape", "close_detail")

	buildNotePane(ui)

	ui.el("cal_dock", "root", "div")
	ui.classes("cal_dock", "nb-cal-dock")

	applyModel(ui, model)
end

local function update(ui: PaneUI, model: PanelModel)
	applyModel(ui, model)
end

local function on_event(ui: PaneUI, ev: PaneEvent)
	if ev.key == "root" then
		if ev.ev == "focusin" then
			if not hasFocus then
				hasFocus = true
				ui.send("root", "focus_panel", "")
			end
		elseif ev.ev == "focusout" then
			hasFocus = false
		elseif ev.ev == "shortcut" and ev.value == "close_detail" then
			if prevModel and prevModel.detailOpen then
				ui.send("root", "close_detail", "")
			end
		end
		return
	end

	if ev.key == "editor" and ev.ev == "input" then
		ui.send("editor", "edit_content", currentNoteDate .. "\n" .. (ev.value or ""))
		return
	end

	if ev.ev ~= "click" then
		return
	end

	if ev.key == "btn_create" then
		ui.send("btn_create", "create_note", "")
	elseif ev.key == "btn_mode" then
		ui.send("btn_mode", "toggle_mode", "")
	elseif ev.key == "btn_prev_month" then
		ui.send("btn_prev_month", "change_month", "-1")
	elseif ev.key == "btn_next_month" then
		ui.send("btn_next_month", "change_month", "1")
	elseif ev.key == "btn_today" then
		ui.send("btn_today", "jump_today", "")
	elseif ev.key == "btn_metric" or ev.key == "btn_drawer_metric" then
		ui.send("btn_metric", "toggle_metric", "")
	elseif ev.key == "btn_refresh" then
		ui.send("btn_refresh", "refresh_usage", "")
	elseif ev.key == "btn_collapse" or ev.key == "btn_expand" then
		ui.send("btn_collapse", "toggle_calendar", "")
	elseif ev.key == "btn_close_detail" then
		ui.send("btn_close_detail", "close_detail", "")
	else
		local idxStr = string.match(ev.key, "^day_(%d+)$")
		if idxStr then
			local idx = tonumber(idxStr)
			if idx then
				local date = cellDates[idx]
				if date and date ~= "" then
					ui.send("cal_grid", "select_date", date)
				end
			end
		end
	end
end

local function unmount(_ui: PaneUI)
	prevModel = nil
	hasFocus = false
	resetAllCaches()
end

return {
	mount = mount,
	update = update,
	event = on_event,
	unmount = unmount,
}
