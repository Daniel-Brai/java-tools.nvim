---@mod java-tools.tools.run.actions run actions
---
---@brief [[
---The `:Java run ...` actions.
---@brief ]]

local async = require('java-tools.core.async')
local configs = require('java-tools.tools.run.configs')
local jdtls = require('java-tools.core.jdtls')
local util = require('java-tools.core.util')

local M = {}

local imported = {} ---@type table<string, boolean>

---Root of the current project, importing IntelliJ configs on first use.
---@return string
local function root()
  local client = jdtls.client()
  local r = client and client.root_dir or jdtls.root(vim.api.nvim_buf_get_name(0))

  if not imported[r] then
    imported[r] = true
    local n = configs.import(r)

    if n > 0 then
      util.notify(('Imported %d IntelliJ run configuration%s'):format(n, n == 1 and '' or 's'))
    end
  end

  return r
end

---@return string[]
function M.names()
  return vim.tbl_map(function(c)
    return c.name
  end, configs.load(root()).configs)
end

---Main classes from jdtls, or nil when jdtls is not up. Must run inside async.run.
---@return { mainClass: string, projectName: string }[]
local function mains()
  local client = jdtls.client()

  if not client then
    return {}
  end

  local err, res = async.command(client, 'vscode.java.resolveMainClass', {}, jdtls.client_buf(client))

  return (not err and res) or {}
end

---Whether a main class is a Spring Boot app.
---@param main string
---@param r string
local function is_boot(main, r)
  local project = require('java-tools.core.project').get(r)
  return project.uses.spring_boot and main:match('Application$') ~= nil
end

---A config for a main class.
---@param m { mainClass: string, projectName: string }
---@param r string
---@return java-tools.run.Config
local function from_main(m, r)
  return {
    name = m.mainClass:match('([^.]+)$'),
    type = is_boot(m.mainClass, r) and 'spring-boot' or 'application',
    main = m.mainClass,
    project = m.projectName,
    build_before = true,
  }
end

---Picks a config or main class. Must run inside async.run.
---@param prompt string
---@param name? string
---@return java-tools.run.Config|nil
local function pick(prompt, name)
  local r = root()
  local data = configs.load(r)

  if name and name ~= '' then
    local c = configs.get(r, name)

    if not c then
      util.warn('No run configuration ' .. name)
    end

    return c
  end

  local items = {}
  local have = {}

  -- The last one first, so <CR> reruns it.
  local list = vim.deepcopy(data.configs)
  table.sort(list, function(a, b)
    if a.name == data.last then
      return true
    elseif b.name == data.last then
      return false
    end

    return a.name < b.name
  end)

  for _, c in ipairs(list) do
    have[c.main or ''] = true
    table.insert(items, { label = c.name, kind = c.type, cfg = c })
  end

  for _, m in ipairs(mains()) do
    if not have[m.mainClass] then
      table.insert(items, { label = m.mainClass, kind = 'main class', cfg = from_main(m, r), new = true })
    end
  end

  if #items == 0 then
    util.warn('No run configuration or main class found. jdtls may still be importing.')
    return nil
  end

  local item = require('java-tools.core.ui').pick_one(items, prompt, function(i)
    return ('%-36s %s'):format(i.label, i.kind)
  end, true)

  if not item then
    return nil
  end

  if item.new then
    configs.put(r, item.cfg)
  end

  return item.cfg
end

function M.run(args)
  async.run(function()
    local cfg = pick('Run', args[1])

    if cfg then
      require('java-tools.tools.run.process').start(cfg, root())
    end
  end)
end

function M.debug(args)
  async.run(function()
    local cfg = pick('Debug', args[1])

    if cfg then
      require('java-tools.tools.run.process').start(cfg, root(), { debug = true })
    end
  end)
end

function M.last()
  local r = root()
  local data = configs.load(r)
  local cfg = data.last and configs.get(r, data.last)

  if not cfg then
    M.run {}
    return
  end

  async.run(function()
    require('java-tools.tools.run.process').start(cfg, r)
  end)
