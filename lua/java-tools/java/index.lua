---@mod java-tools.java.index project index
---
---@brief [[
---What the Java sources of a project declare: entities, repositories, controllers and
---their request mappings, beans and @ConfigurationProperties classes.
---
---Nothing is read until a tool asks. The first build reads files in time slices of a
---few milliseconds and yields between them, so the editor never stalls. After that,
---saved files and edited buffers are rescanned one at a time.
---
---`get(root)` returns what is known right away, maybe still empty. `ready(root, fn)`
---calls `fn` once the first build is done. The `User JavaToolsIndex` autocmd fires
---with `data.root` after every change.
---@brief ]]

local scanner = require('java-tools.java.scanner')
local util = require('java-tools.core.util')

local M = {}

---@class java-tools.index.FileEntry
---@field path string
---@field stamp any mtime or buffer changedtick
---@field file java-tools.java.File

---@class java-tools.index.Index
---@field root string
---@field files table<string, java-tools.index.FileEntry>
---@field built boolean
---@field building boolean
---@field generation integer
---@field waiting fun()[]
---@field model? java-tools.index.Model
---@field model_gen? integer

local indexes = {} ---@type table<string, java-tools.index.Index>

local SLICE_MS = 8

---@param root string
---@return string[]
local function source_dirs(root)
  local project = require('java-tools.core.project')
  local dirs = project.source_dirs(root, 'main')
  vim.list_extend(dirs, project.source_dirs(root, 'test'))

  if #dirs == 0 and util.is_dir(vim.fs.joinpath(root, 'src')) then
    dirs = { vim.fs.joinpath(root, 'src') }
  end

  return dirs
end

---@param idx java-tools.index.Index
local function changed(idx)
  idx.generation = idx.generation + 1
  idx.model = nil

  vim.schedule(function()
    vim.api.nvim_exec_autocmds('User', { pattern = 'JavaToolsIndex', data = { root = idx.root }, modeline = false })
  end)
end

---Scans one file from disk or from its loaded buffer.
---@param idx java-tools.index.Index
---@param path string
---@return boolean changed
local function scan_path(idx, path)
  local buf = vim.fn.bufnr(path)
  local stamp, text

  if buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) then
    stamp = 'b' .. vim.api.nvim_buf_get_changedtick(buf)
    local old = idx.files[path]

    if old and old.stamp == stamp then
      return false
    end

    text = util.buf_text(buf)
  else
    stamp = util.mtime(path)

    if not stamp then
      if idx.files[path] then
        idx.files[path] = nil
        return true
      end

      return false
    end

    local old = idx.files[path]

    if old and old.stamp == stamp then
      return false
    end

    text = util.read_file(path)
  end

  if not text then
    return false
  end

  local ok, file = pcall(scanner.scan, text)

  if ok then
    idx.files[path] = { path = path, stamp = stamp, file = file }
    return true
  end

  return false
end

