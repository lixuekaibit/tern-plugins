--!strict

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

local function normalize_days(raw: any, start_date: string): (UsageByDate?, string?)
	if type(raw) ~= "table" then
		return nil, "invalid json root"
	end
	local raw_days = raw.days
	if type(raw_days) ~= "table" then
		return nil, "missing days object"
	end

	local days: UsageByDate = {}
	for date_key, entry in pairs(raw_days) do
		if is_valid_date(date_key) and (start_date == "" or date_key >= start_date) and type(entry) == "table" then
			local models: { [string]: ModelUsage } = {}
			if type(entry.models) == "table" then
				for model_name, m in pairs(entry.models) do
					if type(model_name) == "string" and type(m) == "table" then
						models[model_name] = {
							input = to_nonneg_number(m.input),
							cache_read = to_nonneg_number(m.cache_read),
							output = to_nonneg_number(m.output),
						}
					end
				end
			end
			days[date_key] = {
				input = to_nonneg_number(entry.input),
				cache_read = to_nonneg_number(entry.cache_read),
				output = to_nonneg_number(entry.output),
				models = models,
			}
		end
	end

	return days, nil
end

function M.collect(start_date: string, cache_file: string, callback: (days: UsageByDate?, err: string?) -> ())
	local script_path = tern.plugin.dir .. "/scripts/scan_agycli.py"
	local argv = {
		"python3",
		script_path,
		"--start-date",
		start_date,
		"--cache-file",
		cache_file,
	}

	local ok, spawn_err = pcall(function()
		tern.process.run(argv, { timeout_ms = 10000 }, function(res)
			if res.timed_out then
				local msg = "scan_agycli timed out"
				tern.log.warn("agycli provider failed", msg)
				callback(nil, msg)
				return
			end
			if res.status ~= 0 then
				local msg = "exit status " .. tostring(res.status)
				if type(res.stderr) == "string" and res.stderr ~= "" then
					msg = msg .. ": " .. res.stderr
				end
				tern.log.warn("agycli provider failed", msg)
				callback(nil, msg)
				return
			end

			local decoded_ok, decoded = pcall(tern.json.decode, res.stdout)
			if not decoded_ok then
				local msg = "json decode failed: " .. tostring(decoded)
				tern.log.warn("agycli provider failed", msg)
				callback(nil, msg)
				return
			end

			local days, norm_err = normalize_days(decoded, start_date)
			if not days then
				local msg = norm_err or "invalid payload"
				tern.log.warn("agycli provider failed", msg)
				callback(nil, msg)
				return
			end

			callback(days, nil)
		end)
	end)

	if not ok then
		local msg = "spawn failed: " .. tostring(spawn_err)
		tern.log.warn("agycli provider failed", msg)
		callback(nil, msg)
	end
end

return M
