---@mod java-tools.java.scanner.parse Java declaration parser
---
---@brief [[
---Turns tokens into the package, imports and types of a file. The parser state is shared
---by closures inside `scan`, so one call reads one file without threading state around.
---@brief ]]

local tokens = require('java-tools.java.scanner.tokens')

local tokenize, line_starts, rc = tokens.tokenize, tokens.line_starts, tokens.rc

local M = {}

local MODIFIERS = {
  public = true,
  protected = true,
  private = true,
  static = true,
  final = true,
  abstract = true,
  native = true,
  synchronized = true,
  transient = true,
  volatile = true,
  strictfp = true,
  default = true,
  sealed = true,
  ['non-sealed'] = true,
}

-- How deep annotations may nest in each other, like `@A(@B(@C))`. Real code stops at a few.
local MAX_NESTING = 32

local TYPE_KW = { class = true, interface = true, enum = true, record = true }

---@class java-tools.java.Value
---@field kind 'string'|'expr'|'array'|'annotation'
---@field value any string for string and expr, list for array, Annotation for annotation
---@field strings? java-tools.java.Token[] String tokens that make up a string value.
---@field dynamic? boolean The string mixes in non-literal parts.

---@class java-tools.java.Annotation
---@field name string Simple name, like `Query`.
---@field qualified string As written, like `jakarta.persistence.Entity` or `Entity`.
---@field args table<string, java-tools.java.Value>
---@field s integer
---@field e integer
---@field row integer
---@field col integer

---@class java-tools.java.Field
---@field name string
---@field type string
---@field annotations java-tools.java.Annotation[]
---@field modifiers table<string, boolean>
---@field row integer
---@field col integer
---@field s integer

---@class java-tools.java.Method
---@field name string
---@field type string|nil Return type. Nil for constructors.
---@field params { name: string, type: string, annotations: java-tools.java.Annotation[] }[]
---@field annotations java-tools.java.Annotation[]
---@field modifiers table<string, boolean>
---@field constructor boolean
---@field row integer
---@field col integer
---@field s integer
---@field body_s? integer
---@field body_e? integer
---@field throws string[] Exceptions in the `throws` clause.
---@field returns string[] String literals returned, like view names.
---@field model string[] Names given to addAttribute, addObject or put on a model.
---@field unnamed_model? string[] Expressions given to addAttribute or addObject without a name.

---@class java-tools.java.Type
---@field kind 'class'|'interface'|'enum'|'record'|'annotation'
---@field name string
---@field qualified string package.Outer.Name
---@field annotations java-tools.java.Annotation[]
---@field modifiers table<string, boolean>
---@field extends string[]
---@field implements string[]
---@field generics? string[] Names of the type parameters, as in `<T, ID>`.
---@field fields java-tools.java.Field[]
---@field methods java-tools.java.Method[]
---@field components java-tools.java.Field[] Record components.
---@field constants string[] Enum constants.
---@field types java-tools.java.Type[] Nested types.
---@field outer? string
---@field row integer
---@field col integer
---@field s integer
---@field e integer

---@class java-tools.java.File
---@field package string|nil
---@field imports string[]
---@field static_imports string[]
---@field types java-tools.java.Type[] Top-level types.
---@field all_types java-tools.java.Type[] Every type, nested ones too.

