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

type StickyTabModel = {
	id: string,
	title: string,
	label: string,
	previewLines: { string },
	color: number,
	tilt: number,
	lift: number,
	updatedAt: string,
}

type ActiveStickyModel = {
	id: string,
	title: string,
	content: string,
	color: number,
	revision: number,
	status: "saved" | "dirty" | "error",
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
	stickies: { StickyTabModel }?,
	activeSticky: ActiveStickyModel?,
	cells: { CellModel },
	detail: SelectedDetailModel,
	nativeLeaves: any?,
}

local WEEKDAYS = { "MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN" }
local MONTH_SHORT = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }

local CALENDAR_SVG = '<svg viewBox="0 0 16 16" width="13" height="13" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="3" width="12" height="11" rx="2"/><line x1="2" y1="6.5" x2="14" y2="6.5"/><line x1="5.5" y1="1.5" x2="5.5" y2="4"/><line x1="10.5" y1="1.5" x2="10.5" y2="4"/></svg>'
local TRASH_SVG = '<svg viewBox="0 0 16 16" width="13" height="13" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"><path d="M2.5 4.5h11"/><path d="M6 4.5V3a1 1 0 0 1 1-1h2a1 1 0 0 1 1 1v1.5"/><path d="M4 4.5l.7 8.4a1.2 1.2 0 0 0 1.2 1.1h4.2a1.2 1.2 0 0 0 1.2-1.1l.7-8.4"/></svg>'

local STICKY_PAPER_W = 560
local STICKY_PAPER_H = 420
local STICKY_THUMB_W = 176
local STICKY_THUMB_H = 122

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

local stickyIds: { [number]: string } = {}
local stickyTabCount = 0
local stickyEmptyMounted = false
local stickyAddMounted = false
local prevStickyTabState: { [number]: { label: string, classes: string, color: string, tilt: string, lift: string } } = {}
local hoveredStickyIdx: number? = nil
local thumbMounted = false
local thumbAnchorIdx: number? = nil
local thumbLineCount = 0
local thumbEmptyMounted = false
local stickyModalMounted = false
local activeStickyId = ""
local lastOpenedStickyId = ""
local lastStickyRevision: number? = nil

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
	stickyIds = {}
	stickyTabCount = 0
	stickyEmptyMounted = false
	stickyAddMounted = false
	prevStickyTabState = {}
	hoveredStickyIdx = nil
	thumbMounted = false
	thumbAnchorIdx = nil
	thumbLineCount = 0
	thumbEmptyMounted = false
	stickyModalMounted = false
	activeStickyId = ""
	lastOpenedStickyId = ""
	lastStickyRevision = nil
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

local function resetThumbCache()
	local keys = {
		"sticky_preview",
		"sticky_thumb_canvas",
		"sticky_thumb_inner",
		"sticky_thumb_bar",
		"sticky_thumb_title",
		"sticky_thumb_lines",
		"sticky_thumb_empty",
	}
	for i = 1, thumbLineCount do
		table.insert(keys, "sticky_thumb_line_" .. tostring(i))
	end
	clearKeysCache(keys)
	thumbMounted = false
	thumbAnchorIdx = nil
	thumbLineCount = 0
	thumbEmptyMounted = false
end

local function resetStickyModalCache()
	clearKeysCache({
		"sticky_modal",
		"sticky_modal_shell",
		"sticky_modal_cap",
		"sticky_modal_cap_lbl",
		"sticky_paper",
		"sticky_paper_canvas",
		"sticky_paper_inner",
		"sticky_modal_head",
		"sticky_title_input",
		"sticky_modal_actions",
		"sticky_modal_status",
		"btn_sticky_reroll",
		"sticky_reroll_dot",
		"sticky_reroll_lbl",
		"btn_sticky_delete",
		"sticky_del_icon",
		"btn_sticky_close",
		"sticky_modal_body",
		"sticky_body_input",
	})
	stickyModalMounted = false
	activeStickyId = ""
	lastStickyRevision = nil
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

