---@mod java-tools.tools.maven.conflicts dependency hell, found and fixed
---
---@brief [[
---Finds version conflicts in a Maven or Gradle build and puts them where they come
---from: a diagnostic on the line that declares the dependency pulling the losing
---version, with a hover saying who asks for what and code actions that fix it:
---
---  Maven   pin the version in <dependencyManagement>, or add an <exclusion>
---  Gradle  add a `constraints { }` entry, or `resolutionStrategy.force`
---
---Fixes save the build file and reimport, so the right jar downloads and the
---project recompiles in the background.
---
---The analysis runs `dependency:tree -Dverbose` or `gradle dependencies` in the
---background once per change of the build files (after a save), never while
---typing. Results are cached per project.
---
---Cheap checks run without Maven or Gradle: Spring Boot against the Java version,
---the compiler release against the JDKs installed, and the Gradle wrapper against
---the Java version it runs with.
---@brief ]]

local util = require('java-tools.core.util')

local M = {}

---@class java-tools.Conflict
---@field id string `group:artifact` of the artifact with several versions
---@field selected string version the build uses
---@field requests { v: string, by: string, direct: string|nil }[] who asks for which version; `direct` is the declared dependency it comes through
---@field kind 'conflict'|'managed'|'failed'

---Per root: { stamp, running, conflicts }.
local results = {} ---@type table<string, { stamp: string, running: boolean, conflicts: java-tools.Conflict[]|nil, err: string|nil }>