---Parses Java source. Tokens and line starts that were already made for `text` can be
---handed in to save making them again.
---@param text string
---@param made_tokens? java-tools.java.Token[]
---@param line_offsets? integer[]
---@return java-tools.java.File
function M.scan(text, made_tokens, line_offsets)
  local toks = made_tokens or tokenize(text)
  local starts = line_offsets or line_starts(text)
  local n = #toks
  local p = 1
  local nesting = 0

  local result = { package = nil, imports = {}, static_imports = {}, types = {}, all_types = {} }

  local function is(v, k)
    local t = toks[p + (k or 0)]
    return t ~= nil and t.v == v and (t.t == 'op' or t.t == 'ident')
  end

  local function rowcol(t)
    return rc(starts, t.s)
  end

  -- Skips a balanced group starting at the current token (which must be `open`).
  ---Names of the type parameters between `<` at token `from` and the token before `to`,
  ---so `<T extends Base<T>, ID>` gives T and ID.
  local function type_params(from, to)
    local names, depth = {}, 0

    for i = from, to - 1 do
      local t, before = toks[i], toks[i - 1]

      if t.t == 'op' and t.v == '<' then
        depth = depth + 1
      elseif t.t == 'op' and t.v == '>' then
        depth = depth - 1
      elseif depth == 1 and t.t == 'ident' and (before.v == '<' or before.v == ',') then
        names[#names + 1] = t.v
      end
    end

    return names
  end

  local function skip_group(open, close)
    local depth = 0

    while p <= n do
      local t = toks[p]

      if t.t == 'op' then
        if t.v == open then
          depth = depth + 1
        elseif t.v == close then
          depth = depth - 1

          if depth == 0 then
            p = p + 1
            return
          end
        end
      end

      p = p + 1
    end
  end

  local function qualified_name()
    local parts = {}

    while p <= n and toks[p].t == 'ident' do
      parts[#parts + 1] = toks[p].v
      p = p + 1

      if is('.') and toks[p + 1] and toks[p + 1].t == 'ident' then
        p = p + 1
      else
        break
      end
    end

    return table.concat(parts, '.')
  end

  local parse_annotation
  local parse_value

  -- An annotation or an array as a value, which may hold more of the same.
  local function parse_group()
    if is('@') then
      p = p + 1
      return { kind = 'annotation', value = parse_annotation() }
    end

    p = p + 1
    local items = {}

    while p <= n and not is('}') do
      if is(',') then
        p = p + 1
      else
        local before = p
        items[#items + 1] = parse_value()

        if p == before then
          p = p + 1
        end
      end
    end

    p = p + 1

    return { kind = 'array', value = items }
  end

  -- An annotation argument value, up to a `,` `)` or `}` at depth 0. Groups nested deeper
  -- than a real program writes them are read as plain text, so a pile of `@A(` or `{`
  -- cannot overflow the stack.
  parse_value = function()
    if nesting < MAX_NESTING and (is('@') or is('{')) then
      nesting = nesting + 1
      local value = parse_group()
      nesting = nesting - 1

      return value
    end

    local strings = {}
    local parts = {}
    local dynamic = false
    local depth = 0
    local prev

    while p <= n do
      local t = toks[p]

      -- Two values in a row with no operator between: the annotation was never closed.
      if depth == 0 and prev and prev.t ~= 'op' and t.t ~= 'op' and not (prev.t == 'ident' and prev.v == 'new') then
        break
      end

      prev = t

      if t.t == 'op' then
        if t.v == '(' or t.v == '[' or t.v == '{' then
          depth = depth + 1
        elseif t.v == ')' or t.v == ']' or t.v == '}' then
          if depth == 0 then
            break
          end

          depth = depth - 1
        elseif t.v == ',' and depth == 0 then
          break
        elseif t.v == ';' then
          break
        end
      end

      if t.t == 'string' or t.t == 'text' then
        strings[#strings + 1] = t
      elseif not (t.t == 'op' and t.v == '+') then
        dynamic = true
      end

      parts[#parts + 1] = t.v
      p = p + 1
    end

    if #strings > 0 then
      local vals = {}

      for i, s in ipairs(strings) do
        vals[i] = s.v
      end

      return { kind = 'string', value = table.concat(vals), strings = strings, dynamic = dynamic or nil }
    end

    return { kind = 'expr', value = table.concat(parts, '') }
  end

  ---@return java-tools.java.Annotation
  parse_annotation = function()
    local start = toks[p - 1]
    local qualified = qualified_name()
    local row, col = rowcol(start)
    local ann = {
      qualified = qualified,
      name = qualified:match('([^.]+)$') or qualified,
      args = {},
      s = start.s,
      e = start.e,
      row = row,
      col = col,
    }

    if is('(') then
      p = p + 1

      if not is(')') then
        if toks[p] and toks[p].t == 'ident' and is('=', 1) then
          -- `;` ends a broken annotation, so one missing `)` doesn't swallow the class.
          while p <= n and not is(')') and not is(';') do
            if toks[p].t == 'ident' and is('=', 1) then
              local key = toks[p].v
              p = p + 2
              ann.args[key] = parse_value()

              if not is(',') then
                break
              end
            else
              p = p + 1
            end
          end
        else
          ann.args.value = parse_value()
        end
      end

      if toks[p] then
        ann.e = toks[p].e
      end

      if is(')') then
        p = p + 1
      end
    elseif toks[p - 1] then
      ann.e = toks[p - 1].e
    end

    return ann
  end

  -- Annotations and modifiers before a declaration.
  local function prefix()
    local anns, mods = {}, {}

    while p <= n do
      local t = toks[p]

      if t.t == 'op' and t.v == '@' and not is('interface', 1) then
        p = p + 1
        anns[#anns + 1] = parse_annotation()
      elseif t.t == 'ident' and MODIFIERS[t.v] then
        mods[t.v] = true
        p = p + 1
      elseif t.t == 'ident' and t.v == 'non' and is('-', 1) and is('sealed', 2) then
        mods['non-sealed'] = true
        p = p + 3
      else
        break
      end
    end

    return anns, mods
  end

  -- A type as text: qualified name, type arguments, arrays and varargs.
  local function parse_type()
    local parts = {}

    -- Annotations on the type itself, like @NonNull String.
    while is('@') do
      p = p + 1
      parse_annotation()
    end

    if not (toks[p] and toks[p].t == 'ident') then
      return nil
    end

    parts[#parts + 1] = qualified_name()

    if is('<') then
      local depth = 0
      local prev

      while p <= n do
        local t = toks[p]

        if t.v == '<' and t.t == 'op' then
          depth = depth + 1
        elseif t.v == '>' and t.t == 'op' then
          depth = depth - 1
        elseif t.t == 'op' and (t.v == ';' or t.v == '{' or t.v == '(' or t.v == ')' or t.v == '=') then
          break
        end

        if t.t == 'ident' and prev and prev.t == 'ident' then
          parts[#parts + 1] = ' '
        end

        parts[#parts + 1] = t.v

        if t.v == ',' then
          parts[#parts + 1] = ' '
        end

        prev = t
        p = p + 1

        if depth == 0 then
          break
        end
      end
    end

    while is('[') and is(']', 1) do
      parts[#parts + 1] = '[]'
      p = p + 2
    end

    if is('...') then
      parts[#parts + 1] = '...'
      p = p + 1
    end

    -- A qualified generic like Map.Entry<K, V>.Inner
    if is('.') and toks[p + 1] and toks[p + 1].t == 'ident' then
      p = p + 1
      local rest = parse_type()

      if rest then
        parts[#parts + 1] = '.' .. rest
      end
    end

    return table.concat(parts)
  end

  local function type_list()
    local list = {}

    repeat
      if is(',') then
        p = p + 1
      end

      local t = parse_type()

      if t then
        list[#list + 1] = t
      else
        break
      end
    until not is(',')

    return list
  end

  local function parse_params()
    local params = {}

    if not is('(') then
      return params
    end

    p = p + 1

    while p <= n and not is(')') do
      local anns, mods = prefix()
      local _ = mods
      local t = parse_type()

      if t and toks[p] and toks[p].t == 'ident' then
        params[#params + 1] = { name = toks[p].v, type = t, annotations = anns }
        p = p + 1

        while is('[') and is(']', 1) do
          p = p + 2
        end
      end

      -- Skip to the next parameter.
      local depth = 0

      while p <= n do
        local tk = toks[p]

        if tk.t == 'op' then
          if tk.v == '(' or tk.v == '<' then
            depth = depth + 1
          elseif tk.v == ')' and depth == 0 then
            break
          elseif tk.v == ')' or tk.v == '>' then
            depth = depth - 1
          elseif tk.v == ',' and depth == 0 then
            p = p + 1
            break
          end
        end

        p = p + 1
      end
    end

    p = p + 1

    return params
  end

  -- Skips a method body, keeping returned strings and model attribute names.
  local function scan_body(method)
    local depth = 0
    local first = p

    while p <= n do
      local t = toks[p]

      if t.t == 'op' then
        if t.v == '{' then
          depth = depth + 1
        elseif t.v == '}' then
          depth = depth - 1

          if depth == 0 then
            method.body_s = toks[first].s
            method.body_e = t.e
            p = p + 1
            return
          end
        end
      elseif t.t == 'ident' then
        if t.v == 'return' then
          local nx = toks[p + 1]

          if nx and nx.t == 'string' then
            method.returns[#method.returns + 1] = nx.v
          end
        elseif
          t.v == 'ModelAndView'
          and toks[p - 1]
          and toks[p - 1].v == 'new'
          and toks[p + 1]
          and toks[p + 1].v == '('
        then
          -- The view of a ModelAndView, returned right away or built up first.
          local arg = toks[p + 2]

          if arg and arg.t == 'string' then
            method.returns[#method.returns + 1] = arg.v
          end
        elseif
          (t.v == 'addAttribute' or t.v == 'addObject' or t.v == 'addFlashAttribute')
          and toks[p + 1]
          and toks[p + 1].v == '('
        then
          local arg = toks[p + 2]

          if arg and arg.t == 'string' then
            -- Remember the expression too, so its type can be guessed later.
            local expr = {}
            local k = p + 4

            if toks[p + 3] and toks[p + 3].v == ',' then
              local d = 0

              while k <= n do
                local tk = toks[k]

                if tk.v == '(' then
                  d = d + 1
                elseif tk.v == ')' then
                  if d == 0 then
                    break
                  end

                  d = d - 1
                end

                expr[#expr + 1] = tk.v
                k = k + 1
              end
            end

            method.model[#method.model + 1] = arg.v
            method.model_exprs = method.model_exprs or {}
            method.model_exprs[arg.v] = table.concat(expr, ' ')
          elseif arg then
            -- addObject(owner): Spring names the attribute after the value's type, so
            -- keep the expression for the type to be guessed later.
            local expr, k, d = {}, p + 2, 0

            while k <= n do
              local tk = toks[k]

              if tk.v == '(' then
                d = d + 1
              elseif tk.v == ')' then
                if d == 0 then
                  break
                end

                d = d - 1
              elseif tk.v == ',' and d == 0 then
                expr = nil
                break
              end

              expr[#expr + 1] = tk.v
              k = k + 1
            end

            if expr and #expr > 0 then
              method.unnamed_model = method.unnamed_model or {}
              method.unnamed_model[#method.unnamed_model + 1] = table.concat(expr, ' ')
            end
          end
        elseif t.v == 'setViewName' and toks[p + 2] and toks[p + 2].t == 'string' then
          method.returns[#method.returns + 1] = toks[p + 2].v
        end
      end

      p = p + 1
    end

    method.body_s = toks[first] and toks[first].s
    method.body_e = toks[n] and toks[n].e
  end

  local parse_type_decl

  -- Members of a class body. The current token is the first token after `{`.
  local function parse_body(decl)
    if decl.kind == 'enum' then
      -- Constants come first, up to `;` or the closing brace.
      while p <= n and not is(';') and not is('}') do
        local _ = prefix()
        local t = toks[p]

        if t and t.t == 'ident' then
          decl.constants[#decl.constants + 1] = t.v
          p = p + 1
        end

        if is('(') then
          skip_group('(', ')')
        end

        if is('{') then
          skip_group('{', '}')
        end

        if is(',') then
          p = p + 1
        elseif not is(';') and not is('}') then
          p = p + 1
        end
      end

      if is(';') then
        p = p + 1
      end
    end

    while p <= n and not is('}') do
      local start = p
      local anns, mods = prefix()
      local t = toks[p]

      if not t then
        break
      end

      if t.t == 'op' and t.v == ';' then
        p = p + 1
      elseif t.t == 'op' and t.v == '{' then
        skip_group('{', '}')
      elseif t.t == 'ident' and (TYPE_KW[t.v] and toks[p + 1] and toks[p + 1].t == 'ident') then
        local inner = parse_type_decl(anns, mods, decl)

        if inner then
          decl.types[#decl.types + 1] = inner
        end
      elseif t.t == 'op' and t.v == '@' and is('interface', 1) then
        local inner = parse_type_decl(anns, mods, decl)

        if inner then
          decl.types[#decl.types + 1] = inner
        end
      else
        if is('<') then
          skip_group('<', '>')
        end

        local tk = toks[p]

        if tk and tk.t == 'ident' and tk.v == decl.name and is('(', 1) then
          -- Constructor
          local row, col = rowcol(tk)
          p = p + 1
          local m = {
            name = tk.v,
            constructor = true,
            params = parse_params(),
            annotations = anns,
            modifiers = mods,
            row = row,
            col = col,
            s = tk.s,
            returns = {},
            model = {},
          }

          while p <= n and not is('{') and not is(';') and not is('}') do
            p = p + 1
          end

          if is('{') then
            scan_body(m)
          elseif is(';') then
            p = p + 1
          end

          decl.methods[#decl.methods + 1] = m
        else
          local ty = parse_type()
          local name = toks[p]

          if ty and name and name.t == 'ident' then
            local row, col = rowcol(name)

            if is('(', 1) then
              p = p + 1
              local m = {
                name = name.v,
                type = ty,
                constructor = false,
                params = parse_params(),
                annotations = anns,
                modifiers = mods,
                row = row,
                col = col,
                s = name.s,
                returns = {},
                model = {},
                throws = {},
              }

              while p <= n and not is('{') and not is(';') and not is('}') do
                if is('(') then
                  skip_group('(', ')')
                elseif is('throws') then
                  p = p + 1
                  m.throws = type_list()
                else
                  p = p + 1
                end
              end

              if is('{') then
                scan_body(m)
              elseif is(';') then
                p = p + 1
              end

              decl.methods[#decl.methods + 1] = m
            else
              -- Fields, possibly several in one declaration.
              while true do
                local nm = toks[p]

                if not (nm and nm.t == 'ident') then
                  break
                end

                local r, c = rowcol(nm)
                decl.fields[#decl.fields + 1] = {
                  name = nm.v,
                  type = ty,
                  annotations = anns,
                  modifiers = mods,
                  row = r,
                  col = c,
                  s = nm.s,
                }
                p = p + 1

                while is('[') and is(']', 1) do
                  p = p + 2
                end

                if is('=') then
                  p = p + 1
                  local depth = 0

                  while p <= n do
                    local x = toks[p]

                    if x.t == 'op' then
                      if x.v == '(' or x.v == '{' or x.v == '[' then
                        depth = depth + 1
                      elseif x.v == ')' or x.v == '}' or x.v == ']' then
                        if depth == 0 then
                          break
                        end

                        depth = depth - 1
                      elseif (x.v == ',' or x.v == ';') and depth == 0 then
                        break
                      end
                    end

                    p = p + 1
                  end
                end

                if is(',') then
                  p = p + 1
                else
                  break
                end
              end

              if is(';') then
                p = p + 1
              end
            end
          end
        end
      end

      -- Never stall on code we don't understand.
      if p == start then
        p = p + 1
      end
    end

    if is('}') then
      p = p + 1
    end
  end

  ---@return java-tools.java.Type|nil
  parse_type_decl = function(anns, mods, outer)
    local kw = toks[p]
    local kind = kw.v

    if kind == '@' then
      kind = 'annotation'
      p = p + 2
    else
      p = p + 1
    end

    local name_tok = toks[p]

    if not (name_tok and name_tok.t == 'ident') then
      return nil
    end

    p = p + 1

    local row, col = rowcol(name_tok)
    local prefix_q = outer and outer.qualified or result.package
    local decl = {
      kind = kind,
      name = name_tok.v,
      qualified = prefix_q and (prefix_q .. '.' .. name_tok.v) or name_tok.v,
      annotations = anns,
      modifiers = mods,
      extends = {},
      implements = {},
      fields = {},
      methods = {},
      components = {},
      constants = {},
      types = {},
      outer = outer and outer.qualified,
      row = row,
      col = col,
      s = (anns[1] and anns[1].s) or kw.s,
      e = name_tok.e,
    }

    if is('<') then
      local from = p
      skip_group('<', '>')
      decl.generics = type_params(from, p)
    end

    if kind == 'record' and is('(') then
      for _, prm in ipairs(parse_params()) do
        decl.components[#decl.components + 1] = {
          name = prm.name,
          type = prm.type,
          annotations = prm.annotations,
          modifiers = {},
          row = row,
          col = col,
          s = name_tok.s,
        }
      end
    end

    while p <= n and not is('{') and not is(';') do
      local t = toks[p]

      if t.t == 'ident' and t.v == 'extends' then
        p = p + 1
        decl.extends = type_list()
      elseif t.t == 'ident' and t.v == 'implements' then
        p = p + 1
        decl.implements = type_list()
      elseif t.t == 'ident' and t.v == 'permits' then
        p = p + 1
        type_list()
      else
        p = p + 1
      end
    end

    result.all_types[#result.all_types + 1] = decl

    if is('{') then
      p = p + 1
      parse_body(decl)
    end

    decl.e = toks[p - 1] and toks[p - 1].e or decl.e

    -- Record components are fields too, for tools that only look at fields.
    for _, c in ipairs(decl.components) do
      table.insert(decl.fields, 1, c)
    end

    return decl
  end

  -- File level: package, imports, then types.
  while p <= n do
    local start = p
    local t = toks[p]

    if t.t == 'ident' and t.v == 'package' then
      p = p + 1
      result.package = qualified_name()
    elseif t.t == 'ident' and t.v == 'import' then
      p = p + 1
      local static = false

      if is('static') then
        static = true
        p = p + 1
      end

      local name = qualified_name()

      if is('.') and is('*', 1) then
        name = name .. '.*'
        p = p + 2
      end

      table.insert(static and result.static_imports or result.imports, name)
    else
      local anns, mods = prefix()
      local k = toks[p]

      if k and ((k.t == 'ident' and TYPE_KW[k.v]) or (k.v == '@' and is('interface', 1))) then
        local decl = parse_type_decl(anns, mods, nil)

        if decl then
          result.types[#result.types + 1] = decl
        end
      elseif p == start then
        p = p + 1
      end
    end

    if p == start then
      p = p + 1
    end
  end

  return result
end

return M
