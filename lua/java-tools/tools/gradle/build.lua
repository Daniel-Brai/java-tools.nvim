---@mod java-tools.tools.gradle.build build.gradle and version catalog editing
---
---@brief [[
---Reads and edits dependencies in build.gradle (Groovy), build.gradle.kts (Kotlin)
---and gradle/libs.versions.toml, line by line, so comments and layout stay.
---Edits use the |java-tools.pom.Edit| shape.
---@brief ]]

local M = {}

M.CONFIGURATIONS = {
  'implementation',
  'api',
  'compileOnly',
  'runtimeOnly',
  'testImplementation',
  'testCompileOnly',
  'testRuntimeOnly',
  'annotationProcessor',
  'testAnnotationProcessor',
  'developmentOnly',
  'compile',
  'testCompile',
}

---@class java-tools.gradle.Dep
---@field conf string
---@field g string|nil
---@field a string|nil
---@field v string|nil
---@field alias string|nil `libs.x.y` reference
---@field row integer 0-based line
---@field line string

---Strips `//` comments that are not inside quotes.
---@param line string
---@return string
local function code_of(line)
  local out, quote = {}, nil
  local i = 1

  while i <= #line do
    local c = line:sub(i, i)

    if quote then
      if c == quote then
        quote = nil
      end
    elseif c == '"' or c == "'" then
      quote = c
    elseif c == '/' and line:sub(i + 1, i + 1) == '/' then
      break
    end

    out[#out + 1] = c
    i = i + 1
  end

  return table.concat(out)
end

---Dependencies declared in a build script.
---@param lines string[]
---@return java-tools.gradle.Dep[]
function M.deps(lines)
  local out = {}

  for i, raw in ipairs(lines) do
    local line = code_of(raw)
    local conf, rest = line:match('^%s*([%a]+)%s*%(?%s*(.*)$')

    if conf and vim.list_contains(M.CONFIGURATIONS, conf) then
      local coord = rest:match('^["\']([^"\']+)["\']')

      if coord then
        local p = vim.split(coord, ':', { plain = true })

        if #p >= 2 then
          table.insert(out, { conf = conf, g = p[1], a = p[2], v = p[3], row = i - 1, line = raw })
        end
      else
        local alias = rest:match('^(libs%.[%w%.%-_]+)')

        if alias then
          table.insert(out, { conf = conf, alias = alias, row = i - 1, line = raw })
        end
      end
    end
  end

  return out
end

---Row range of the top-level `dependencies { }` block.
---@param lines string[]
---@return integer|nil open_row, integer|nil close_row 0-based
function M.dependencies_block(lines)
  local depth = 0
  local open_row

  for i, raw in ipairs(lines) do
    local line = code_of(raw)

    if not open_row and depth == 0 and line:match('^%s*dependencies%s*{') then
      open_row = i - 1
    end

    for c in line:gmatch('[{}]') do
      if c == '{' then
        depth = depth + 1
      else
        depth = depth - 1

        if open_row and depth == 0 then
          return open_row, i - 1
        end
      end
    end
  end

  return open_row, nil
end

---A dependency line in the script's own syntax.
---@param kotlin boolean
---@param conf string
---@param notation string `'g:a:v'` coordinate or `libs.x` alias
---@param is_alias boolean
---@return string
function M.dep_line(kotlin, conf, notation, is_alias)
  if is_alias then
    return kotlin and (conf .. '(' .. notation .. ')') or (conf .. ' ' .. notation)
  end

  return kotlin and (conf .. '("' .. notation .. '")') or (conf .. " '" .. notation .. "'")
end

---Edit that adds a dependency line to the dependencies block, creating the block
---when missing. Returns nil when the coordinate or alias is already there.
---@param lines string[]
---@param kotlin boolean
---@param conf string
---@param notation string
---@param is_alias? boolean
---@return java-tools.pom.Edit|nil edit, string|nil why
function M.add(lines, kotlin, conf, notation, is_alias)
  for _, d in ipairs(M.deps(lines)) do
    if is_alias and d.alias == notation then
      return nil, notation .. ' is already a dependency'
    end

    if not is_alias and d.g and notation:find(d.g .. ':' .. d.a, 1, true) == 1 then
      local rest = notation:sub(#(d.g .. ':' .. d.a) + 1)

      if rest == '' or rest:sub(1, 1) == ':' then
        return nil, d.g .. ':' .. d.a .. ' is already a dependency'
      end
    end
  end

  local open_row, close_row = M.dependencies_block(lines)

  if open_row and close_row then
    -- Indent like the other entries, or one level in from the block.
    local indent

    for r = open_row + 1, close_row - 1 do
      local ws, word = lines[r + 1]:match('^(%s+)(%a)')

      if ws and word then
        indent = ws
        break
      end
    end

    indent = indent or ((lines[open_row + 1]:match('^%s*') or '') .. '    ')

    -- After the last line of the same configuration, else at the end of the block.
    local row = close_row

    for _, d in ipairs(M.deps(lines)) do
      if d.conf == conf and d.row > open_row and d.row < close_row then
        row = d.row + 1
      end
    end

    if open_row == close_row then
      -- dependencies { } on one line
      local base = lines[open_row + 1]:match('^%s*')
      return {
        row = open_row,
        del = 1,
        lines = {
          base .. 'dependencies {',
          base .. '    ' .. M.dep_line(kotlin, conf, notation, is_alias),
          base .. '}',
        },
      }
    end

    return { row = row, del = 0, lines = { indent .. M.dep_line(kotlin, conf, notation, is_alias) } }
  end

  return {
    row = #lines,
    del = 0,
    lines = { '', 'dependencies {', '    ' .. M.dep_line(kotlin, conf, notation, is_alias), '}' },
  }
end

---Edit that removes a declared dependency line.
---@param dep java-tools.gradle.Dep
---@return java-tools.pom.Edit
function M.remove(dep)
  return { row = dep.row, del = 1, lines = {} }
end

---Edit that changes the version in a coordinate string.
---@param dep java-tools.gradle.Dep
---@param version string
---@return java-tools.pom.Edit|nil
function M.set_version(dep, version)
  if not (dep.g and dep.v) then
    return nil
  end

  local old = dep.g .. ':' .. dep.a .. ':' .. dep.v
  local s, e = dep.line:find(old, 1, true)

  if not s then
    return nil
  end

  return {
    row = dep.row,
    del = 1,
    lines = { dep.line:sub(1, s - 1) .. dep.g .. ':' .. dep.a .. ':' .. version .. dep.line:sub(e + 1) },
  }
end

-- Version catalogs ---------------------------------------------------------

---@class java-tools.catalog.Library
---@field key string alias in [libraries], like `spring-boot-starter-web`
---@field g string
---@field a string
---@field v string|nil literal version
---@field ref string|nil version.ref
---@field row integer

---@class java-tools.Catalog
---@field versions table<string, { value: string, row: integer }>
---@field libraries java-tools.catalog.Library[]
---@field plugins { key: string, id: string, v: string|nil, ref: string|nil, row: integer }[]
---@field sections table<string, { start: integer, last: integer }> 0-based header row and last non-blank row

---Reads libs.versions.toml.
---@param lines string[]
---@return java-tools.Catalog
function M.catalog(lines)
  local cat = { versions = {}, libraries = {}, plugins = {}, sections = {} }
  local section

  for i, raw in ipairs(lines) do
    local line = raw:gsub('%s*#.*$', '')
    local header = line:match('^%s*%[([%w%-_]+)%]%s*$')

    if header then
      section = header
      cat.sections[section] = { start = i - 1, last = i - 1 }
    elseif section and line:match('%S') then
      cat.sections[section].last = i - 1
      local key, value = line:match('^%s*([%w%-_.]+)%s*=%s*(.-)%s*$')

      if key then
        if section == 'versions' then
          local v = value:match('^"([^"]*)"$')
            or value:match('strictly%s*=%s*"([^"]+)"')
            or value:match('require%s*=%s*"([^"]+)"')

          if v then
            cat.versions[key] = { value = v, row = i - 1 }
          end
        elseif section == 'libraries' then
          local lib = { key = key, row = i - 1 }
          local str = value:match('^"([^"]+)"$')

          if str then
            local p = vim.split(str, ':', { plain = true })
            lib.g, lib.a, lib.v = p[1], p[2], p[3]
          else
            local module = value:match('module%s*=%s*"([^"]+)"')

            if module then
              lib.g, lib.a = module:match('^([^:]+):(.+)$')
            else
              lib.g = value:match('group%s*=%s*"([^"]+)"')
              lib.a = value:match('name%s*=%s*"([^"]+)"')
            end

            lib.ref = value:match('version%.ref%s*=%s*"([^"]+)"')
            lib.v = value:match('version%s*=%s*"([^"]+)"')
          end

          if lib.g and lib.a then
            table.insert(cat.libraries, lib)
          end
        elseif section == 'plugins' then
          local id = value:match('id%s*=%s*"([^"]+)"')

          if id then
            table.insert(cat.plugins, {
              key = key,
              id = id,
              v = value:match('version%s*=%s*"([^"]+)"'),
              ref = value:match('version%.ref%s*=%s*"([^"]+)"'),
              row = i - 1,
            })
          end
        end
      end
    end
  end

  return cat
end

---Catalog alias for an artifact: `spring-boot-starter-web`, made unique.
---@param cat java-tools.Catalog
---@param a string
---@return string
function M.alias_for(cat, a)
  local base = a:gsub('[^%w%-]', '-'):lower()
  local key = base
  local n = 2

  local function taken(k)
    for _, l in ipairs(cat.libraries) do
      if l.key == k then
        return true
      end
    end

    return false
  end

  while taken(key) do
    key = base .. '-' .. n
    n = n + 1
  end

  return key
end

---The accessor Gradle generates for an alias: `libs.spring.boot.starter.web`.
---@param key string
---@return string
function M.accessor(key)
  return 'libs.' .. key:gsub('[%-_]', '.')
end

---Edits that add a library (and its version) to the catalog.
---@param lines string[]
---@param g string
---@param a string
---@param v string|nil nil when a platform or BOM manages it
---@return java-tools.pom.Edit[] edits, string key
function M.catalog_add(lines, g, a, v)
  local cat = M.catalog(lines)

  for _, l in ipairs(cat.libraries) do
    if l.g == g and l.a == a then
      return {}, l.key
    end
  end

  local key = M.alias_for(cat, a)
  local edits = {}
  local lib_line

  if v then
    local vkey = key

    if cat.versions[vkey] and cat.versions[vkey].value ~= v then
      vkey = vkey .. '-' .. v:gsub('%W', '')
    end

    if not cat.versions[vkey] then
      local sec = cat.sections.versions

      if sec then
        table.insert(edits, { row = sec.last + 1, del = 0, lines = { ('%s = "%s"'):format(vkey, v) } })
      else
        table.insert(edits, { row = 0, del = 0, lines = { '[versions]', ('%s = "%s"'):format(vkey, v), '' } })
      end
    end

    lib_line = ('%s = { module = "%s:%s", version.ref = "%s" }'):format(key, g, a, vkey)
  else
    lib_line = ('%s = { module = "%s:%s" }'):format(key, g, a)
  end

  local sec = cat.sections.libraries

  if sec then
    table.insert(edits, { row = sec.last + 1, del = 0, lines = { lib_line } })
  else
    table.insert(edits, { row = #lines, del = 0, lines = { '', '[libraries]', lib_line } })
  end

  return edits, key
end

---Edit that sets a catalog version: the [versions] entry for a ref, or the literal.
---@param lines string[]
---@param lib java-tools.catalog.Library
---@param version string
---@return java-tools.pom.Edit|nil
function M.catalog_set_version(lines, lib, version)
  local cat = M.catalog(lines)

  if lib.ref then
    local entry = cat.versions[lib.ref]

    if not entry then
      return nil
    end

    local line = lines[entry.row + 1]
    local s, e = line:find('"' .. entry.value .. '"', 1, true)

    return s and { row = entry.row, del = 1, lines = { line:sub(1, s) .. version .. line:sub(e) } } or nil
  end

  if lib.v then
    local line = lines[lib.row + 1]
    local needle = lib.v
    local s, e = line:find(':' .. needle .. '"', 1, true)

    if s then
      return { row = lib.row, del = 1, lines = { line:sub(1, s) .. version .. line:sub(e) } }
    end

    s, e = line:find('version%s*=%s*"' .. needle:gsub('%p', '%%%0') .. '"')

    if s then
      local seg = line:sub(s, e):gsub('"[^"]*"', '"' .. version .. '"')
      return { row = lib.row, del = 1, lines = { line:sub(1, s - 1) .. seg .. line:sub(e + 1) } }
    end
  end
end

return M
