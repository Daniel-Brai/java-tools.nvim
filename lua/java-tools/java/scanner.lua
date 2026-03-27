---@mod java-tools.java.scanner Java declaration scanner
---
---@brief [[
---A fast, forgiving Java scanner written in Lua. It needs no parser and copes with
---code that does not compile yet.
---
---`tokenize(text)` gives tokens with byte positions. Comments are dropped, and string
---literals and text blocks keep their raw content, so JPQL and SQL inside them can be
---mapped back to buffer positions.
---
---`scan(text)` gives the package, imports and every type with its annotations,
---fields, methods, record components and enum constants. Method bodies are skipped,
---but what tools need from them is kept: returned string literals (view names) and
---model attributes added with `addAttribute` or `addObject`.
---
---Positions are 0-based rows and byte columns.
---@brief ]]

local M = {}

local byte, sub, find = string.byte, string.sub, string.find

---@class java-tools.java.Token
---@field t 'ident'|'string'|'text'|'char'|'number'|'op'
---@field v string Identifier, operator, or raw string content.
---@field s integer 1-based byte offset of the token.
---@field e integer 1-based byte offset of its last byte.
---@field vs? integer For strings: offset of the first content byte.

local OPS3 = { ['...'] = true, ['>>>'] = false }
local OPS2 = { ['->'] = true, ['::'] = true, ['=='] = true, ['!='] = true, ['<='] = true, ['&&'] = true, ['||'] = true }