---@param roots java-tools.DepNode[]
---@return java-tools.Conflict[]
function M.from_maven(roots)
  local by_id = {} ---@type table<string, java-tools.Conflict>

  require('java-tools.tools.maven.tree').walk(roots, function(node, parents)
    local id = node.g .. ':' .. node.a
    local direct = parents[2] and (parents[2].g .. ':' .. parents[2].a) or id
    local by = parents[#parents] and (parents[#parents].g .. ':' .. parents[#parents].a) or 'project'

    local function entry(kind)
      by_id[id] = by_id[id] or { id = id, selected = node.v, requests = {}, kind = kind }
      return by_id[id]
    end

    if node.omitted and node.omitted:find('conflict with') then
      local winner = node.omitted:match('conflict with ([^%s;%)]+)')
      local e = entry('conflict')
      e.selected = winner or e.selected
      table.insert(e.requests, { v = node.v, by = by, direct = direct })
    elseif node.managed_from then
      local e = entry(by_id[id] and by_id[id].kind or 'managed')
      e.selected = node.v
      table.insert(e.requests, { v = node.managed_from, by = by, direct = direct })
    elseif by_id[id] and not node.omitted then
      by_id[id].selected = node.v
    end
  end)

  local out = vim.tbl_values(by_id)

  table.sort(out, function(x, y)
    return x.id < y.id
  end)

  return out
end

---@param roots java-tools.GradleDepNode[]
---@return java-tools.Conflict[]
function M.from_gradle(roots)
  local by_id = {}

  local function go(nodes, by, direct)
    for _, n in ipairs(nodes) do
      local id = n.g .. ':' .. n.a
      local d = direct or id

      if not n.project and n.requested and n.v and n.requested ~= n.v then
        by_id[id] = by_id[id] or { id = id, selected = n.v, requests = {}, kind = 'conflict' }
        table.insert(by_id[id].requests, { v = n.requested, by = by, direct = d })
      end

      if n.failed then
        by_id[id] = by_id[id] or { id = id, selected = n.v or '?', requests = {}, kind = 'failed' }
        by_id[id].kind = 'failed'
        table.insert(by_id[id].requests, { v = n.requested or '?', by = by, direct = d })
      end

      go(n.children, n.project and ('project ' .. n.project) or id, d)
    end
  end

  go(roots, 'build script', nil)

  local out = vim.tbl_values(by_id)

  table.sort(out, function(x, y)
    return x.id < y.id
  end)

  return out
end

---Cached conflicts of a project, or nil. Starts the analysis in the background
---when the build files changed since the last one.
---@param p java-tools.Project
---@param on_done? fun()
---@return java-tools.Conflict[]|nil
function M.get(p, on_done)
  local r = results[p.root]

  if r and r.stamp == p.stamp then
    return r.conflicts
  end

  if r and r.running then
    return r.conflicts
  end

  results[p.root] = { stamp = p.stamp, running = true, conflicts = r and r.conflicts }

  local function finish(conflicts, err)
    results[p.root] = { stamp = p.stamp, running = false, conflicts = conflicts, err = err }

    if on_done then
      on_done()
    end
  end

  if p.build == 'maven' then
    require('java-tools.tools.maven.actions').dependency_tree(p, true, function(roots, err)
      finish(roots and M.from_maven(roots) or nil, err)
    end)
  elseif p.build == 'gradle' then
    require('java-tools.tools.gradle.actions').dependency_tree(p, 'runtimeClasspath', function(roots, err)
      local list = roots and M.from_gradle(roots) or nil

      if not (list and p.spring_boot) then
        return finish(list, err)
      end

      -- With Spring Boot's BOM, a bump of a managed artifact is the BOM at work.
      local central = require('java-tools.tools.maven.central')

      central.boot_managed(p.spring_boot, function(managed)
        for _, c in ipairs(list) do
          local g, a = c.id:match('^([^:]+):(.+)$')

          if c.kind == 'conflict' and central.is_managed(managed, g, a) then
            c.kind = 'managed'
          end
        end

        finish(list, err)
      end)
    end)
  else
    finish {}
  end

  return r and r.conflicts
end

---Runs the analysis now and calls back.
---@param p java-tools.Project
---@param cb fun(conflicts: java-tools.Conflict[]|nil, err: string|nil)
function M.refresh(p, cb)
  results[p.root] = nil
  M.get(p, function()
    local r = results[p.root]
    cb(r and r.conflicts, r and r.err)
  end)
end

-- Where things are declared ---------------------------------------------------

---0-based rows of each declared dependency in a build file, by `g:a`.
---@param path string
---@param lines string[]
---@return table<string, integer>
function M.declared_rows(path, lines)
  local rows = {}
  local base = vim.fs.basename(path)

  if base == 'pom.xml' then
    local text = table.concat(lines, '\n')
    local pom = require('java-tools.tools.maven.pom')

    for _, d in ipairs(pom.read(text).deps) do
      if not d.managed then
        rows[d.g .. ':' .. d.a] = util.offset_to_pos(text, d.node.open_s)
      end
    end
  elseif base:match('%.gradle') then
    for _, d in ipairs(require('java-tools.tools.gradle.build').deps(lines)) do
      if d.g then
        rows[d.g .. ':' .. d.a] = d.row
      end
    end
  elseif base == 'libs.versions.toml' then
    for _, l in ipairs(require('java-tools.tools.gradle.build').catalog(lines).libraries) do
      rows[l.g .. ':' .. l.a] = l.row
    end
  end

  return rows
end

---Markdown that explains a conflict.
---@param c java-tools.Conflict
---@return string
function M.explain(c)
  local out = {}

  if c.kind == 'failed' then
    table.insert(out, ('**%s could not be resolved**'):format(c.id))
  elseif c.kind == 'managed' then
    table.insert(out, ('**%s %s is forced by the BOM**'):format(c.id, c.selected))
  else
    table.insert(out, ('**%s: the build uses %s**'):format(c.id, c.selected))
  end

  table.insert(out, '')

  for _, r in ipairs(c.requests) do
    local via = r.direct and r.direct ~= r.by and r.direct ~= c.id and (' (through ' .. r.direct .. ')') or ''
    table.insert(out, ('- %s asks for %s%s'):format(r.by, r.v, via))
  end

  if c.kind ~= 'failed' then
    table.insert(out, '')
    table.insert(out, 'A library compiled against another version can fail at runtime with')
    table.insert(out, '`NoSuchMethodError` or `ClassNotFoundException`. Code actions pin one version')
    table.insert(out, 'for everyone or exclude the transitive one.')
  end

  return table.concat(out, '\n')
end

---Diagnostics for a build file from the cached analysis.
---@param ctx java-tools.server.Ctx
---@param p java-tools.Project
---@return lsp.Diagnostic[]
function M.diagnostics(ctx, p)
  local conflicts = M.get(p, function()
    require('java-tools.core.server').diagnose(ctx.buf)
  end)

  local out = {}

  if not conflicts then
    return out
  end

  local rows = M.declared_rows(ctx.path, ctx.lines)
  local sev = vim.lsp.protocol.DiagnosticSeverity

  for _, c in ipairs(conflicts) do
    -- Managed versions are expected with a BOM. Only real disagreements matter.
    if c.kind ~= 'managed' then
      local placed = {}

      local function place(row, msg)
        if row and not placed[row] then
          placed[row] = true
          local line = ctx.lines[row + 1] or ''
          local first = #(line:match('^%s*'))
          table.insert(out, {
            range = { start = { line = row, character = first }, ['end'] = { line = row, character = #line } },
            severity = c.kind == 'failed' and sev.Error or sev.Warning,
            source = 'java-tools',
            code = 'dependency-conflict',
            message = msg,
            data = { id = c.id },
          })
        end
      end

      for _, r in ipairs(c.requests) do
        place(
          rows[r.direct],
          c.kind == 'failed' and ('%s %s could not be resolved'):format(c.id, r.v)
            or ('%s pulls %s %s, but the build uses %s'):format(r.direct, c.id, r.v, c.selected)
        )
      end

      place(
        rows[c.id],
        ('%s: the build uses %s, but %s'):format(
          c.id,
          c.selected,
          table.concat(
            vim.tbl_map(function(r)
              return r.by .. ' wants ' .. r.v
            end, c.requests),
            ', '
          )
        )
      )
    end
  end

  return out
end

---@param p java-tools.Project
---@param id string
---@return java-tools.Conflict|nil
function M.find(p, id)
  for _, c in ipairs((results[p.root] or {}).conflicts or {}) do
    if c.id == id then
      return c
    end
  end
end

-- Fixes ----------------------------------------------------------------------

---Lines of a <dependencyManagement> entry and the edit that adds it to a pom.
---@param text string
---@param g string
---@param a string
---@param v string
---@return java-tools.pom.Edit|nil
function M.pom_pin(text, g, a, v)
  local pom = require('java-tools.tools.maven.pom')
  local info = pom.read(text)

  if not info.project then
    return nil
  end

  local unit = pom.indent_unit(text)
  local dm = pom.child(info.project, 'dependencyManagement')
  local dmdeps = dm and pom.child(dm, 'dependencies')

  for _, d in ipairs(info.deps) do
    if d.managed and d.g == g and d.a == a then
      return pom.set_version(text, d, v)
    end
  end

  if dmdeps and dmdeps.close_s then
    local row = util.offset_to_pos(text, dmdeps.close_s)
    local indent = (vim.split(text, '\n', { plain = true })[row + 1] or ''):match('^%s*') .. unit
    return { row = row, del = 0, lines = pom.dependency_lines({ g = g, a = a, v = v }, indent, unit) }
  end

  -- New block before <dependencies>.
  local anchor = pom.child(info.project, 'dependencies') or pom.child(info.project, 'build')
  local row = anchor and util.offset_to_pos(text, anchor.open_s) or util.offset_to_pos(text, info.project.close_s)
  local base = unit
  local lines = { base .. '<dependencyManagement>', base .. unit .. '<dependencies>' }
  vim.list_extend(lines, pom.dependency_lines({ g = g, a = a, v = v }, base .. unit .. unit, unit))
  vim.list_extend(lines, { base .. unit .. '</dependencies>', base .. '</dependencyManagement>' })

  return { row = row, del = 0, lines = lines }
end

---Edit that adds an <exclusion> of `g:a` to the direct dependency `dg:da`.
---@param text string
---@param dg string
---@param da string
---@param g string
---@param a string
---@return java-tools.pom.Edit|nil
function M.pom_exclude(text, dg, da, g, a)
  local pom = require('java-tools.tools.maven.pom')
  local info = pom.read(text)
  local dep = pom.find_dep(info, dg, da)

  if not dep or not dep.node.close_s then
    return nil
  end

  local unit = pom.indent_unit(text)
  local dep_row = util.offset_to_pos(text, dep.node.open_s)
  local lines = vim.split(text, '\n', { plain = true })
  local dep_indent = lines[dep_row + 1]:match('^%s*')
  local inner = dep_indent .. unit
  local excl = {
    inner .. unit .. '<exclusion>',
    inner .. unit .. unit .. '<groupId>' .. g .. '</groupId>',
    inner .. unit .. unit .. '<artifactId>' .. a .. '</artifactId>',
    inner .. unit .. '</exclusion>',
  }
  local exclusions = pom.child(dep.node, 'exclusions')

  if exclusions and exclusions.close_s then
    return { row = util.offset_to_pos(text, exclusions.close_s), del = 0, lines = excl }
  end

  local close_row = util.offset_to_pos(text, dep.node.close_s)
  local block = { inner .. '<exclusions>' }
  vim.list_extend(block, excl)
  table.insert(block, inner .. '</exclusions>')

  return { row = close_row, del = 0, lines = block }
end

---Edit that adds a Gradle dependency constraint pinning `g:a:v`.
---@param lines string[]
---@param kotlin boolean
---@param g string
---@param a string
---@param v string
---@return java-tools.pom.Edit|nil
function M.gradle_constraint(lines, kotlin, g, a, v)
  local build = require('java-tools.tools.gradle.build')
  local open_row, close_row = build.dependencies_block(lines)
  local line = kotlin and ('implementation("%s:%s:%s") { because("aligned by java-tools") }'):format(g, a, v)
    or ("implementation('%s:%s:%s') { because 'aligned by java-tools' }"):format(g, a, v)

  -- Reuse a constraints block inside dependencies.
  if open_row and close_row then
    for r = open_row + 1, close_row - 1 do
      if lines[r + 1]:match('^%s*constraints%s*{') then
        local indent = lines[r + 1]:match('^%s*') .. '    '
        return { row = r + 1, del = 0, lines = { indent .. line } }
      end
    end

    local indent = (lines[open_row + 1]:match('^%s*') or '') .. '    '

    return {
      row = close_row,
      del = 0,
      lines = { '', indent .. 'constraints {', indent .. '    ' .. line, indent .. '}' },
    }
  end

  return {
    row = #lines,
    del = 0,
    lines = { '', 'dependencies {', '    constraints {', '        ' .. line, '    }', '}' },
  }
end

---Edit that forces a version for every configuration.
---@param lines string[]
---@param kotlin boolean
---@param g string
---@param a string
---@param v string
---@return java-tools.pom.Edit
function M.gradle_force(lines, kotlin, g, a, v)
  local body = kotlin and ('configurations.all { resolutionStrategy.force("%s:%s:%s") }'):format(g, a, v)
    or ("configurations.all { resolutionStrategy.force '%s:%s:%s' }"):format(g, a, v)

  return { row = #lines, del = 0, lines = { '', body } }
end

---Code actions for conflict diagnostics in range.
---@param ctx java-tools.server.Ctx
---@param p java-tools.Project
---@param range lsp.Range
---@return lsp.CodeAction[]
function M.code_actions(ctx, p, range)
  local out = {}
  local seen = {}

  for _, d in ipairs(M.diagnostics(ctx, p)) do
    if d.range.start.line >= range.start.line and d.range.start.line <= range['end'].line and not seen[d.data.id] then
      seen[d.data.id] = true
      local c = M.find(p, d.data.id)

      if c then
        local g, a = c.id:match('^([^:]+):(.+)$')
        local versions = { c.selected }

        for _, r in ipairs(c.requests) do
          if not vim.list_contains(versions, r.v) then
            table.insert(versions, r.v)
          end
        end

        table.sort(versions, function(x, y)
          return require('java-tools.tools.maven.central').compare(x, y) > 0
        end)

        for _, v in ipairs(versions) do
          table.insert(out, {
            title = ('Use %s %s everywhere'):format(c.id, v),
            kind = 'quickfix',
            command = {
              title = 'pin',
              command = 'java-tools.deps.pin',
              arguments = { ctx.path, g, a, v },
            },
          })
        end

        for _, r in ipairs(c.requests) do
          if r.direct and r.direct ~= c.id then
            local dg, da = r.direct:match('^([^:]+):(.+)$')

            if p.build == 'maven' then
              table.insert(out, {
                title = ('Exclude %s from %s'):format(c.id, r.direct),
                kind = 'quickfix',
                command = {
                  title = 'exclude',
                  command = 'java-tools.deps.exclude',
                  arguments = { ctx.path, dg, da, g, a },
                },
              })
            end
          end
        end

        if p.build == 'gradle' then
          table.insert(out, {
            title = ('Force %s %s in every configuration'):format(c.id, c.selected),
            kind = 'quickfix',
            command = { title = 'force', command = 'java-tools.deps.force', arguments = { ctx.path, g, a, c.selected } },
          })
        end
      end
    end
  end

  return out
end

---Edit that makes the build use `g:a:v`. A version declared directly wins over any
---management in Maven and with Spring's Gradle plugin, so that one changes when it
---exists. Otherwise Maven gets <dependencyManagement>, Gradle with the Spring plugin
---gets its `dependencyManagement { }` block, and plain Gradle gets a constraint.
---@param path string build file the diagnostic is in
---@param g string
---@param a string
---@param v string
---@return (java-tools.pom.Edit|{ file: string })|nil
function M.pin_edit(path, g, a, v)
  local edit = require('java-tools.tools.maven.edit')

  if vim.fs.basename(path) == 'pom.xml' then
    local text = edit.text(path)
    local pom = require('java-tools.tools.maven.pom')
    local direct = pom.find_dep(pom.read(text), g, a)

    if direct and direct.v then
      return pom.set_version(text, direct, v)
    end

    return M.pom_pin(text, g, a, v)
  end

  local build = require('java-tools.tools.gradle.build')
  local lines = edit.lines(path)
  local kotlin = path:match('%.kts$') ~= nil

  for _, d in ipairs(build.deps(lines)) do
    if d.g == g and d.a == a and d.v then
      return build.set_version(d, v)
    end

    if d.alias then
      local catalog = vim.fs.joinpath(require('java-tools.core.project').of(path).root, 'gradle', 'libs.versions.toml')
      local clines = edit.lines(catalog)

      for _, lib in ipairs(build.catalog(clines).libraries) do
        if lib.g == g and lib.a == a and build.accessor(lib.key) == d.alias then
          local e = build.catalog_set_version(clines, lib, v)

          if e then
            e.file = catalog
          end

          return e
        end
      end
    end
  end

  if table.concat(lines, '\n'):find('io.spring.dependency-management', 1, true) then
    return M.gradle_dm_pin(lines, kotlin, g, a, v)
  end

  return M.gradle_constraint(lines, kotlin, g, a, v)
end

---Edit that pins a version in the Spring dependency-management plugin's block.
---@param lines string[]
---@param kotlin boolean
---@param g string
---@param a string
---@param v string
---@return java-tools.pom.Edit
function M.gradle_dm_pin(lines, kotlin, g, a, v)
  local entry = kotlin and ('dependency("%s:%s:%s")'):format(g, a, v) or ("dependency '%s:%s:%s'"):format(g, a, v)
  local depth, in_dm, dm_depth = 0, false, 0

  for i, line in ipairs(lines) do
    if not in_dm and depth == 0 and line:match('^%s*dependencyManagement%s*{') then
      in_dm, dm_depth = true, depth
    end

    for ch in line:gmatch('[{}]') do
      depth = depth + (ch == '{' and 1 or -1)
    end

    -- The inner `dependencies {` of the block.
    if in_dm and line:match('^%s*dependencies%s*{') and depth == dm_depth + 2 then
      return { row = i, del = 0, lines = { line:match('^%s*') .. '    ' .. entry } }
    end
  end

  return {
    row = #lines,
    del = 0,
    lines = { '', 'dependencyManagement {', '    dependencies {', '        ' .. entry, '    }', '}' },
  }
end

---Commands the code actions run.
M.commands = {
  ['java-tools.deps.pin'] = function(args)
    local path, g, a, v = args[1], args[2], args[3], args[4]
    local edit = require('java-tools.tools.maven.edit')
    local e = M.pin_edit(path, g, a, v)

    if e then
      edit.apply(e.file or path, { e })
      util.notify(('Pinned %s:%s to %s. Reimporting.'):format(g, a, v))
    else
      util.warn('Could not pin ' .. g .. ':' .. a)
    end
  end,
  ['java-tools.deps.exclude'] = function(args)
    local path, dg, da, g, a = unpack(args)
    local edit = require('java-tools.tools.maven.edit')
    local e = M.pom_exclude(edit.text(path), dg, da, g, a)

    if e then
      edit.apply(path, { e })
      util.notify(('Excluded %s:%s from %s:%s. Reimporting.'):format(g, a, dg, da))
    end
  end,
  ['java-tools.deps.force'] = function(args)
    local path, g, a, v = unpack(args)
    local edit = require('java-tools.tools.maven.edit')
    edit.apply(path, { M.gradle_force(edit.lines(path), path:match('%.kts$') ~= nil, g, a, v) })
    util.notify(('Forced %s:%s %s. Syncing.'):format(g, a, v))
  end,
}

-- Cheap compatibility checks ------------------------------------------------

---Lowest Gradle version that runs on each Java major version.
M.GRADLE_FOR_JAVA = {
  [17] = '7.3',
  [18] = '7.5',
  [19] = '7.6',
  [20] = '8.3',
  [21] = '8.5',
  [22] = '8.8',
  [23] = '8.10',
  [24] = '8.14',
  [25] = '9.1',
}

---Findings that need no build run: Spring Boot vs Java, compiler release vs JDKs,
---Gradle wrapper vs Java.
---@param p java-tools.Project
---@return { message: string, needle: string, severity: integer }[] `needle` is text to anchor the diagnostic on
function M.compat(p)
  local out = {}
  local sev = vim.lsp.protocol.DiagnosticSeverity
  local java = tonumber(p.java_version and p.java_version:match('^1%.(%d+)') or (p.java_version or ''):match('^(%d+)'))
  local boot = p.spring_boot and tonumber(p.spring_boot:match('^(%d+)'))

  if boot and java and boot >= 3 and java < 17 then
    table.insert(out, {
      message = ('Spring Boot %s needs Java 17 or newer, the project targets %d'):format(p.spring_boot, java),
      needle = p.java_version,
      severity = sev.Error,
    })
  end

  if java then
    local runtimes = require('java-tools.core.runtimes')
    local newest = runtimes.jdk()

    if newest and newest.major < java then
      table.insert(out, {
        message = ('The project targets Java %d but the newest JDK installed is %d. `:Java jdk` can install one.'):format(
          java,
          newest.major
        ),
        needle = p.java_version,
        severity = sev.Warning,
      })
    end
  end

  if p.build == 'gradle' then
    local props = util.read_file(vim.fs.joinpath(p.root, 'gradle', 'wrapper', 'gradle-wrapper.properties')) or ''
    local gradle = props:match('gradle%-([%d.]+)%-%a+%.zip')
    local runtime = require('java-tools.core.runtimes').jdk()

    if gradle and runtime then
      local need = M.GRADLE_FOR_JAVA[math.min(runtime.major, 25)]
      local central = require('java-tools.tools.maven.central')

      if need and central.compare(gradle, need) < 0 then
        table.insert(out, {
          message = ('Gradle %s does not run on Java %d. Use Gradle %s or newer: ./gradlew wrapper --gradle-version %s'):format(
            gradle,
            runtime.major,
            need,
            need
          ),
          needle = 'gradle',
          severity = sev.Warning,
        })
      end

      if boot and boot >= 4 and central.compare(gradle, '8.14') < 0 then
        table.insert(out, {
          message = ('Spring Boot %s needs Gradle 8.14 or newer, the wrapper is %s'):format(p.spring_boot, gradle),
          needle = p.spring_boot,
          severity = sev.Error,
        })
      end
    end
  end

  return out
end

---Compat findings as diagnostics in a build file, anchored on the first line that holds the needle.
---@param ctx java-tools.server.Ctx
---@param p java-tools.Project
---@return lsp.Diagnostic[]
function M.compat_diagnostics(ctx, p)
  local out = {}

  for _, f in ipairs(M.compat(p)) do
    for i, line in ipairs(ctx.lines) do
      local s, e = line:find(f.needle or '', 1, true)

      if s and f.needle and f.needle ~= '' then
        table.insert(out, {
          range = { start = { line = i - 1, character = s - 1 }, ['end'] = { line = i - 1, character = e } },
          severity = f.severity,
          source = 'java-tools',
          code = 'compatibility',
          message = f.message,
        })
        break
      end
    end
  end

  return out
end

return M
