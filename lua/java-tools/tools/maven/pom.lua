---@mod java-tools.tools.maven.pom pom.xml reading and editing
---
---@brief [[
---Reads a pom.xml without an XML library and edits it the way a person would:
---one changed line, or a block inserted with the file's own indentation. Comments,
---blank lines and formatting elsewhere stay as they are.
---
---Every edit is a |java-tools.pom.Edit| on lines, so it can go to a loaded buffer
---(undoable) or to the file on disk.
---@brief ]]

local M = {}

---@class java-tools.pom.Node
---@field name string
---@field path string Slash-joined element names from the root, like `project/dependencies/dependency`.
---@field open_s integer 1-based byte where `<name` starts.
---@field open_e integer Byte of the `>` that ends the open tag.
---@field close_s integer|nil Byte where `</name>` starts. Nil when self-closing.
---@field close_e integer|nil
---@field text string|nil Trimmed text of a leaf element.
---@field text_s integer|nil Byte where the trimmed text starts.
---@field text_e integer|nil
---@field children java-tools.pom.Node[]
---@field parent java-tools.pom.Node|nil

---Parses XML into nodes with byte positions. Skips comments, CDATA, `<?..?>` and doctype.
---@param text string
---@return java-tools.pom.Node root a virtual node whose children are the top elements
function M.parse(text)
  local root = { name = '', path = '', children = {}, open_s = 0, open_e = 0 }
  local stack = { root }
  local i = 1
  local n = #text

  while i <= n do
    local lt = text:find('<', i, true)

    if not lt then
      break
    end

    if text:sub(lt, lt + 3) == '<!--' then
      local e = text:find('-->', lt + 4, true)
      i = e and e + 3 or n + 1
    elseif text:sub(lt, lt + 8) == '<![CDATA[' then
      local e = text:find(']]>', lt + 9, true)
      i = e and e + 3 or n + 1
    elseif text:sub(lt + 1, lt + 1) == '?' or text:sub(lt + 1, lt + 1) == '!' then
      local e = text:find('>', lt + 1, true)
      i = e and e + 1 or n + 1
    elseif text:sub(lt + 1, lt + 1) == '/' then
      local name, e = text:match('^</%s*([%w_.:-]+)%s*>()', lt)
      local top = stack[#stack]

      if name and top ~= root then
        -- Close up to the matching element so stray tags don't derail the rest.
        while #stack > 1 and stack[#stack].name ~= name do
          table.remove(stack)
        end

        local node = stack[#stack]

        if node ~= root then
          node.close_s = lt
          node.close_e = e - 1

          if #node.children == 0 then
            local inner = text:sub(node.open_e + 1, lt - 1)
            local lead = inner:find('%S')

            if lead then
              local trail = #inner - (inner:reverse():find('%S') or 1) + 1
              node.text = inner:sub(lead, trail)
              node.text_s = node.open_e + lead
              node.text_e = node.open_e + trail
            else
              node.text = ''
            end
          end

          table.remove(stack)
        end
      end

      i = (e or lt + 2)
    else
      local name = text:match('^<([%w_.:-]+)', lt)

      if not name then
        i = lt + 1
      else
        -- Find the end of the tag, skipping quoted attribute values.
        local j = lt + #name + 1
        local quote

        while j <= n do
          local c = text:sub(j, j)

          if quote then
            if c == quote then
              quote = nil
            end
          elseif c == '"' or c == "'" then
            quote = c
          elseif c == '>' then
            break
          end

          j = j + 1
        end

        local parent = stack[#stack]
        local node = {
          name = name,
          path = parent.path == '' and name or (parent.path .. '/' .. name),
          open_s = lt,
          open_e = j,
          children = {},
          parent = parent,
        }

        table.insert(parent.children, node)

        if text:sub(j - 1, j - 1) ~= '/' then
          table.insert(stack, node)
        end

        i = j + 1
      end
    end
  end

  return root
end

---First child named `name`.
---@param node java-tools.pom.Node
---@param name string
---@return java-tools.pom.Node|nil
function M.child(node, name)
  for _, c in ipairs(node.children) do
    if c.name == name then
      return c
    end
  end
end

---Text of child `name`, or nil.
---@param node java-tools.pom.Node
---@param name string
---@return string|nil
function M.child_text(node, name)
  local c = M.child(node, name)
  return c and c.text
end

---Node at a slash path below `node`, like `dependencies/dependency`.
---@param node java-tools.pom.Node
---@param path string
---@return java-tools.pom.Node|nil
function M.find(node, path)
  for name in path:gmatch('[^/]+') do
    node = M.child(node, name)

    if not node then
      return nil
    end
  end

  return node
end

---@class java-tools.pom.Dep
---@field g string
---@field a string
---@field v string|nil Version as written, maybe `${prop}`.
---@field scope string|nil
---@field type string|nil
---@field classifier string|nil
---@field node java-tools.pom.Node
---@field managed boolean In <dependencyManagement>.
---@field plugin boolean A <plugin>, not a dependency.

---@class java-tools.pom.Info
---@field root java-tools.pom.Node
---@field project java-tools.pom.Node|nil
---@field parent { g: string, a: string, v: string, node: java-tools.pom.Node }|nil
---@field g string|nil
---@field a string|nil
---@field v string|nil
---@field packaging string
---@field properties table<string, { value: string, node: java-tools.pom.Node }>
---@field deps java-tools.pom.Dep[] Every dependency, managed ones too.
---@field plugins java-tools.pom.Dep[]
---@field profiles { id: string, active_by_default: boolean }[]
---@field modules string[]

---Reads what the tools need from a pom.xml.
---@param text string
---@return java-tools.pom.Info
function M.read(text)
  local root = M.parse(text)
  local project = M.child(root, 'project')
  local info = {
    root = root,
    project = project,
    packaging = 'jar',
    properties = {},
    deps = {},
    plugins = {},
    profiles = {},
    modules = {},
  }

  if not project then
    return info
  end

  info.g = M.child_text(project, 'groupId')
  info.a = M.child_text(project, 'artifactId')
  info.v = M.child_text(project, 'version')
  info.packaging = M.child_text(project, 'packaging') or 'jar'

  local parent = M.child(project, 'parent')

  if parent then
    info.parent = {
      g = M.child_text(parent, 'groupId'),
      a = M.child_text(parent, 'artifactId'),
      v = M.child_text(parent, 'version'),
      node = parent,
    }
    info.g = info.g or info.parent.g
    info.v = info.v or info.parent.v
  end

  local props = M.child(project, 'properties')

  for _, p in ipairs(props and props.children or {}) do
    info.properties[p.name] = { value = p.text or '', node = p }
  end

  local function deps_of(list, managed)
    for _, d in ipairs(list and list.children or {}) do
      if d.name == 'dependency' then
        table.insert(info.deps, {
          g = M.child_text(d, 'groupId') or '',
          a = M.child_text(d, 'artifactId') or '',
          v = M.child_text(d, 'version'),
          scope = M.child_text(d, 'scope'),
          type = M.child_text(d, 'type'),
          classifier = M.child_text(d, 'classifier'),
          node = d,
          managed = managed,
          plugin = false,
        })
      end
    end
  end

  deps_of(M.child(project, 'dependencies'), false)
  deps_of(M.find(project, 'dependencyManagement/dependencies'), true)

  local function plugins_of(list, managed)
    for _, p in ipairs(list and list.children or {}) do
      if p.name == 'plugin' then
        table.insert(info.plugins, {
          g = M.child_text(p, 'groupId') or 'org.apache.maven.plugins',
          a = M.child_text(p, 'artifactId') or '',
          v = M.child_text(p, 'version'),
          node = p,
          managed = managed,
          plugin = true,
        })
      end
    end
  end

  plugins_of(M.find(project, 'build/plugins'), false)
  plugins_of(M.find(project, 'build/pluginManagement/plugins'), true)

  for _, p in ipairs((M.child(project, 'profiles') or { children = {} }).children) do
    if p.name == 'profile' then
      local id = M.child_text(p, 'id')

      if id then
        local act = M.find(p, 'activation/activeByDefault')
        table.insert(info.profiles, { id = id, active_by_default = act ~= nil and act.text == 'true' })
      end
    end
  end

  for _, m in ipairs((M.child(project, 'modules') or { children = {} }).children) do
    if m.name == 'module' and m.text then
      table.insert(info.modules, m.text)
    end
  end

  return info
end

---Resolves `${prop}` in a value with the pom's own properties.
---@param info java-tools.pom.Info
---@param value string|nil
---@return string|nil
function M.resolve(info, value)
  if not value then
    return nil
  end

  for _ = 1, 5 do
    local changed = false

    value = value:gsub('%${([^}]+)}', function(name)
      if name == 'project.version' then
        changed = true
        return info.v
      end

      local p = info.properties[name]

      if p then
        changed = true
        return p.value
      end
    end)

    if not changed then
      break
    end
  end

  return value
end

---@class java-tools.pom.Edit
---@field row integer 0-based first line replaced.
---@field del integer Number of lines replaced (0 inserts).
---@field lines string[] New lines.

---0-based row of a 1-based byte offset.
---@param text string
---@param offset integer
---@return integer row, integer col 0-based column
local function pos(text, offset)
  local row = 0
  local line_start = 1

  for nl in text:sub(1, offset - 1):gmatch('()\n') do
    row = row + 1
    line_start = nl + 1
  end

  return row, offset - line_start
end

---Indentation of the line holding `offset`.
---@param text string
---@param offset integer
---@return string
local function indent_at(text, offset)
  local row = pos(text, offset)
  local line = vim.split(text, '\n', { plain = true })[row + 1] or ''

  return line:match('^%s*')
end

---The indent step the file uses: a tab, or the smallest run of spaces between nesting levels.
---@param text string
---@return string
function M.indent_unit(text)
  if text:find('\n\t<') then
    return '\t'
  end

  local smallest

  for spaces in text:gmatch('\n( +)<') do
    if not smallest or #spaces < smallest then
      smallest = #spaces
    end
  end

  return string.rep(' ', smallest or 4)
end

---Replaces the text of a leaf node. Keeps the rest of the line.
---@param text string
---@param node java-tools.pom.Node
---@param value string
---@return java-tools.pom.Edit|nil
function M.set_text(text, node, value)
  if not node.text_s then
    -- Empty element: put the value right after the open tag.
    if not node.close_s then
      return nil
    end

    node = vim.tbl_extend('force', node, { text_s = node.open_e + 1, text_e = node.open_e })
  end

  local row, col = pos(text, node.text_s)
  local erow, ecol = pos(text, node.text_e)
  local lines = vim.split(text, '\n', { plain = true })

  if row ~= erow then
    return nil
  end

  local line = lines[row + 1]

  return { row = row, del = 1, lines = { line:sub(1, col) .. value .. line:sub(ecol + 2) } }
end

---Lines of a `<dependency>` block.
---@param dep { g: string, a: string, v?: string, scope?: string, optional?: boolean, type?: string }
---@param indent string indentation of `<dependency>`
---@param unit string
---@return string[]
function M.dependency_lines(dep, indent, unit)
  local inner = indent .. unit
  local lines = {
    indent .. '<dependency>',
    inner .. '<groupId>' .. dep.g .. '</groupId>',
    inner .. '<artifactId>' .. dep.a .. '</artifactId>',
  }

  if dep.v then
    table.insert(lines, inner .. '<version>' .. dep.v .. '</version>')
  end

  if dep.type and dep.type ~= 'jar' then
    table.insert(lines, inner .. '<type>' .. dep.type .. '</type>')
  end

  if dep.scope and dep.scope ~= 'compile' then
    table.insert(lines, inner .. '<scope>' .. dep.scope .. '</scope>')
  end

  if dep.optional then
    table.insert(lines, inner .. '<optional>true</optional>')
  end

  table.insert(lines, indent .. '</dependency>')

  return lines
end

---Finds an existing direct dependency.
---@param info java-tools.pom.Info
---@param g string
---@param a string
---@return java-tools.pom.Dep|nil
function M.find_dep(info, g, a)
  for _, d in ipairs(info.deps) do
    if not d.managed and d.g == g and d.a == a then
      return d
    end
  end
end

---Edit that adds a dependency to the project's <dependencies>, creating the block when
---there is none. Returns nil when it is already there.
---@param text string
---@param dep { g: string, a: string, v?: string, scope?: string, optional?: boolean, type?: string }
---@return java-tools.pom.Edit|nil edit, string|nil why
function M.add_dependency(text, dep)
  local info = M.read(text)

  if not info.project then
    return nil, 'no <project> element'
  end

  if M.find_dep(info, dep.g, dep.a) then
    return nil, dep.g .. ':' .. dep.a .. ' is already a dependency'
  end

  local unit = M.indent_unit(text)
  local deps = M.child(info.project, 'dependencies')

  if deps and deps.close_s then
    local existing

    for _, c in ipairs(deps.children) do
      if c.name == 'dependency' then
        existing = c
      end
    end

    local dep_indent = existing and indent_at(text, existing.open_s) or (indent_at(text, deps.open_s) .. unit)
    local row = pos(text, deps.close_s)
    local close_line = vim.split(text, '\n', { plain = true })[row + 1]

    -- `</dependencies>` on its own line: insert above it.
    if close_line:match('^%s*</dependencies>') then
      return { row = row, del = 0, lines = M.dependency_lines(dep, dep_indent, unit) }
    end

    -- `<dependencies></dependencies>` or similar on one line: rewrite that line.
    local open_row = pos(text, deps.open_s)

    if open_row == row then
      local base = close_line:match('^%s*')
      local out = { base .. '<dependencies>' }
      vim.list_extend(out, M.dependency_lines(dep, base .. unit, unit))
      table.insert(out, base .. '</dependencies>')
      return { row = row, del = 1, lines = out }
    end

    return { row = row, del = 0, lines = M.dependency_lines(dep, dep_indent, unit) }
  end

  -- No <dependencies>: add one before <build>, <profiles> or </project>.
  local anchor = M.child(info.project, 'build') or M.child(info.project, 'profiles')
  local row, base

  if anchor then
    row = pos(text, anchor.open_s)
    base = indent_at(text, anchor.open_s)
  else
    row = pos(text, info.project.close_s or #text)
    base = unit
  end

  local out = { base .. '<dependencies>' }
  vim.list_extend(out, M.dependency_lines(dep, base .. unit, unit))
  table.insert(out, base .. '</dependencies>')

  if anchor then
    table.insert(out, '')
  end

  return { row = row, del = 0, lines = out }
end

---Edit that removes a direct dependency, with its block.
---@param text string
---@param g string
---@param a string
---@return java-tools.pom.Edit|nil
function M.remove_dependency(text, g, a)
  local info = M.read(text)
  local d = M.find_dep(info, g, a)

  if not d or not d.node.close_e then
    return nil
  end

  local row = pos(text, d.node.open_s)
  local erow = pos(text, d.node.close_e)

  return { row = row, del = erow - row + 1, lines = {} }
end

---Edit that sets the version of a dependency or plugin. When the version is a
---`${property}`, the property changes instead.
---@param text string
---@param dep java-tools.pom.Dep
---@param version string
---@return java-tools.pom.Edit|nil
function M.set_version(text, dep, version)
  local info = M.read(text)
  local vnode = M.child(dep.node, 'version')

  if not vnode then
    return nil
  end

  local prop = (vnode.text or ''):match('^%${([^}]+)}$')

  if prop then
    local p = info.properties[prop]

    if p then
      return M.set_text(text, p.node, version)
    end

    return nil
  end

  return M.set_text(text, vnode, version)
end

---Applies an edit to a list of lines and returns the new list.
---@param lines string[]
---@param edit java-tools.pom.Edit
---@return string[]
function M.apply(lines, edit)
  local out = {}

  for i = 1, edit.row do
    out[#out + 1] = lines[i]
  end

  for _, l in ipairs(edit.lines) do
    out[#out + 1] = l
  end

  for i = edit.row + edit.del + 1, #lines do
    out[#out + 1] = lines[i]
  end

  return out
end

return M
