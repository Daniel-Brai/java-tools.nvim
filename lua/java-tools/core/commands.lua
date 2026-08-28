---@mod java-tools.commands the :Java command, <Plug> maps and keys
---
---@brief [[
---`:Java` with no argument opens a picker of every action of every tool.
---`:Java {tool} {action} {args}` runs one, like `:Java test nearest` or
---`:Java maven add spring-boot-starter-web`.
---
---Core actions sit at the top level: `:Java install`, `:Java restart`, ...
---
---Each action also has a <Plug> mapping, `<Plug>(java-{tool}-{action})`, and tools
---bind keys to theirs under `keymaps.prefix` (`<leader>j` by default) in Java
---buffers. Press the prefix with which-key to see them, or `:Java keys`.
---@brief ]]

local config = require('java-tools.config.internal')
local tools = require('java-tools.core.tools')
local util = require('java-tools.core.util')

local M = {}

---Actions that belong to no tool.
---@type table<string, java-tools.Action>
M.core = {
  install = {
    desc = 'Install missing servers, or the named ones',
    impl = function(args)
      local install = require('java-tools.core.install')

      if args[1] == 'update' then
        install.update(vim.list_slice(args, 2))
        return
      end

      local missing = #args > 0 and args or install.missing()

      if #missing == 0 then
        util.notify('Everything is installed:\n' .. table.concat(install.status(), '\n'))
        return
      end

      install.ensure(missing, function(errors)
        if vim.tbl_isempty(errors) then
          util.notify('Installed ' .. table.concat(missing, ', ') .. '. Starting jdtls.')
          require('java-tools.core.jdtls').restart()
        end
      end)
    end,
    complete = function()
      local names = { 'update' }

      for _, c in ipairs(require('java-tools.core.install').components) do
        table.insert(names, c.name)
      end

      return names
    end,
  },
  restart = {
    desc = 'Restart jdtls',
    impl = function()
      require('java-tools.core.jdtls').restart()
    end,
  },
  clean = {
    desc = 'Wipe the jdtls workspace of this project and restart. Fixes most broken imports.',
    impl = function()
      require('java-tools.core.jdtls').restart(true)
    end,
  },
  stop = {
    desc = 'Stop jdtls',
    impl = function()
      require('java-tools.core.jdtls').stop()
    end,
  },
  log = {
    desc = 'Open the jdtls log of this project',
    impl = function()
      local jdtls = require('java-tools.core.jdtls')
      local root = jdtls.root(vim.api.nvim_buf_get_name(0))
      local log = vim.fs.joinpath(jdtls.workspace(root), '.metadata', '.log')

      if util.exists(log) then
        vim.cmd('botright split ' .. vim.fn.fnameescape(log))
        vim.cmd('normal! G')
      else
        util.warn('No log yet at ' .. log)
      end
    end,
  },
  progress = {
    desc = 'Full text of recent jdtls progress, with the URLs and paths',
    impl = function()
      local log = require('java-tools.core.jdtls').progress_log
      util.scratch('java-tools://progress', #log > 0 and log or { 'No progress yet' })
      vim.cmd('normal! G')
    end,
  },
  info = {
    desc = 'Servers, versions, JDKs and tools in use',
    impl = function()
      local lines = { '# java-tools', '', '## Servers' }
      vim.list_extend(lines, require('java-tools.core.install').status())
      table.insert(lines, '')
      table.insert(lines, '## JDKs')

      for _, jdk in ipairs(require('java-tools.core.runtimes').find()) do
        table.insert(lines, ('%-4d %-12s %s'):format(jdk.major, jdk.version, jdk.path))
      end

      table.insert(lines, '')
      table.insert(lines, '## Running')

      for _, c in ipairs(vim.lsp.get_clients()) do
        if c.name == 'jdtls' or c.name == 'spring-boot' or c.name == 'java-tools' then
          table.insert(lines, ('%-12s %s'):format(c.name, c.root_dir or ''))
        end
      end

      table.insert(lines, '')
      table.insert(lines, '## Tools')

      for _, name in ipairs(tools.names()) do
        local tool = tools.get(name)
        table.insert(lines, ('%-12s %s %s'):format(name, tool and 'on ' or 'off', tool and tool.desc or ''))
      end

      util.scratch('java-tools://info', lines, { filetype = 'markdown' })
    end,
  },
  keys = {
    desc = 'List the keys java-tools set',
    impl = function()
      local lines = {}

      for _, k in ipairs(M.key_list()) do
        table.insert(lines, ('%-14s %-28s %s'):format(k.lhs, k.id, k.desc))
      end

      util.scratch('java-tools://keys', lines)
    end,
  },
}

---Every action as `{ id, tool, name, action }`, core first.
---@return { id: string, tool: string|nil, name: string, action: java-tools.Action }[]
function M.actions()
  local list = {}

  for name, action in pairs(M.core) do
    table.insert(list, { id = name, name = name, action = action })
  end

  for _, tool in ipairs(tools.all()) do
    for name, action in pairs(tool.actions or {}) do
      table.insert(list, { id = tool.name .. ' ' .. name, tool = tool.name, name = name, action = action })
    end
  end

  table.sort(list, function(a, b)
    return a.id < b.id
  end)

  return list
end

---@param tool string|nil
---@param name string
---@return java-tools.Action|nil
function M.find(tool, name)
  if not tool then
    return M.core[name]
  end

  local t = tools.get(tool)

  return t and t.actions and t.actions[name]
end

---@param action java-tools.Action
---@param args string[]
---@param opts? table
local function call(action, args, opts)
  opts = opts or { range = 0 }
  local ok, err = xpcall(action.impl, debug.traceback, args, opts)

  if not ok then
    util.error(tostring(err))
  end
end

---Opens the picker of every action.
function M.pick()
  local list = M.actions()
  local width = 0

  for _, a in ipairs(list) do
    width = math.max(width, #a.id)
  end

  vim.ui.select(list, {
    prompt = 'Java',
    format_item = function(a)
      return a.id .. string.rep(' ', width - #a.id + 2) .. a.action.desc
    end,
  }, function(a)
    if a then
      call(a.action, {})
    end
  end)
end

---Runs `:Java ...`.
---@param opts vim.api.keyset.create_user_command.command_args
function M.run(opts)
  local args = opts.fargs

  if #args == 0 then
    M.pick()
    return
  end

  local opt = { range = opts.range, line1 = opts.line1, line2 = opts.line2, bang = opts.bang }
  local core = M.core[args[1]]

  if core then
    call(core, vim.list_slice(args, 2), opt)
    return
  end

  local tool = tools.get(args[1])

  if not tool then
    util.error('Unknown subcommand or tool: ' .. args[1])
    return
  end

  if not args[2] then
    local names = vim.tbl_keys(tool.actions or {})
    table.sort(names)

    vim.ui.select(names, {
      prompt = tool.name,
      format_item = function(n)
        return n .. '  ' .. tool.actions[n].desc
      end,
    }, function(n)
      if n then
        call(tool.actions[n], {}, opt)
      end
    end)

    return
  end

  local action = (tool.actions or {})[args[2]]

  if not action then
    util.error(('Tool %s has no action %s'):format(tool.name, args[2]))
    return
  end

  call(action, vim.list_slice(args, 3), opt)
end

---Completion for `:Java`.
---@param arg_lead string
---@param cmdline string
---@return string[]
function M.complete(arg_lead, cmdline)
  local words = vim.split(cmdline:gsub('^%S+%s*', ''), '%s+', { trimempty = false })
  local n = #words

  local function filter(list)
    return vim.tbl_filter(function(s)
      return vim.startswith(s, arg_lead)
    end, list)
  end

  if n <= 1 then
    local names = vim.tbl_keys(M.core)

    for _, tool in ipairs(tools.all()) do
      if tool.actions and next(tool.actions) then
        table.insert(names, tool.name)
      end
    end

    table.sort(names)

    return filter(names)
  end

  local core = M.core[words[1]]

  if core then
    return core.complete and filter(core.complete(arg_lead, vim.list_slice(words, 2))) or {}
  end

  local tool = tools.get(words[1])

  if not tool or not tool.actions then
    return {}
  end

  if n == 2 then
    local names = vim.tbl_keys(tool.actions)
    table.sort(names)
    return filter(names)
  end

  local action = tool.actions[words[2]]

  if action and action.complete then
    local ok, res = pcall(action.complete, arg_lead, vim.list_slice(words, 3))
    return ok and filter(res or {}) or {}
  end

  return {}
end

---@param tool string|nil
---@param name string
---@return string
local function plug(tool, name)
  return ('<Plug>(java-%s%s)'):format(tool and (tool .. '-') or '', name)
end

---Defines a <Plug> mapping for every action.
function M.define_plugs()
  for _, a in ipairs(M.actions()) do
    local action = a.action

    vim.keymap.set({ 'n', 'x' }, plug(a.tool, a.name), function()
      local mode = vim.api.nvim_get_mode().mode
      local opts = { range = 0 }

      if mode:match('^[vV\22]') then
        local l1, l2 = vim.fn.line('v'), vim.fn.line('.')
        opts = { range = 2, line1 = math.min(l1, l2), line2 = math.max(l1, l2) }
      end

      call(action, {}, opts)
    end, { desc = 'Java: ' .. action.desc })
  end
end

---Keys every tool asks for, with overrides from the config applied.
---@return { lhs: string, id: string, desc: string, rhs: string, mode: string|string[], ft: string[] }[]
function M.key_list()
  local keymaps = config.keymaps

  if not keymaps then
    return {}
  end

  local prefix = keymaps.prefix or '<leader>j'
  local list = {}

  for _, tool in ipairs(tools.all()) do
    for _, key in ipairs(tool.keys or {}) do
      local action = tool.actions and tool.actions[key[2]]

      if action then
        local id = tool.name .. '.' .. key[2]
        local lhs = keymaps[id]

        if lhs ~= false then
          table.insert(list, {
            lhs = lhs or (prefix .. key[1]),
            id = id,
            desc = action.desc,
            rhs = plug(tool.name, key[2]),
            mode = key.mode or 'n',
            ft = key.ft or action.ft or { 'java' },
          })
        end
      end
    end
  end

  table.sort(list, function(a, b)
    return a.lhs < b.lhs
  end)

  return list
end

---Names of the key groups, by the first key after the prefix. which-key shows them.
M.GROUPS = {
  A = 'Security',
  b = 'Spring Boot',
  d = 'Debug',
  D = 'Docker',
  E = 'Entity designer',
  f = 'Format',
  g = 'Generate',
  h = 'Thymeleaf',
  i = 'Imports',
  k = 'JDK',
  l = 'Lombok',
  L = 'Logging',
  m = 'Maven/Gradle',
  n = 'New project',
  o = 'OpenAPI',
  p = 'JPA',
  q = 'Database',
  r = 'Refactor',
  s = 'Search',
  S = 'Structural search',
  t = 'Test',
  w = 'Flyway',
  W = 'Liquibase',
  x = 'Run and apps',
}

local groups_added = false

local function add_groups()
  if groups_added or not config.keymaps then
    return
  end

  groups_added = true
  local ok, wk = pcall(require, 'which-key')

  if not ok or not wk.add then
    return
  end

  local prefix = config.keymaps.prefix or '<leader>j'
  local spec = { { prefix, group = 'Java' } }

  for key, name in pairs(M.GROUPS) do
    table.insert(spec, { prefix .. key, group = name })
  end

  pcall(wk.add, spec)
end

---Sets the buffer keys that apply to `buf`'s filetype.
---@param buf integer
function M.set_keys(buf)
  add_groups()
  local ft = vim.bo[buf].filetype

  for _, k in ipairs(M.key_list()) do
    if vim.list_contains(k.ft, ft) or vim.list_contains(k.ft, '*') then
      vim.keymap.set(k.mode, k.lhs, k.rhs, { buffer = buf, remap = true, desc = 'Java: ' .. k.desc })
    end
  end
end

---Filetypes that get keys from some tool.
---@return string[]
function M.key_filetypes()
  local fts = {}

  for _, k in ipairs(M.key_list()) do
    for _, ft in ipairs(k.ft) do
      fts[ft] = true
    end
  end

  return vim.tbl_keys(fts)
end

return M