end

function M.stop()
  local process = require('java-tools.tools.run.process')
  local running = vim.tbl_filter(function(a)
    return a.status == 'running' or a.status == 'starting'
  end, process.list())

  if #running == 0 then
    util.notify('Nothing is running')
    return
  end

  async.run(function()
    local items = vim.list_extend({ { name = 'All', all = true } }, running)

    if #running == 1 then
      items = running
    end

    local app = require('java-tools.core.ui').pick_one(items, 'Stop', function(a)
      return a.all and 'All apps' or ('%s (pid %s)'):format(a.name, a.pid or '?')
    end, true)

    if app and app.all then
      process.stop_all()
    elseif app then
      process.stop(app)
    end
  end)
end

function M.restart()
  local process = require('java-tools.tools.run.process')
  local apps = process.list()
  local app = apps[#apps]

  if not app then
    M.last()
    return
  end

  async.run(function()
    process.start(app.cfg, app.root)
  end)
end

---Opens a config in an editable buffer. `:w` saves it.
---@param cfg java-tools.run.Config
---@param r string
local function edit(cfg, r)
  local old = cfg.name
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = 'acwrite'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].filetype = 'yaml'
  pcall(vim.api.nvim_buf_set_name, buf, 'java-tools://run-config/' .. cfg.name)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, configs.to_lines(cfg))
  vim.bo[buf].modified = false

  vim.api.nvim_create_autocmd('BufWriteCmd', {
    buffer = buf,
    callback = function()
      local new = configs.from_lines(vim.api.nvim_buf_get_lines(buf, 0, -1, false))

      if not new.name or new.name == '' then
        util.error('A run configuration needs a name')
        return
      end

      new.type = new.type or 'application'
      configs.put(r, new, old)
      old = new.name
      vim.bo[buf].modified = false
      util.notify('Saved run configuration ' .. new.name)
    end,
  })

  vim.cmd('botright split')
  vim.api.nvim_win_set_buf(0, buf)
  vim.api.nvim_win_set_height(0, math.min(32, #configs.to_lines(cfg) + 2))
  vim.keymap.set('n', 'q', '<cmd>close<cr>', { buffer = buf, nowait = true })
  vim.fn.search('^main:', 'w')
end

function M.edit(args)
  async.run(function()
    local cfg = pick('Edit', args[1])

    if cfg then
      vim.schedule(function()
        edit(cfg, root())
      end)
    end
  end)
end

function M.new()
  async.run(function()
    local r = root()
    local list = mains()
    local m = require('java-tools.core.ui').pick_one(list, 'Main class', function(x)
      return x.mainClass
    end)

    local cfg = m and from_main(m, r) or { name = 'New configuration', type = 'application', build_before = true }
    local base = cfg.name
    local n = 1

    while configs.get(r, cfg.name) do
      n = n + 1
      cfg.name = base .. ' ' .. n
    end

    configs.put(r, cfg)
    vim.schedule(function()
      edit(cfg, r)
    end)
  end)
end

function M.delete(args)
  async.run(function()
    local cfg = pick('Delete', args[1])

    if cfg and require('java-tools.core.ui').confirm('Delete ' .. cfg.name .. '?') then
      configs.remove(root(), cfg.name)
      util.notify('Deleted ' .. cfg.name)
    end
  end)
end

function M.import()
  local r = root()
  local n = configs.import(r)
  util.notify(n > 0 and ('Imported %d IntelliJ run configuration(s)'):format(n) or 'No new IntelliJ run configurations')
end

function M.apps()
  require('java-tools.tools.run.panel').toggle()
end

function M.log()
  local process = require('java-tools.tools.run.process')
  local apps = process.list()

  if #apps == 0 then
    util.notify('No app has run yet')
    return
  end

  process.show(apps[#apps])
end

return M
