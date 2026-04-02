---@mod java-tools.tools.gradle.panel the Gradle panel
---
---@brief [[
---A side panel like IntelliJ's Gradle tool window:
---
---  Tasks         by group, <CR> runs one (listed once, then cached until a build file changes)
---  Dependencies  what the build scripts declare, then the resolved runtime classpath
---
---Keys besides the tree ones (`?` lists all):
---  r  run tasks         R  run the last again
---  a  add dependency    x  remove the dependency under the cursor
---  u  upgrades          t  dependencies view    c  conflicts
---  O  offline on/off    gr reload in jdtls      gd go to the line
---@brief ]]

local actions = require('java-tools.tools.gradle.actions')
local build = require('java-tools.tools.gradle.build')
local edit = require('java-tools.tools.maven.edit')
local treeview = require('java-tools.tools.maven.treeview')
local util = require('java-tools.core.util')

local M = {}

---@param p java-tools.Project
---@return java-tools.TreeNode[]
local function roots_for(p)
  local tasks = {
    label = 'Tasks',
    icon = '',
    expanded = true,
    children = function(done)
      actions.tasks(p, function(list, err)
        if err and #list == 0 then
          done { { label = 'Failed: ' .. err:gsub('\n', ' '):sub(1, 120), hl = 'DiagnosticError' } }
          return
        end

        local groups, order = {}, {}

        for _, t in ipairs(list) do
          if not groups[t.group] then
            groups[t.group] = {}
            table.insert(order, t.group)
          end

          table.insert(groups[t.group], {
            label = t.name,
            icon = '',
            detail = t.desc,
            action = function()
              actions.run_tasks(p, t.name)
            end,
          })
        end

        done(vim.tbl_map(function(g)
          return {
            label = g,
            icon = '',
            children = groups[g],
            expanded = g:match('^Application') ~= nil or g:match('^Build$') ~= nil,
          }
        end, order))
      end)
    end,
  }

  local declared = {}

  for _, f in ipairs(p.build_files) do
    local base = vim.fs.basename(f)

    if base == 'build.gradle' or base == 'build.gradle.kts' then
      for _, d in ipairs(build.deps(edit.lines(f))) do
        table.insert(declared, {
          label = d.alias or (d.g .. ':' .. d.a),
          icon = '',
          detail = d.conf .. (d.v and (' ' .. d.v) or ''),
          data = { kind = 'dep', dep = d, file = f },
        })
      end
    end
  end

  table.insert(declared, {
    label = 'Resolved runtime classpath',
    icon = '󰙅',
    hl = 'Title',
    children = function(done)
      actions.dependency_tree(p, 'runtimeClasspath', function(nodes, err)
        if not nodes then
          done { { label = 'Failed: ' .. (err or ''):gsub('\n', ' '):sub(1, 120), hl = 'DiagnosticError' } }
          return
        end

        local function convert(n)
          local kids = vim.tbl_map(convert, n.children)
          local detail = n.v or ''

          if n.requested and n.v and n.requested ~= n.v then
            detail = n.requested .. ' → ' .. n.v
          end

          return {
            label = n.g .. ':' .. n.a,
            detail = detail .. (n.failed and ' FAILED' or ''),
            hl = n.failed and 'DiagnosticError' or nil,
            children = #kids > 0 and kids or nil,
          }
        end

        done(vim.tbl_map(convert, nodes))
      end)
    end,
  })

  return {
    tasks,
    { label = 'Dependencies', icon = '', children = declared },
  }
end

function M.open()
  local p = actions.current()

  if not p then
    return
  end

  local function from_source(fn)
    return function()
      vim.cmd.wincmd('p')
      fn()
    end
  end

  treeview.open('gradle:' .. p.root, {
    title = 'Gradle',
    roots = roots_for(p),
    header = function()
      return {
        ' Gradle  ' .. vim.fs.basename(p.root),
        (' offline %s · %s'):format(
          actions.settings(p.root).offline and 'on' or 'off',
          p.wrapper and 'wrapper' or 'gradle on PATH'
        ),
        ' ? keys',
        '',
      }
    end,
    refresh = function(view)
      view.roots = roots_for(require('java-tools.core.project').get(p.root))
      treeview.render(view)
    end,
    keys = {
      { 'r', 'Run tasks', from_source(function()
        actions.run {}
      end) },
      { 'R', 'Run the last tasks again', from_source(actions.rerun) },
      { 'a', 'Add a dependency', from_source(function()
        actions.add {}
      end) },
      {
        'x',
        'Remove the dependency under the cursor',
        function(node, view)
          if not (node and node.data and node.data.kind == 'dep') then
            util.warn('Put the cursor on a declared dependency')
            return
          end

          if edit.apply(node.data.file, { build.remove(node.data.dep) }) then
            view.refresh(view)
          end
        end,
      },
      {
        'gd',
        'Go to the line',
        function(node)
          if node and node.data and node.data.dep then
            vim.cmd.wincmd('p')
            vim.cmd.edit(vim.fn.fnameescape(node.data.file))
            vim.api.nvim_win_set_cursor(0, { node.data.dep.row + 1, 0 })
          end
        end,
      },
      { 'u', 'Upgrades', from_source(actions.upgrade) },
      { 't', 'Dependencies view', from_source(function()
        actions.dependencies {}
      end) },
      { 'c', 'Conflicts', from_source(function()
        actions.analyze {}
      end) },
      {
        'O',
        'Offline on/off',
        function(_, view)
          local s = actions.settings(p.root)
          s.offline = not s.offline
          actions.save_settings()
          treeview.render(view)
        end,
      },
      { 'gr', 'Reload in jdtls', from_source(actions.reload) },
    },
  })
end

return M
