-- Rewrites the tool sections of doc/java-tools.txt from the tool registry, so the help
-- file always lists what each tool's description, actions and keys say. It loads the
-- plugin itself, so it runs on Neovim's Lua, through nlua. From the repository root:
--   make docs

vim.opt.rtp:prepend(vim.fn.getcwd())

local DOC = 'doc/java-tools.txt'
local RULE = string.rep('-', 78)
local START = '*java-tools.tools*'
local STOP = '*java-tools.statusline*'

local function heading(title, tag)
  return title .. string.rep(' ', math.max(1, 78 - #title - #tag)) .. tag
end

---Help lines for one tool.
local function section(tool, prefixed)
  local title = (tool.parent and (tool.parent .. ' ' .. tool.name) or tool.name):upper()
  local out = { RULE, heading(title, '*java-tools.' .. tool.name .. '*'), '', tool.desc or '', '' }

  local keys = {}

  for _, k in ipairs(tool.keys or {}) do
    keys[k[2]] = keys[k[2]] or k[1]
  end

  local names = vim.tbl_keys(tool.actions or {})
  table.sort(names)

  for _, name in ipairs(names) do
    table.insert(out, ('  %-22s %-5s %s'):format(name, keys[name] or '', tool.actions[name].desc or ''))
  end

  if #names > 0 then
    table.insert(out, '')
  end

  if tool.help then
    vim.list_extend(out, tool.help)
    table.insert(out, '')
  end

  prefixed[#prefixed + 1] = tool.name

  return out
end

local lines = vim.fn.readfile(DOC)
local first, last

for i, line in ipairs(lines) do
  if not first and line:find(START, 1, true) then
    -- Keep the introduction of the section, up to the first tool.
    first = i

    while lines[first + 1] and lines[first + 1] ~= RULE do
      first = first + 1
    end
  elseif first and line:find(STOP, 1, true) then
    last = i - 2
    break
  end
end

assert(first and last, 'could not find the tool sections in ' .. DOC)

local tools = require('java-tools.core.tools')
local body, done = {}, {}

-- Top-level tools by name, each followed by the tools grouped under it.
for _, name in ipairs(tools.names()) do
  local tool = tools.get(name)

  if tool and not tool.parent then
    vim.list_extend(body, section(tool, done))

    for _, child in ipairs(tool.tools or {}) do
      local sub = tools.get(child)

      if sub then
        vim.list_extend(body, section(sub, done))
      end
    end
  end
end

local out = vim.list_slice(lines, 1, first)
vim.list_extend(out, body)
vim.list_extend(out, vim.list_slice(lines, last + 1))
vim.fn.writefile(out, DOC)

print(('%s: %d tools'):format(DOC, #done))
