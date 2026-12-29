--!strict

local agycli = require("./providers/agycli")
local external = require("./providers/external")

export type ModelUsage = {
	input: number,
	cache_read: number,
	output: number,
}

export type DailyUsage = {
	input: number,
	cache_read: number,
	output: number,
	models: { [string]: ModelUsage },
}

export type UsageByDate = { [string]: DailyUsage }

local M = {}

local function to_nonneg_number(value: any): number
	if type(value) == "number" and value == value and value > 0 then
		return value
	end
	return 0
end

local function is_valid_date(date_str: any): boolean
	return type(date_str) == "string" and string.match(date_str, "^%d%d%d%d%-%d%d%-%d%d$") ~= nil
end

function M.merge_days(target: UsageByDate, source: UsageByDate?, start_date: string)
	if type(source) ~= "table" then
		return
	end

	for date_key, entry in pairs(source) do
		if is_valid_date(date_key) and (start_date == "" or date_key >= start_date) and type(entry) == "table" then
			local dst = target[date_key]
			if not dst then
				dst = {
					input = 0,
					cache_read = 0,
					output = 0,
					models = {},
				}
				target[date_key] = dst
			end

			dst.input += to_nonneg_number(entry.input)
			dst.cache_read += to_nonneg_number(entry.cache_read)
			dst.output += to_nonneg_number(entry.output)

			if type(entry.models) == "table" then
				for model_name, m in pairs(entry.models) do
					if type(model_name) == "string" and type(m) == "table" then
						local m_dst = dst.models[model_name]
						if not m_dst then
							m_dst = {
								input = 0,
								cache_read = 0,
								output = 0,
							}
							dst.models[model_name] = m_dst
						end
						m_dst.input += to_nonneg_number(m.input)
						m_dst.cache_read += to_nonneg_number(m.cache_read)
						m_dst.output += to_nonneg_number(m.output)
					end
				end
			end
		end
	end
end

function M.collect(config: any, tz: string, callback: (usageByDate: UsageByDate) -> ())
	local start_date = ""
	if type(config) == "table" and type(config.start_date) == "string" then
		start_date = config.start_date
	end

	local cache_file = tern.plugin.data .. "/agycli_scan_cache.json"
	local merged: UsageByDate = {}

	local external_list: { external.ExternalProvider } = {}
	if type(config) == "table" and type(config.providers) == "table" then
		for _, provider in ipairs(config.providers) do
			if
				type(provider) == "table"
				and provider.enabled ~= false
				and type(provider.command) == "table"
				and #provider.command > 0
			then
				table.insert(external_list, provider)
			end
		end
	end

	local remaining = 1 + #external_list
	local finished = false

	local function on_done(days: UsageByDate?, _err: string?)
		if finished then
			return
		end
		if days then
			M.merge_days(merged, days, start_date)
		end
		remaining -= 1
		if remaining <= 0 then
			finished = true
			callback(merged)
		end
	end

	agycli.collect(start_date, cache_file, on_done)

	for _, provider in ipairs(external_list) do
		external.run_one(provider, start_date, tz, on_done)
	end
end

return M