---Splits Java source into tokens, dropping whitespace and comments.
---@param text string
---@return java-tools.java.Token[]
function M.tokenize(text)
  local tokens = {}
  local n = #text
  local i = 1
  local count = 0

  while i <= n do
    local c = byte(text, i)

    if c == 32 or c == 9 or c == 10 or c == 13 or c == 12 then
      local _, e = find(text, '^[ \t\r\n\f]+', i)
      i = e + 1
    elseif c == 47 and byte(text, i + 1) == 47 then -- //
      local nl = find(text, '\n', i + 2, true)
      i = nl and nl + 1 or n + 1
    elseif c == 47 and byte(text, i + 1) == 42 then -- /*
      local _, e = find(text, '*/', i + 2, true)
      i = e and e + 1 or n + 1
    elseif c == 34 then -- "
      if sub(text, i, i + 2) == '"""' then
        -- Text block: content starts after the line break that follows the opening quotes.
        local start = find(text, '\n', i + 3, true)
        start = start and start + 1 or i + 3
        local j = start
        local close

        while true do
          local q = find(text, '"""', j, true)

          if not q then
            break
          end

          local bs = 0
          local k = q - 1

          while k >= start and byte(text, k) == 92 do
            bs = bs + 1
            k = k - 1
          end

          if bs % 2 == 0 then
            close = q
            break
          end

          j = q + 1
        end

        local e = close and close + 2 or n
        count = count + 1
        tokens[count] = { t = 'text', v = sub(text, start, (close or n + 1) - 1), s = i, e = e, vs = start }
        i = e + 1
      else
        local j = i + 1

        while j <= n do
          local b = byte(text, j)

          if b == 92 then
            j = j + 2
          elseif b == 34 or b == 10 then
            break
          else
            j = j + 1
          end
        end

        count = count + 1
        tokens[count] = { t = 'string', v = sub(text, i + 1, j - 1), s = i, e = math.min(j, n), vs = i + 1 }
        i = j + 1
      end
    elseif c == 39 then -- '
      local j = i + 1

      while j <= n do
        local b = byte(text, j)

        if b == 92 then
          j = j + 2
        elseif b == 39 or b == 10 then
          break
        else
          j = j + 1
        end
      end

      count = count + 1
      tokens[count] = { t = 'char', v = sub(text, i + 1, j - 1), s = i, e = j }
      i = j + 1
    elseif (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 95 or c == 36 or c >= 128 then
      local _, e = find(text, '^[%w_$\128-\255]+', i)
      count = count + 1
      tokens[count] = { t = 'ident', v = sub(text, i, e), s = i, e = e }
      i = e + 1
    elseif c >= 48 and c <= 57 then
      local _, e = find(text, '^[%w_.]+', i)
      count = count + 1
      tokens[count] = { t = 'number', v = sub(text, i, e), s = i, e = e }
      i = e + 1
    else
      local three = sub(text, i, i + 2)
      local two = sub(text, i, i + 1)
      local v

      if OPS3[three] then
        v = three
      elseif OPS2[two] then
        v = two
      else
        v = sub(text, i, i)
      end

      count = count + 1
      tokens[count] = { t = 'op', v = v, s = i, e = i + #v - 1 }
      i = i + #v
    end
  end

  return tokens
end

---Byte offsets where each line starts, for turning offsets into rows and columns.
---@param text string
---@return integer[]
function M.line_starts(text)
  local starts = { 1 }
  local i = 1

  while true do
    local nl = find(text, '\n', i, true)

    if not nl then
      break
    end

    starts[#starts + 1] = nl + 1
    i = nl + 1
  end

  return starts
end

---0-based row and byte column of a 1-based offset.
---@param starts integer[]
---@param pos integer
---@return integer row, integer col
function M.rc(starts, pos)
  local lo, hi = 1, #starts

  while lo < hi do
    local mid = math.floor((lo + hi + 1) / 2)

    if starts[mid] <= pos then
      lo = mid
    else
      hi = mid - 1
    end
  end

  return lo - 1, pos - starts[lo]
end

---1-based offset of a 0-based row and byte column.
---@param starts integer[]
---@param row integer
---@param col integer
---@return integer
function M.offset(starts, row, col)
  return (starts[row + 1] or starts[#starts]) + col
end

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
---@field returns string[] String literals returned, like view names.
---@field model string[] Names given to addAttribute, addObject or put on a model.

---@class java-tools.java.Type
---@field kind 'class'|'interface'|'enum'|'record'|'annotation'
---@field name string
---@field qualified string package.Outer.Name
---@field annotations java-tools.java.Annotation[]
---@field modifiers table<string, boolean>
---@field extends string[]
---@field implements string[]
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

---Parses Java source.
---@param text string
---@return java-tools.java.File
function M.scan(text)
  local toks = M.tokenize(text)
  local starts = M.line_starts(text)
  local n = #toks
  local p = 1

  local result = { package = nil, imports = {}, static_imports = {}, types = {}, all_types = {} }

  local function tok(k)
    return toks[p + (k or 0)]
  end

  local function is(v, k)
    local t = toks[p + (k or 0)]
    return t ~= nil and t.v == v and (t.t == 'op' or t.t == 'ident')
  end

  local function rowcol(t)
    return M.rc(starts, t.s)
  end

  -- Skips a balanced group starting at the current token (which must be `open`).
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

  -- An annotation argument value, up to a `,` `)` or `}` at depth 0.
  local function parse_value()
    if is('@') then
      p = p + 1
      return { kind = 'annotation', value = parse_annotation() }
    end

    if is('{') then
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
          elseif nx and nx.v == 'new' and toks[p + 2] and toks[p + 2].v == 'ModelAndView' then
            local arg = toks[p + 4]

            if arg and arg.t == 'string' then
              method.returns[#method.returns + 1] = arg.v
            end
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
              }

              while p <= n and not is('{') and not is(';') and not is('}') do
                if is('(') then
                  skip_group('(', ')')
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
      skip_group('<', '>')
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

---The annotation named `name` (simple or qualified), or nil.
---@param anns java-tools.java.Annotation[]|nil
---@param name string
---@return java-tools.java.Annotation|nil
function M.find(anns, name)
  for _, a in ipairs(anns or {}) do
    if a.name == name or a.qualified == name then
      return a
    end
  end
end

---@param anns java-tools.java.Annotation[]|nil
---@param names string[]
---@return java-tools.java.Annotation|nil
function M.find_any(anns, names)
  for _, a in ipairs(anns or {}) do
    for _, name in ipairs(names) do
      if a.name == name then
        return a
      end
    end
  end
end

---A string argument of an annotation. `value` by default.
---@param ann java-tools.java.Annotation|nil
---@param key? string
---@return string|nil
function M.arg_string(ann, key)
  local v = ann and ann.args[key or 'value']

  if not v then
    return nil
  end

  if v.kind == 'string' then
    return v.value
  elseif v.kind == 'array' and v.value[1] and v.value[1].kind == 'string' then
    return v.value[1].value
  end
end

---Every string of an argument, for arrays like `@GetMapping({"/a", "/b"})`.
---@param ann java-tools.java.Annotation|nil
---@param key? string
---@return string[]
function M.arg_strings(ann, key)
  local v = ann and ann.args[key or 'value']

  if not v then
    return {}
  end

  if v.kind == 'string' then
    return { v.value }
  elseif v.kind == 'array' then
    local out = {}

    for _, item in ipairs(v.value) do
      if item.kind == 'string' then
        out[#out + 1] = item.value
      end
    end

    return out
  end

  return {}
end

---The text of a non-string argument, like `FetchType.LAZY` or `true`.
---@param ann java-tools.java.Annotation|nil
---@param key string
---@return string|nil
function M.arg_text(ann, key)
  local v = ann and ann.args[key]

  if v and v.kind == 'expr' then
    return v.value
  elseif v and v.kind == 'array' then
    local parts = {}

    for _, item in ipairs(v.value) do
      parts[#parts + 1] = item.kind == 'expr' and item.value or tostring(item.value)
    end

    return table.concat(parts, ',')
  end
end

---Splits a type into its raw name and type arguments: `Map<String, List<Job>>` gives
---`Map` and `{ 'String', 'List<Job>' }`.
---@param ty string
---@return string raw, string[] args
function M.type_args(ty)
  local raw = ty:match('^([%w_.$]+)') or ty
  local open = ty:find('<', 1, true)

  if not open then
    return raw, {}
  end

  local inner = ty:sub(open + 1, (ty:find('>[^>]*$') or #ty + 1) - 1)
  local args, depth, cur = {}, 0, {}

  for ch in inner:gmatch('.') do
    if ch == '<' then
      depth = depth + 1
    elseif ch == '>' then
      depth = depth - 1
    end

    if ch == ',' and depth == 0 then
      args[#args + 1] = vim.trim(table.concat(cur))
      cur = {}
    else
      cur[#cur + 1] = ch
    end
  end

  if #cur > 0 then
    args[#args + 1] = vim.trim(table.concat(cur))
  end

  return raw, args
end

---Simple name of a possibly qualified, generic or array type: `java.util.List<Job>[]` gives `List`.
---@param ty string
---@return string
function M.simple(ty)
  local raw = ty:match('^([%w_.$]+)') or ty
  return raw:match('([%w_$]+)$') or raw
end

---The element type of a collection, array or Optional; the type itself otherwise.
---@param ty string
---@return string
function M.element(ty)
  local raw, args = M.type_args(ty)
  local s = M.simple(raw)

  if ty:match('%[%]$') then
    return M.simple(ty:gsub('%[%]$', ''))
  end

  if
    (s == 'List' or s == 'Set' or s == 'Collection' or s == 'SortedSet' or s == 'Optional' or s == 'Iterable')
    and args[1]
  then
    return M.simple(args[1])
  end

  if s == 'Map' and args[2] then
    return M.simple(args[2])
  end

  return s
end

---Whether a type is a collection (for to-many relations).
---@param ty string
---@return boolean
function M.is_collection(ty)
  local s = M.simple(ty)
  return s == 'List' or s == 'Set' or s == 'Collection' or s == 'SortedSet' or s == 'Map' or ty:match('%[%]$') ~= nil
end

return M
