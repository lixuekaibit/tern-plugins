--!strict

local BLOCK_KIND = "notebook.panel"

local function rightmost_leaf(node: TabTree): number?
	if node.pane ~= nil then
		return node.pane
	end
	if node.split == "right" and node[2] ~= nil then
		return rightmost_leaf(node[2])
	end
	if node[2] ~= nil then
		return rightmost_leaf(node[2])
	end
	if node[1] ~= nil then
		return rightmost_leaf(node[1])
	end
	return nil
end

local function toggle_panel(cx: WindowCx)
	local focused = cx.session:focused()
	local tab: number? = if focused ~= nil then cx.session:tab_of(focused) else nil
	if tab == nil then
		local tabs = cx.session:tabs()
		if #tabs > 0 then
			tab = tabs[1].id
		end
	end

	if tab ~= nil then
		local panes = cx.session:panes()
		for _, p in ipairs(panes) do
			if p.tab == tab and (p.block == BLOCK_KIND or (p.kind == "plugin" and p.block == BLOCK_KIND)) then
				cx.layout:close(p.pane)
				return
			end
		end
	end

	local rightmost: number? = nil
	if tab ~= nil then
		local layout = cx.session:layout(tab)
		if layout ~= nil and layout.root ~= nil then
			rightmost = rightmost_leaf(layout.root)
		end
	end

	local target: number? = rightmost or focused
	local paneId = cx:new_block(BLOCK_KIND, {}, "beside", {
		target = target,
		dir = "right",
		ratio = 0.2,
		focus = true,
	})
	if paneId == nil then
		cx:toast("error", "Notebook panel unavailable", "Host service is not loaded.")
	end
end

tern.command({
	id = "toggle",
	title = "Toggle Notebook Panel",
	description = "Open or close the right-side Obsidian notebook panel",
	icon = "book",
	keys = { "cmd+shift+j" },
	run = toggle_panel,
})

tern.on("focus", function(ev: FocusEvent, cx: WindowCx)
	local info = cx.session:pane(ev.pane)
	if info ~= nil and info.block == BLOCK_KIND then
		cx.hosts:send(nil, { type = "focus_pane", pane = ev.pane }):next(function(_res, _err, _cx) end)
	end
end)
