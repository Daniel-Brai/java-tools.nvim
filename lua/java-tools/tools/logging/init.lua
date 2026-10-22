---@mod java-tools.tools.logging logging
---
---@brief [[
---Logging configuration for Spring Boot:
---
---  `:Java logging logback`   create logback-spring.xml (console, rolling file, per profile)
---  `:Java logging log4j2`    create log4j2-spring.xml instead
---  `:Java logging level`     set logging.level.<package> from a picker of your packages,
---                           in application.properties/yml and live on a running app
---
---In logback*.xml and log4j2*.xml, completion offers the elements that fit the open
---tag, appender, encoder, policy and filter classes, levels, logger names from your
---packages, and pattern conversion words (%d, %-5level, %logger{36}, %clr, ...).
---Hover explains a conversion word or class.
---@brief ]]

local util = require('java-tools.core.util')

local M = {
  desc = 'Logback and Log4j2 configs, log levels, and completion in logging XML',
}

---@return string root
local function root()
  return require('java-tools.core.jdtls').root(vim.api.nvim_buf_get_name(0))
end

---The base package of a project: the shortest package with a class in it.
---@param r string
---@return string|nil
local function base_package(r)
  local best

  for _, p in ipairs(require('java-tools.tools.logging.complete').packages(r)) do
    if p:find('.', 1, true) and (not best or #p < #best) then
      best = p
    end
  end

  return best
end

---@param kind 'logback'|'log4j2'
local function generate(kind)
  local r = root()
  local dirs = require('java-tools.core.project').source_dirs(r, 'resources')
  local dir = dirs[1] or vim.fs.joinpath(r, 'src', 'main', 'resources')
  local name = kind == 'logback' and 'logback-spring.xml' or 'log4j2-spring.xml'
  local path = vim.fs.joinpath(dir, name)

  if util.exists(path) then
    util.warn(name .. ' already exists')
    vim.cmd.edit(vim.fn.fnameescape(path))
    return
  end

  local templates = require('java-tools.tools.logging.templates')
  local app = vim.fs.basename(r)
  local text = kind == 'logback' and templates.logback(app, base_package(r)) or templates.log4j2(app, base_package(r))

  util.write_file(path, text)
  vim.cmd.edit(vim.fn.fnameescape(path))

  if kind == 'log4j2' then
    util.notify(
      'Created ' .. name .. '. Exclude spring-boot-starter-logging and add spring-boot-starter-log4j2 to use it.'
    )
  else
    util.notify('Created ' .. name)
  end
end

local LEVELS = { 'TRACE', 'DEBUG', 'INFO', 'WARN', 'ERROR', 'OFF' }

local function set_level(args)
  local r = root()
  local async = require('java-tools.core.async')

  async.run(function()
    local ui = require('java-tools.core.ui')
    local name = args[1]

    if not name then
      local list = vim.list_extend({ 'root' }, require('java-tools.tools.logging.complete').packages(r))
      vim.list_extend(list, {
        'org.springframework',
        'org.springframework.web',
        'org.springframework.security',
        'org.hibernate.SQL',
        'org.hibernate.orm.jdbc.bind',
      })
      name = ui.pick_one(list, 'Logger')
    end

    if not name then
      return
    end

    local level = args[2] and args[2]:upper() or ui.pick_one(LEVELS, 'Level of ' .. name)

    if not level then
      return
    end

    local path = require('java-tools.tools.logging.levels').write(r, name, level)

    if path then
      util.notify(('logging.level.%s=%s in %s'):format(name, level, vim.fs.basename(path)))
    end

    local port = require('java-tools.tools.spring.actuator.client').running_port()

    if port then
      require('java-tools.tools.spring.actuator.panel').set_level(port, name == 'root' and 'ROOT' or name, level)
    end
  end)
end

M.actions = {
  logback = {
    desc = 'Create logback-spring.xml',
    impl = function()
      generate('logback')
    end,
  },
  log4j2 = {
    desc = 'Create log4j2-spring.xml',
    impl = function()
      generate('log4j2')
    end,
  },
  level = {
    desc = 'Set the log level of a package, in config and live',
    impl = set_level,
    complete = function()
      return LEVELS
    end,
  },
}

M.keys = {
  { 'Ll', 'level', ft = { 'java', 'jproperties', 'yaml', 'xml' } },
  { 'Lb', 'logback' },
}

M.server = {
  filetypes = { 'xml' },
  trigger_characters = { '%', '<', '"' },
  completion = function(ctx)
    return require('java-tools.tools.logging.complete').completion(ctx)
  end,
  hover = function(ctx)
    return require('java-tools.tools.logging.complete').hover(ctx)
  end,
}

-- The server calls the provider for every xml buffer; bail out before loading anything.
local function is_logging(ctx)
  local name = vim.fs.basename(ctx.path)
  return name:match('^logback.*%.xml$') or name:match('^log4j2.*%.xml$')
end

local completion, hover = M.server.completion, M.server.hover

M.server.completion = function(ctx)
  if is_logging(ctx) then
    return completion(ctx)
  end
end

M.server.hover = function(ctx)
  if is_logging(ctx) then
    return hover(ctx)
  end
end

return M