local function buildStickyDock(ui: PaneUI)
	ui.el("sticky_dock", "root", "div")
	setClasses(ui, "sticky_dock", "nb-sticky-dock")

	ui.el("sticky_rail", "sticky_dock", "div")
	setClasses(ui, "sticky_rail", "nb-sticky-rail")
	ui.bind("sticky_rail", "pointerleave")

	ui.el("btn_sticky_add", "sticky_dock", "button")
	setClasses(ui, "btn_sticky_add", "nb-sticky-add")
	setText(ui, "btn_sticky_add", "+")
	ui.bind("btn_sticky_add", "click")
	stickyAddMounted = true
end

local function buildStickyTabClasses(idx: number, isActive: boolean): string
	local parts = { "nb-sticky-tab" }
	if idx > 1 then
		table.insert(parts, "is-overlapped")
	end
	if isActive then
		table.insert(parts, "is-active")
	end
	if hoveredStickyIdx ~= nil then
		local diff = idx - hoveredStickyIdx
		if diff == 0 then
			table.insert(parts, "is-hovered")
		elseif diff == -1 then
			table.insert(parts, "is-wave-left")
		elseif diff == 1 then
			table.insert(parts, "is-wave-right")
		elseif diff == -2 then
			table.insert(parts, "is-wave-far-left")
		elseif diff == 2 then
			table.insert(parts, "is-wave-far-right")
		end
	end
	return table.concat(parts, " ")
end

local function refreshStickyWaveClasses(ui: PaneUI, model: PanelModel?)
	if model == nil then
		return
	end
	local items = model.stickies or {}
	local activeId = if model.activeSticky ~= nil then model.activeSticky.id else ""
	for i = 1, stickyTabCount do
		local item = items[i]
		if item ~= nil then
			local key = "sticky_tab_" .. tostring(i)
			local cls = buildStickyTabClasses(i, item.id == activeId)
			local prev = prevStickyTabState[i]
			if prev == nil then
				ui.classes(key, cls)
			elseif prev.classes ~= cls then
				prev.classes = cls
				ui.classes(key, cls)
			end
		end
	end
end

local function hideStickyThumb(ui: PaneUI)
	if thumbMounted then
		ui.remove("sticky_preview")
		resetThumbCache()
	end
end

