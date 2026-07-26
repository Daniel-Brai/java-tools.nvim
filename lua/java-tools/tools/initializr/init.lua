---@mod java-tools.tools.initializr Spring Initializr
---
---@brief [[
---start.spring.io inside Neovim. `:Java initializr new` opens a full-screen form:
---build tool, Spring Boot and Java versions, coordinates, and every starter by
---category with a filter. `gs` generates the project into a folder you choose and
---opens it.
---
---`:Java initializr add` opens the same list for the current project and adds the
---starters you pick to its pom.xml or build.gradle(.kts), with any BOM they need,
---then reimports.
---
---Keys: <leader>jnn new project, <leader>jna add starters. See
---|java-tools.tools.initializr.form| for the keys inside the form.
---
---Options: `tools.initializr.url` for a company Initializr.
---@brief ]]

local M = {
  desc = 'Spring Initializr: new Spring Boot projects and starters, in Neovim',
}

---Offers to install the project's Java when no JDK of that version is on the machine,
---then restarts jdtls so the project builds with it.
---@param major integer|nil
local function offer_jdk(major)
  if not major or require('java-tools.core.runtimes').jdk(major) then
    return
  end

  local choices = { 'Install Java ' .. major .. ' now', 'Not now' }

  vim.ui.select(choices, { prompt = ('Java %d is not installed'):format(major) }, function(choice)
    if choice ~= choices[1] then
      return
    end

    require('java-tools.tools.jdk.impl').install(major, function(ok)
      if ok then
        require('java-tools.core.runtimes').clear()
        require('java-tools.core.jdtls').restart()
      end
    end)
  end)
end

---Downloads and unpacks a project, then opens it.
---@param state java-tools.initializr.State
local function generate(state)
  local metadata = require('java-tools.tools.initializr.metadata')
  local util = require('java-tools.core.util')
  local req = state.req

  require('java-tools.core.ui').prompt(
    { prompt = 'Create in folder: ', default = vim.fn.getcwd(), completion = 'dir' },
    function(parent)
      if not parent or parent == '' then
        return
      end

      parent = vim.fn.fnamemodify(vim.fn.expand(parent), ':p'):gsub('/$', '')
      local dest = vim.fs.joinpath(parent, req.artifactId)

      if util.exists(dest) then
        util.error(dest .. ' already exists')
        return
      end

      vim.fn.mkdir(parent, 'p')

      local zip = vim.fn.tempname() .. '.zip'
      local progress = require('java-tools.core.progress')
      local token = progress.begin('Generating ' .. req.artifactId)

      util.http(metadata.zip_url(req), function(_, err)
        if err then
          progress.finish(token, 'Initializr: ' .. err, true)
          util.error('Initializr failed: ' .. err)
          return
        end

        vim.system({ 'unzip', '-q', zip, '-d', parent }, {}, function(res)
          os.remove(zip)
          vim.schedule(function()
            if res.code ~= 0 then
              progress.finish(token, 'unzip failed', true)
              util.error('unzip failed: ' .. (res.stderr or ''))
              return
            end

            progress.finish(token, req.artifactId .. ' generated')

            -- Close the form, then open the project.
            if vim.api.nvim_buf_is_valid(state.buf) then
              pcall(vim.cmd, 'tabclose')
            end

            require('java-tools.tools.new').open_project(dest)
            offer_jdk(tonumber(req.javaVersion))
          end)
        end)
      end, { output = zip })
    end
  )
end

---Adds the starters of a generated build file that the project lacks.
---@param state java-tools.initializr.State
---@param p java-tools.Project
local function add_to_project(state, p)
  local metadata = require('java-tools.tools.initializr.metadata')
  local util = require('java-tools.core.util')

  if #state.req.dependencies == 0 then
    util.warn('Pick at least one starter')
    return
  end

  util.http(metadata.build_url(state.req), function(body, err)
    if err or not body then
      util.error('Initializr failed: ' .. (err or 'no answer'))
      return
    end

    local added = require('java-tools.tools.initializr.merge').merge(p, body)

    if vim.api.nvim_buf_is_valid(state.buf) then
      pcall(vim.cmd, 'tabclose')
    end

    if #added == 0 then
      util.notify('The project already has everything you picked')
    else
      util.notify('Added ' .. table.concat(added, ', ') .. '. Reimporting.')
    end
  end)
end

---Opens the form in `new` or `add` mode.
---@param mode 'new'|'add'
local function open(mode)
  local util = require('java-tools.core.util')
  local p

  if mode == 'add' then
    p = require('java-tools.core.project').of()

    if p.build == 'none' then
      util.warn('Not a Maven or Gradle project')
      return
    end
  end

  require('java-tools.tools.initializr.metadata').fetch(function(meta, err)
    if not meta then
      util.error('Could not reach the Initializr: ' .. (err or ''))
      return
    end

    local req

    if p then
      req = {
        type = p.build == 'maven' and 'maven-project' or (p.kotlin_dsl and 'gradle-project-kotlin' or 'gradle-project'),
      }

      -- The project's own Boot version when the service still offers it.
      if p.spring_boot then
        for _, v in ipairs(meta.bootVersion.values) do
          if v.id:gsub('%.RELEASE$', '') == p.spring_boot then
            req.bootVersion = v.id
          end
        end
      end
    end

    require('java-tools.tools.initializr.form').open(meta, {
      mode = mode,
      req = req,
      on_generate = function(state)
        if mode == 'add' then
          add_to_project(state, p)
        else
          generate(state)
        end
      end,
    })
  end)
end

M.open = open

M.actions = {
  new = {
    desc = 'New Spring Boot project (Spring Initializr screen)',
    ft = { '*' },
    impl = function()
      open('new')
    end,
  },
  add = {
    desc = 'Add Spring Boot starters to this project',
    impl = function()
      open('add')
    end,
  },
}

M.keys = {
  { 'nn', 'new' },
  { 'na', 'add' },
}

return M