---Builds the index in time slices.
---@param idx java-tools.index.Index
local function build(idx)
  if idx.building then
    return
  end

  idx.building = true
  local t_start = vim.uv.hrtime()
  local paths = {}

  for _, dir in ipairs(source_dirs(idx.root)) do
    for name, kind in vim.fs.dir(dir, { depth = 40 }) do
      if kind == 'file' and name:match('%.java$') then
        paths[#paths + 1] = vim.fs.joinpath(dir, name)
      end
    end
  end

  local seen = {}

  for _, p in ipairs(paths) do
    seen[p] = true
  end

  for p in pairs(idx.files) do
    if not seen[p] then
      idx.files[p] = nil
    end
  end

  local i = 1
  local any = false

  local function step()
    local t0 = vim.uv.hrtime()

    while i <= #paths do
      if scan_path(idx, paths[i]) then
        any = true
      end

      i = i + 1

      if (vim.uv.hrtime() - t0) / 1e6 > SLICE_MS then
        vim.schedule(step)
        return
      end
    end

    idx.building = false
    idx.built = true
    idx.build_ms = (vim.uv.hrtime() - t_start) / 1e6
    idx.file_count = #paths

    if any then
      changed(idx)
    end

    local waiting = idx.waiting
    idx.waiting = {}

    for _, fn in ipairs(waiting) do
      pcall(fn)
    end
  end

  step()
end

---The index of a project, started on first use.
---@param root string
---@return java-tools.index.Index
function M.get(root)
  local idx = indexes[root]

  if not idx then
    idx = { root = root, files = {}, built = false, building = false, generation = 0, waiting = {} }
    indexes[root] = idx
    build(idx)
  end

  return idx
end

---Calls `fn` once the first build of `root` is done, right away when it is.
---@param root string
---@param fn fun(idx: java-tools.index.Index)
function M.ready(root, fn)
  local idx = M.get(root)

  if idx.built then
    fn(idx)
  else
    table.insert(idx.waiting, function()
      fn(idx)
    end)
  end
end

---Builds the index of `root` synchronously. For tests and commands that need it now.
---@param root string
---@param timeout? integer
---@return java-tools.index.Index
function M.wait(root, timeout)
  local idx = M.get(root)
  vim.wait(timeout or 10000, function()
    return idx.built
  end, 5)
  return idx
end

---Rescans one file, from its buffer when loaded.
---@param path string
function M.update(path)
  for root, idx in pairs(indexes) do
    if vim.startswith(path, root .. '/') and idx.built then
      if scan_path(idx, path) then
        changed(idx)
      end
    end
  end
end

---Rescans every file whose mtime changed and picks up new or deleted ones.
function M.refresh_all()
  for _, idx in pairs(indexes) do
    if idx.built then
      build(idx)
    end
  end
end

local group = vim.api.nvim_create_augroup('java-tools.index', { clear = true })
local pending = {} ---@type table<integer, boolean>

vim.api.nvim_create_autocmd({ 'BufWritePost', 'BufDelete' }, {
  group = group,
  pattern = '*.java',
  callback = function(args)
    M.update(vim.fs.normalize(vim.api.nvim_buf_get_name(args.buf)))
  end,
})

vim.api.nvim_create_autocmd({ 'TextChanged', 'InsertLeave' }, {
  group = group,
  pattern = '*.java',
  callback = function(args)
    local buf = args.buf

    if pending[buf] then
      return
    end

    pending[buf] = true
    vim.defer_fn(function()
      pending[buf] = nil

      if vim.api.nvim_buf_is_valid(buf) then
        M.update(vim.fs.normalize(vim.api.nvim_buf_get_name(buf)))
      end
    end, 500)
  end,
})

vim.api.nvim_create_autocmd({ 'FocusGained', 'ShellCmdPost' }, {
  group = group,
  callback = function()
    M.refresh_all()
  end,
})

---@class java-tools.index.Attribute
---@field name string
---@field type string
---@field target string Element type, simple name. For relations, the target entity.
---@field kind 'id'|'basic'|'relation'|'embedded'|'version'|'transient'
---@field relation? 'ManyToOne'|'OneToMany'|'OneToOne'|'ManyToMany'|'ElementCollection'
---@field mapped_by? string
---@field column? string Column name, or the join column for owning relations.
---@field column_explicit? boolean
---@field nullable? boolean
---@field length? integer
---@field precision? integer
---@field scale? integer
---@field unique? boolean
---@field collection boolean
---@field enum_string? boolean
---@field lob? boolean
---@field generated? string
---@field join_table? string
---@field field java-tools.java.Field
---@field path string
---@field owner string Entity or superclass that declares it.

---@class java-tools.index.Entity
---@field name string JPQL entity name.
---@field class string Simple class name.
---@field qualified string
---@field table string
---@field table_explicit boolean
---@field kind 'entity'|'mapped_superclass'|'embeddable'
---@field attributes java-tools.index.Attribute[] Own and inherited.
---@field by_name table<string, java-tools.index.Attribute>
---@field id? java-tools.index.Attribute
---@field type java-tools.java.Type
---@field path string
---@field file java-tools.java.File
---@field superclass? string

---@class java-tools.index.Mapping
---@field verb string GET, POST, ... or ANY
---@field path string Full path, class prefix included.
---@field method java-tools.java.Method
---@field type java-tools.java.Type
---@field path_file string
---@field rest boolean Returns a body, not a view.
---@field views string[]

---@class java-tools.index.Bean
---@field name string
---@field type string Simple type name.
---@field kind string Component, Service, Repository, Controller, Configuration, Bean, ...
---@field path string
---@field row integer
---@field col integer

---@class java-tools.index.Model
---@field types table<string, { type: java-tools.java.Type, file: java-tools.java.File, path: string }[]> By simple name.
---@field entities table<string, java-tools.index.Entity> By class name.
---@field entity_names table<string, java-tools.index.Entity> By JPQL name.
---@field embeddables table<string, java-tools.index.Entity>
---@field repositories { type: java-tools.java.Type, path: string, entity?: string, id?: string, file: java-tools.java.File }[]
---@field mappings java-tools.index.Mapping[]
---@field controllers { type: java-tools.java.Type, path: string, rest: boolean, prefix: string[] }[]
---@field beans java-tools.index.Bean[]
---@field config_props { prefix: string, type: java-tools.java.Type, path: string, keys: { key: string, field: java-tools.java.Field }[] }[]

local STEREOTYPES = {
  Component = true,
  Service = true,
  Repository = true,
  Controller = true,
  RestController = true,
  Configuration = true,
  ControllerAdvice = true,
  RestControllerAdvice = true,
  SpringBootApplication = true,
  ConfigurationProperties = false,
}

local VERBS = {
  GetMapping = 'GET',
  PostMapping = 'POST',
  PutMapping = 'PUT',
  DeleteMapping = 'DELETE',
  PatchMapping = 'PATCH',
  RequestMapping = 'ANY',
}

local REPO_BASES = {
  Repository = true,
  CrudRepository = true,
  ListCrudRepository = true,
  PagingAndSortingRepository = true,
  ListPagingAndSortingRepository = true,
  JpaRepository = true,
  MongoRepository = true,
  R2dbcRepository = true,
  ReactiveCrudRepository = true,
  JdbcRepository = true,
  RevisionRepository = true,
}

local RELATIONS = { ManyToOne = true, OneToMany = true, OneToOne = true, ManyToMany = true, ElementCollection = true }

---Spring's default physical naming: `orderLine` becomes `order_line`.
---@param name string
---@return string
function M.physical(name)
  return util.snake(name)
end

---@param s string
---@return string
local function kebab(s)
  return (s:gsub('(%l)(%u)', '%1-%2'):gsub('(%u)(%u%l)', '%1-%2'):lower())
end

---@param path_a string
---@param path_b string
---@return string
local function join_paths(path_a, path_b)
  if path_a == '' then
    return path_b ~= '' and path_b or '/'
  end

  if path_b == '' then
    return path_a
  end

  local a = path_a:gsub('/+$', '')
  local b = path_b:gsub('^/*', '/')

  return a .. b
end

---@param field java-tools.java.Field
---@param path string
---@param owner string
---@return java-tools.index.Attribute|nil
local function attribute(field, path, owner)
  local anns = field.annotations

  if field.modifiers.static then
    return nil
  end

  local a = {
    name = field.name,
    type = field.type,
    target = scanner.element(field.type),
    kind = 'basic',
    collection = scanner.is_collection(field.type),
    field = field,
    path = path,
    owner = owner,
  }

  if field.modifiers.transient or scanner.find(anns, 'Transient') then
    a.kind = 'transient'
  end

  if scanner.find(anns, 'Id') or scanner.find(anns, 'EmbeddedId') then
    a.kind = 'id'
  end

  if scanner.find(anns, 'Version') then
    a.kind = 'version'
  end

  if scanner.find(anns, 'Embedded') then
    a.kind = 'embedded'
  end

  local gen = scanner.find(anns, 'GeneratedValue')

  if gen then
    a.generated = scanner.arg_text(gen, 'strategy') or 'AUTO'
  end

  for rel in pairs(RELATIONS) do
    local r = scanner.find(anns, rel)

    if r then
      a.kind = 'relation'
      a.relation = rel
      a.mapped_by = scanner.arg_string(r, 'mappedBy')
      local target_entity = scanner.arg_text(r, 'targetEntity')

      if target_entity then
        a.target = target_entity:gsub('%.class$', ''):match('([%w_$]+)$')
      end
    end
  end

  local col = scanner.find(anns, 'Column')
  local join = scanner.find(anns, 'JoinColumn')

  if a.kind == 'relation' then
    if join and scanner.arg_string(join, 'name') then
      a.column = scanner.arg_string(join, 'name')
      a.column_explicit = true
    elseif (a.relation == 'ManyToOne' or a.relation == 'OneToOne') and not a.mapped_by then
      a.column = M.physical(field.name) .. '_id'
    end

    local jt = scanner.find(anns, 'JoinTable')

    if jt then
      a.join_table = scanner.arg_string(jt, 'name')
    end

    if join then
      local nullable = scanner.arg_text(join, 'nullable')
      a.nullable = nullable ~= 'false'
    end
  elseif a.kind ~= 'transient' and a.kind ~= 'embedded' then
    local name = col and scanner.arg_string(col, 'name')
    a.column = name or M.physical(field.name)
    a.column_explicit = name ~= nil

    if col then
      a.nullable = scanner.arg_text(col, 'nullable') ~= 'false'
      a.unique = scanner.arg_text(col, 'unique') == 'true'
      a.length = tonumber(scanner.arg_text(col, 'length') or '')
      a.precision = tonumber(scanner.arg_text(col, 'precision') or '')
      a.scale = tonumber(scanner.arg_text(col, 'scale') or '')
    end
  end

  if scanner.find(anns, 'NotNull') or scanner.find(anns, 'NonNull') then
    a.nullable = false
  end

  local enumerated = scanner.find(anns, 'Enumerated')

  if enumerated then
    local v = enumerated.args.value and enumerated.args.value.value
    a.enum_string = type(v) == 'string' and v:find('STRING') ~= nil
  end

  if scanner.find(anns, 'Lob') then
    a.lob = true
  end

  return a
end

---@param idx java-tools.index.Index
---@return java-tools.index.Model
local function compute(idx)
  local model = {
    types = {},
    entities = {},
    entity_names = {},
    embeddables = {},
    repositories = {},
    mappings = {},
    controllers = {},
    beans = {},
    config_props = {},
  }

  local entries = {}

  for path, entry in pairs(idx.files) do
    entries[#entries + 1] = entry

    for _, t in ipairs(entry.file.all_types) do
      model.types[t.name] = model.types[t.name] or {}
      table.insert(model.types[t.name], { type = t, file = entry.file, path = path })
    end
  end

  table.sort(entries, function(a, b)
    return a.path < b.path
  end)

  -- Entities, mapped superclasses and embeddables.
  local raw = {}

  for _, entry in ipairs(entries) do
    for _, t in ipairs(entry.file.all_types) do
      local kind

      if scanner.find(t.annotations, 'Entity') then
        kind = 'entity'
      elseif scanner.find(t.annotations, 'MappedSuperclass') then
        kind = 'mapped_superclass'
      elseif scanner.find(t.annotations, 'Embeddable') then
        kind = 'embeddable'
      end

      if kind then
        raw[t.name] = { type = t, kind = kind, path = entry.path, file = entry.file }
      end
    end
  end

  local function own_attributes(r)
    local list = {}

    for _, f in ipairs(r.type.fields) do
      local a = attribute(f, r.path, r.type.name)

      if a then
        list[#list + 1] = a
      end
    end

    return list
  end

  for name, r in pairs(raw) do
    local attrs = {}
    local chain = {}
    local cur = r
    local guard = 0

    while cur and guard < 10 do
      table.insert(chain, 1, cur)
      local sup = cur.type.extends[1] and scanner.simple(cur.type.extends[1])
      cur = sup and raw[sup] or nil
      guard = guard + 1
    end

    for _, c in ipairs(chain) do
      vim.list_extend(attrs, own_attributes(c))
    end

    local t = r.type
    local ent = scanner.find(t.annotations, 'Entity')
    local tbl = scanner.find(t.annotations, 'Table')
    local table_name = tbl and scanner.arg_string(tbl, 'name')
    local e = {
      name = (ent and scanner.arg_string(ent, 'name')) or t.name,
      class = t.name,
      qualified = t.qualified,
      table = table_name or M.physical(t.name),
      table_explicit = table_name ~= nil,
      kind = r.kind,
      attributes = attrs,
      by_name = {},
      type = t,
      path = r.path,
      file = r.file,
      superclass = t.extends[1] and scanner.simple(t.extends[1]),
    }

    for _, a in ipairs(attrs) do
      e.by_name[a.name] = a

      if a.kind == 'id' and not e.id then
        e.id = a
      end
    end

    if r.kind == 'entity' then
      model.entities[name] = e
      model.entity_names[e.name] = e
    elseif r.kind == 'embeddable' then
      model.embeddables[name] = e
    else
      model.embeddables[name] = model.embeddables[name] or nil
      e.abstract = true
      model.entities[name] = model.entities[name] or nil
      model.mapped_superclasses = model.mapped_superclasses or {}
      model.mapped_superclasses[name] = e
    end
  end

  for _, entry in ipairs(entries) do
    for _, t in ipairs(entry.file.all_types) do
      -- Repositories
      if t.kind == 'interface' then
        for _, ext in ipairs(t.extends) do
          local raw_name, args = scanner.type_args(ext)

          if REPO_BASES[scanner.simple(raw_name)] then
            table.insert(model.repositories, {
              type = t,
              path = entry.path,
              file = entry.file,
              entity = args[1] and scanner.simple(args[1]),
              id = args[2] and scanner.simple(args[2]),
            })
            table.insert(model.beans, {
              name = util.lower_first(t.name),
              type = t.name,
              kind = 'Repository',
              path = entry.path,
              row = t.row,
              col = t.col,
            })
            break
          end
        end
      end

      -- Beans from stereotypes
      for _, a in ipairs(t.annotations) do
        if STEREOTYPES[a.name] then
          table.insert(model.beans, {
            name = scanner.arg_string(a, 'value') or util.lower_first(t.name),
            type = t.name,
            kind = a.name,
            path = entry.path,
            row = t.row,
            col = t.col,
          })
          break
        end
      end

      -- @Bean methods
      for _, m in ipairs(t.methods) do
        local b = scanner.find(m.annotations, 'Bean')

        if b and m.type then
          table.insert(model.beans, {
            name = scanner.arg_string(b, 'name') or scanner.arg_string(b, 'value') or m.name,
            type = scanner.simple(m.type),
            kind = 'Bean',
            path = entry.path,
            row = m.row,
            col = m.col,
          })
        end
      end

      -- Controllers and request mappings
      local rest = scanner.find(t.annotations, 'RestController') ~= nil
      local ctrl = rest or scanner.find(t.annotations, 'Controller') ~= nil

      if ctrl then
        local class_rm = scanner.find(t.annotations, 'RequestMapping')
        local prefixes = class_rm and scanner.arg_strings(class_rm, 'value') or {}

        if class_rm and #prefixes == 0 then
          prefixes = scanner.arg_strings(class_rm, 'path')
        end

        if #prefixes == 0 then
          prefixes = { '' }
        end

        local class_body = scanner.find(t.annotations, 'ResponseBody') ~= nil
        table.insert(model.controllers, { type = t, path = entry.path, rest = rest, prefix = prefixes })

        for _, m in ipairs(t.methods) do
          for _, a in ipairs(m.annotations) do
            local verb = VERBS[a.name]

            if verb then
              if verb == 'ANY' then
                local mt = scanner.arg_text(a, 'method')

                if mt then
                  verb = (mt:match('RequestMethod%.(%u+)') or 'ANY')
                end
              end

              local paths = scanner.arg_strings(a, 'value')

              if #paths == 0 then
                paths = scanner.arg_strings(a, 'path')
              end

              if #paths == 0 then
                paths = { '' }
              end

              local method_body = rest or class_body or scanner.find(m.annotations, 'ResponseBody') ~= nil
              local returns_view = not method_body and m.type ~= nil

              for _, pre in ipairs(prefixes) do
                for _, sub in ipairs(paths) do
                  table.insert(model.mappings, {
                    verb = verb,
                    path = join_paths(pre, sub),
                    method = m,
                    type = t,
                    path_file = entry.path,
                    rest = not returns_view,
                    views = returns_view and m.returns or {},
                  })
                end
              end
            end
          end
        end
      end

      -- @ConfigurationProperties
      local cp = scanner.find(t.annotations, 'ConfigurationProperties')

      if cp then
        local prefix = scanner.arg_string(cp, 'prefix') or scanner.arg_string(cp, 'value') or ''
        local keys = {}

        for _, f in ipairs(t.fields) do
          if not f.modifiers.static then
            keys[#keys + 1] = { key = (prefix ~= '' and (prefix .. '.') or '') .. kebab(f.name), field = f }
          end
        end

        table.insert(model.config_props, { prefix = prefix, type = t, path = entry.path, keys = keys })
      end
    end
  end

  table.sort(model.mappings, function(a, b)
    if a.path == b.path then
      return a.verb < b.verb
    end

    return a.path < b.path
  end)

  table.sort(model.beans, function(a, b)
    return a.name < b.name
  end)

  return model
end

---The derived model of a project, recomputed only after a change.
---@param root string
---@return java-tools.index.Model
function M.model(root)
  local idx = M.get(root)

  -- Files added or deleted outside Neovim show up within a few seconds of use. The
  -- refresh only compares mtimes and runs in slices, so it costs nothing visible.
  local now = vim.uv.now()

  if idx.built and not idx.building and now - (idx.checked or 0) > 5000 then
    idx.checked = now
    build(idx)
  end

  if not idx.model or idx.model_gen ~= idx.generation then
    idx.model = compute(idx)
    idx.model_gen = idx.generation
  end

  return idx.model
end

---The model of the project of a buffer.
---@param buf? integer
---@return java-tools.index.Model, string root
function M.model_of(buf)
  local path = vim.api.nvim_buf_get_name(buf or 0)
  local root = require('java-tools.core.jdtls').root(path ~= '' and path or vim.fs.joinpath(vim.fn.getcwd(), 'x'))
  return M.model(root), root
end

---Whether the first build of a project is done.
---@param root string
---@return boolean
function M.is_built(root)
  local idx = indexes[root]
  return idx ~= nil and idx.built
end

---The scanned file at `path`, scanning the buffer if it changed.
---@param path string
---@return java-tools.java.File|nil
function M.file(path)
  for root, idx in pairs(indexes) do
    if vim.startswith(path, root .. '/') then
      if idx.built and scan_path(idx, path) then
        changed(idx)
      end

      local e = idx.files[path]
      return e and e.file
    end
  end

  local text = util.file_text(path)
  return text and scanner.scan(text)
end

---Drops every index. For tests.
function M.reset()
  indexes = {}
end

return M