local function syncStickyThumb(ui: PaneUI, model: PanelModel?)
	if model == nil or model.activeSticky ~= nil or hoveredStickyIdx == nil then
		hideStickyThumb(ui)
		return
	end
	local items = model.stickies or {}
	local item = items[hoveredStickyIdx]
	if item == nil then
		hideStickyThumb(ui)
		return
	end

	local targetKey = "sticky_tab_" .. tostring(hoveredStickyIdx)
	if not thumbMounted then
		ui.el("sticky_preview", "root", "div")
		setClasses(ui, "sticky_preview", "nb-sticky-thumb")
		ui.layer("sticky_preview", "tooltip", { trap = "none" })

		ui.el("sticky_thumb_canvas", "sticky_preview", "div")
		setClasses(ui, "sticky_thumb_canvas", "nb-sticky-thumb-canvas")
		ui.canvas("sticky_thumb_canvas", {
			{ "image", 0, 0, STICKY_THUMB_W, STICKY_THUMB_H, "paper_dot_grid", radius = 8 },
		})

		ui.el("sticky_thumb_inner", "sticky_preview", "div")
		setClasses(ui, "sticky_thumb_inner", "nb-sticky-thumb-inner")

		ui.el("sticky_thumb_bar", "sticky_thumb_inner", "div")
		setClasses(ui, "sticky_thumb_bar", "nb-sticky-thumb-bar")

		ui.el("sticky_thumb_title", "sticky_thumb_inner", "div")
		setClasses(ui, "sticky_thumb_title", "nb-sticky-thumb-title")

		ui.el("sticky_thumb_lines", "sticky_thumb_inner", "div")
		setClasses(ui, "sticky_thumb_lines", "nb-sticky-thumb-lines")

		thumbMounted = true
		thumbAnchorIdx = nil
	end

	if thumbAnchorIdx ~= hoveredStickyIdx then
		ui.anchor("sticky_preview", targetKey, {
			side = "above",
			gap = 10,
			margin = 8,
			sizing = "fit",
			dismiss = false,
		})
		thumbAnchorIdx = hoveredStickyIdx
	end

	setAttr(ui, "sticky_thumb_bar", "data-color", tostring(item.color or 0))
	setText(ui, "sticky_thumb_title", item.label or "便签")

	local lines = item.previewLines or {}
	local n = math.min(#lines, 4)
	if n > 0 then
		if thumbEmptyMounted then
			ui.remove("sticky_thumb_empty")
			clearKeyCache("sticky_thumb_empty")
			thumbEmptyMounted = false
		end
		for i = 1, n do
			local lk = "sticky_thumb_line_" .. tostring(i)
			if i > thumbLineCount then
				ui.el(lk, "sticky_thumb_lines", "div")
				setClasses(ui, lk, "nb-sticky-thumb-line")
			end
			setText(ui, lk, lines[i])
		end
		if n < thumbLineCount then
			for i = n + 1, thumbLineCount do
				local lk = "sticky_thumb_line_" .. tostring(i)
				ui.remove(lk)
				clearKeyCache(lk)
			end
		end
		thumbLineCount = n
	else
		for i = 1, thumbLineCount do
			local lk = "sticky_thumb_line_" .. tostring(i)
			ui.remove(lk)
			clearKeyCache(lk)
		end
		thumbLineCount = 0
		if not thumbEmptyMounted then
			ui.el("sticky_thumb_empty", "sticky_thumb_lines", "div")
			setClasses(ui, "sticky_thumb_empty", "nb-sticky-thumb-empty")
			setText(ui, "sticky_thumb_empty", "点击打开纸页记录…")
			thumbEmptyMounted = true
		end
	end
end

local function syncStickyDock(ui: PaneUI, model: PanelModel)
	local items = model.stickies or {}
	local n = #items
	local activeId = if model.activeSticky ~= nil then model.activeSticky.id else ""

	if hoveredStickyIdx ~= nil and (hoveredStickyIdx < 1 or hoveredStickyIdx > n) then
		hoveredStickyIdx = nil
	end

	if n == 0 then
		for i = 1, stickyTabCount do
			ui.remove("sticky_tab_" .. tostring(i))
			stickyIds[i] = nil
			prevStickyTabState[i] = nil
		end
		stickyTabCount = 0

		if not stickyEmptyMounted then
			ui.el("sticky_empty_btn", "sticky_rail", "button")
			setClasses(ui, "sticky_empty_btn", "nb-sticky-empty-btn")
			setText(ui, "sticky_empty_btn", "贴一张便签…")
			ui.bind("sticky_empty_btn", "click")
			stickyEmptyMounted = true
		end
	else
		if stickyEmptyMounted then
			ui.remove("sticky_empty_btn")
			clearKeyCache("sticky_empty_btn")
			stickyEmptyMounted = false
		end

		for i = 1, n do
			local item = items[i]
			local key = "sticky_tab_" .. tostring(i)
			local flagKey = "sticky_flag_" .. tostring(i)
			local lblKey = "sticky_tab_lbl_" .. tostring(i)

			if i > stickyTabCount then
				ui.el(key, "sticky_rail", "button")
				ui.motion(key, { flip = 210, bounce = 0.14, exit = 140 })
				ui.bind(key, "click")
				ui.bind(key, "pointerenter")
				ui.bind(key, "pointerleave")

				ui.el(flagKey, key, "span")
				ui.classes(flagKey, "nb-sticky-flag")

				ui.el(lblKey, flagKey, "span")
				ui.classes(lblKey, "nb-sticky-tab-lbl")
			end

			stickyIds[i] = item.id

			local cls = buildStickyTabClasses(i, item.id == activeId)
			local colorStr = tostring(item.color or 0)
			local tiltStr = tostring(item.tilt or 0)
			local liftStr = tostring(item.lift or 0)
			local labelStr = item.label or "便签"
			local prev = prevStickyTabState[i]

			if prev == nil then
				ui.classes(key, cls)
				ui.attr(flagKey, "data-color", colorStr)
				ui.attr(flagKey, "data-tilt", tiltStr)
				ui.attr(flagKey, "data-lift", liftStr)
				ui.text(lblKey, labelStr)
				prevStickyTabState[i] = {
					label = labelStr,
					classes = cls,
					color = colorStr,
					tilt = tiltStr,
					lift = liftStr,
				}
			else
				if prev.classes ~= cls then
					prev.classes = cls
					ui.classes(key, cls)
				end
				if prev.color ~= colorStr then
					prev.color = colorStr
					ui.attr(flagKey, "data-color", colorStr)
				end
				if prev.tilt ~= tiltStr then
					prev.tilt = tiltStr
					ui.attr(flagKey, "data-tilt", tiltStr)
				end
				if prev.lift ~= liftStr then
					prev.lift = liftStr
					ui.attr(flagKey, "data-lift", liftStr)
				end
				if prev.label ~= labelStr then
					prev.label = labelStr
					ui.text(lblKey, labelStr)
				end
			end
		end

		if n < stickyTabCount then
			for i = n + 1, stickyTabCount do
				ui.remove("sticky_tab_" .. tostring(i))
				stickyIds[i] = nil
				prevStickyTabState[i] = nil
			end
		end
		stickyTabCount = n
	end

	syncStickyThumb(ui, model)
end

local function buildStickyModal(ui: PaneUI)
	ui.el("sticky_modal", "root", "div")
	setClasses(ui, "sticky_modal", "nb-sticky-modal")
	ui.bind("sticky_modal", "dismiss")
	ui.bind("sticky_modal", "click")
	ui.shortcut("sticky_modal", "escape", "close_sticky")

	ui.el("sticky_modal_shell", "sticky_modal", "div")
	setClasses(ui, "sticky_modal_shell", "nb-sticky-modal-shell")

	ui.el("sticky_modal_cap", "sticky_modal_shell", "div")
	setClasses(ui, "sticky_modal_cap", "nb-sticky-modal-cap")
	ui.el("sticky_modal_cap_lbl", "sticky_modal_cap", "span")
	setClasses(ui, "sticky_modal_cap_lbl", "nb-sticky-modal-cap-lbl")
	setText(ui, "sticky_modal_cap_lbl", "便签")

	ui.el("sticky_paper", "sticky_modal_shell", "div")
	setClasses(ui, "sticky_paper", "nb-sticky-paper")

	ui.el("sticky_paper_canvas", "sticky_paper", "div")
	setClasses(ui, "sticky_paper_canvas", "nb-sticky-paper-canvas")
	ui.canvas("sticky_paper_canvas", {
		{ "image", 0, 0, STICKY_PAPER_W, STICKY_PAPER_H, "paper_dot_grid", radius = 12 },
	})

	ui.el("sticky_paper_inner", "sticky_paper", "div")
	setClasses(ui, "sticky_paper_inner", "nb-sticky-paper-inner")

	ui.el("sticky_modal_head", "sticky_paper_inner", "div")
	setClasses(ui, "sticky_modal_head", "nb-sticky-modal-head")

	ui.el("sticky_title_input", "sticky_modal_head", "input")
	setClasses(ui, "sticky_title_input", "nb-sticky-title-input")
	setAttr(ui, "sticky_title_input", "placeholder", "便签标题…")
	setAttr(ui, "sticky_title_input", "spellcheck", "false")
	ui.debounce("sticky_title_input", 400)
	ui.bind("sticky_title_input", "input")

	ui.el("sticky_modal_actions", "sticky_modal_head", "div")
	setClasses(ui, "sticky_modal_actions", "nb-sticky-modal-actions")

	ui.el("sticky_modal_status", "sticky_modal_actions", "span")
	setClasses(ui, "sticky_modal_status", "nb-sticky-modal-status")

	ui.el("btn_sticky_reroll", "sticky_modal_actions", "button")
	setClasses(ui, "btn_sticky_reroll", "nb-sticky-action-btn nb-sticky-reroll-btn")
	ui.bind("btn_sticky_reroll", "click")

	ui.el("sticky_reroll_dot", "btn_sticky_reroll", "span")
	setClasses(ui, "sticky_reroll_dot", "nb-sticky-reroll-dot")
	ui.el("sticky_reroll_lbl", "btn_sticky_reroll", "span")
	setText(ui, "sticky_reroll_lbl", "换色")

	ui.el("btn_sticky_delete", "sticky_modal_actions", "button")
	setClasses(ui, "btn_sticky_delete", "nb-sticky-action-btn nb-sticky-del-btn")
	ui.bind("btn_sticky_delete", "click")
	ui.el("sticky_del_icon", "btn_sticky_delete", "span")
	setClasses(ui, "sticky_del_icon", "nb-icon-svg")
	ui.svg("sticky_del_icon", TRASH_SVG)

	ui.el("btn_sticky_close", "sticky_modal_actions", "button")
	setClasses(ui, "btn_sticky_close", "nb-sticky-action-btn nb-sticky-close-btn")
	setText(ui, "btn_sticky_close", "×")
	ui.bind("btn_sticky_close", "click")

	ui.el("sticky_modal_body", "sticky_paper_inner", "div")
	setClasses(ui, "sticky_modal_body", "nb-sticky-modal-body")

	ui.el("sticky_body_input", "sticky_modal_body", "textarea")
	setClasses(ui, "sticky_body_input", "nb-sticky-body-input")
	setAttr(ui, "sticky_body_input", "placeholder", "在点阵手账纸上记录灵感、待办或备忘… 停止输入 500ms 自动保存")
	setAttr(ui, "sticky_body_input", "spellcheck", "false")
	ui.debounce("sticky_body_input", 500)
	ui.bind("sticky_body_input", "input")

	ui.layer("sticky_modal", "modal", { trap = "modal", focus = "sticky_body_input" })
	stickyModalMounted = true
end

local function syncStickyModal(ui: PaneUI, model: PanelModel)
	local active = model.activeSticky
	if active == nil then
		if stickyModalMounted then
			ui.remove("sticky_modal")
			resetStickyModalCache()
		end
		return
	end

	hoveredStickyIdx = nil
	hideStickyThumb(ui)

	local freshlyMounted = false
	if not stickyModalMounted then
		buildStickyModal(ui)
		freshlyMounted = true
	end

	activeStickyId = active.id
	lastOpenedStickyId = active.id
	local colorStr = tostring(active.color or 0)
	setAttr(ui, "sticky_modal_cap", "data-color", colorStr)
	setAttr(ui, "sticky_reroll_dot", "data-color", colorStr)
	setText(ui, "sticky_modal_status", active.statusText or "已保存")

	local statusCls = if active.status == "error"
		then "nb-sticky-modal-status nb-status-error"
		else "nb-sticky-modal-status"
	setClasses(ui, "sticky_modal_status", statusCls)

	if freshlyMounted or lastStickyRevision ~= active.revision then
		ui.field("sticky_title_input", active.title or "")
		ui.field("sticky_body_input", active.content or "")
		lastStickyRevision = active.revision
	end
end

local function applyModel(ui: PaneUI, model: PanelModel)
	syncNoteSection(ui, model)
	syncDetailDrawer(ui, model)
	syncStickyDock(ui, model)
	syncStickyModal(ui, model)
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
	buildStickyDock(ui)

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

	if ev.key == "sticky_modal" then
		if ev.ev == "dismiss"
			or (ev.ev == "shortcut" and ev.value == "close_sticky")
			or (ev.ev == "click" and ev.target == "sticky_modal")
		then
			ui.send("sticky_modal", "close_sticky", "")
		end
		return
	end

	if ev.key == "sticky_title_input" and ev.ev == "input" then
		local targetId = if activeStickyId ~= "" then activeStickyId else lastOpenedStickyId
		if targetId ~= "" then
			ui.send("sticky_title_input", "save_sticky_title", targetId .. "\n" .. (ev.value or ""))
		end
		return
	end

	if ev.key == "sticky_body_input" and ev.ev == "input" then
		local targetId = if activeStickyId ~= "" then activeStickyId else lastOpenedStickyId
		if targetId ~= "" then
			ui.send("sticky_body_input", "save_sticky_body", targetId .. "\n" .. (ev.value or ""))
		end
		return
	end

	if ev.key == "btn_sticky_delete" and ev.ev == "confirm" then
		if ev.value == "confirm" and activeStickyId ~= "" then
			ui.send("btn_sticky_delete", "delete_sticky", activeStickyId)
		end
		return
	end

	if ev.key == "sticky_rail" and ev.ev == "pointerleave" then
		if hoveredStickyIdx ~= nil then
			hoveredStickyIdx = nil
			refreshStickyWaveClasses(ui, prevModel)
			hideStickyThumb(ui)
		end
		return
	end

	local hoverTabStr = string.match(ev.key, "^sticky_tab_(%d+)$")
	if hoverTabStr ~= nil then
		local idx = tonumber(hoverTabStr)
		if idx ~= nil then
			if ev.ev == "pointerenter" then
				if hoveredStickyIdx ~= idx then
					hoveredStickyIdx = idx
					refreshStickyWaveClasses(ui, prevModel)
					syncStickyThumb(ui, prevModel)
				end
				return
			elseif ev.ev == "pointerleave" then
				if hoveredStickyIdx == idx then
					hoveredStickyIdx = nil
					refreshStickyWaveClasses(ui, prevModel)
					hideStickyThumb(ui)
				end
				return
			elseif ev.ev == "click" then
				local id = stickyIds[idx]
				if id ~= nil and id ~= "" then
					hoveredStickyIdx = nil
					refreshStickyWaveClasses(ui, prevModel)
					hideStickyThumb(ui)
					ui.send("sticky_rail", "open_sticky", id)
				end
				return
			end
		end
	end

	if ev.key == "editor" and ev.ev == "input" then
		ui.send("editor", "edit_content", currentNoteDate .. "\n" .. (ev.value or ""))
		return
	end

	if ev.ev ~= "click" then
		return
	end

	if ev.key == "btn_sticky_add" or ev.key == "sticky_empty_btn" then
		ui.send(ev.key, "create_sticky", "")
	elseif ev.key == "btn_sticky_close" then
		ui.send("btn_sticky_close", "close_sticky", "")
	elseif ev.key == "btn_sticky_reroll" then
		if activeStickyId ~= "" then
			ui.send("btn_sticky_reroll", "reroll_sticky_color", activeStickyId)
		end
	elseif ev.key == "btn_sticky_delete" then
		if activeStickyId ~= "" then
			ui.confirm("btn_sticky_delete", {
				title = "删除便签",
				message = "确定要永久删除这张便签吗？",
				confirm = "删除",
				cancel = "取消",
				destructive = true,
				default = "cancel",
			})
		end
	elseif ev.key == "btn_create" then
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
