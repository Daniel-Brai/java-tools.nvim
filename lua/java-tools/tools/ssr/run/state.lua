---@mod java-tools.tools.ssr.run.state the last search

---@class java-tools.ssr.Job
---@field name string
---@field rules { pattern: java-tools.ssr.Pattern, replace?: string }[]
---@field scope string file, package, module or project
---@field sources? 'main'|'test'|'all'
---@field filter? fun(m: table): boolean
---@field post? fun(text: string, info: table): string
---@field origin string Path the search started from.
---@field root string
---@field replace_now? boolean Open the replace preview when the search ends.

---@class java-tools.ssr.Result
---@field path string
---@field rule integer
---@field match java-tools.ssr.Match
---@field ctx java-tools.ssr.Ctx
---@field row integer 0-based
---@field col integer
---@field text string The matched code.
---@field replacement? string
---@field excluded? boolean

---@class java-tools.ssr.Last
---@field job java-tools.ssr.Job
---@field results java-tools.ssr.Result[]
---@field files table<string, java-tools.ssr.Ctx>
---@field ms number
---@field count integer Files with a match.
---@field scanned integer Files read.

local M = {}

---The last search, for the results panel and replace.
---@type java-tools.ssr.Last|nil
M.last = nil

return M
