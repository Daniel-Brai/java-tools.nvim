---@mod java-tools.tools.spring.spel.parser SpEL syntax
---
---@brief [[
---A recursive descent parser for the Spring Expression Language grammar of the
---Spring Framework reference: literals, properties, method calls, operators (symbolic
---and textual), ternary, Elvis `?:`, safe navigation `?.`, selection `.?[]` `.^[]` `.$[]`,
---projection `.![]`, `T()` types, `new`, inline lists and maps, `#variables`,
---`@bean` and `&factoryBean` references, and `${...}` placeholders.
---
---It doesn't build a tree. It collects what the checks, completion and hover need:
---names used on the root object, variables, beans, string arguments of root calls, and
---syntax errors, each with offsets.
---@brief ]]

local lexer = require('java-tools.tools.spring.spel.lexer')

local M = {}

---@class java-tools.spel.Name
---@field name string
---@field s integer
---@field e integer
---@field args? integer Argument count, for calls.

---@class java-tools.spel.Arg
---@field fn string Root function the string is passed to.
---@field index integer 1-based position among the arguments.
---@field tok java-tools.spel.Token

---@class java-tools.spel.Parsed
---@field calls java-tools.spel.Name[] Calls on the root object, like `hasRole('A')`.
---@field props java-tools.spel.Name[] Properties of the root object, like `principal`.
---@field vars java-tools.spel.Name[] `#name` references.
---@field beans java-tools.spel.Name[] `@name` and `&name` references.
---@field strings java-tools.spel.Arg[] String literals passed straight to root calls.
---@field errors { s: integer, e: integer, message: string }[]
---@field tokens java-tools.spel.Token[]

local RELATIONAL = {
  ['=='] = true,
  ['!='] = true,
  ['<'] = true,
  ['<='] = true,
  ['>'] = true,
  ['>='] = true,
  eq = true,
  ne = true,
  lt = true,
  le = true,
  gt = true,
  ge = true,
  instanceof = true,
  matches = true,
  between = true,
}

local Parser = {}
Parser.__index = Parser

function Parser:peek(k)
  return self.toks[self.i + (k or 0)]
end

function Parser:next()
  local t = self.toks[self.i]
  self.i = self.i + 1
  return t
end

---Whether the next token is the operator `v`.
function Parser:at(v)
  local t = self:peek()
  return t ~= nil and t.t == 'op' and t.v == v
end

---Whether the next token is the textual operator `word` (any case).
function Parser:at_word(word)
  return lexer.is_keyword(self:peek(), word)
end

function Parser:error(tok, message)
  -- After a string or placeholder that never closes, the rest of the text is inside
  -- it, so any later error would only repeat the first.
  if self.unclosed then
    return
  end

  local last = self.toks[#self.toks]
  local s = tok and tok.s or (last and last.e + 1) or 1
  local e = tok and tok.e or s

  -- One error per position is enough.
  for _, err in ipairs(self.out.errors) do
    if err.s == s then
      return
    end
  end

  table.insert(self.out.errors, { s = s, e = e, message = message })
end

function Parser:expect(v, message)
  if self:at(v) then
    return self:next()
  end

  self:error(self:peek(), message or ("Expected '" .. v .. "'"))
end

---Arguments of a call after `(`, up to `)`. Records strings passed to a root function.
function Parser:args(fn)
  local count = 0

  if self:at(')') then
    self:next()
    return 0
  end

  while self:peek() do
    count = count + 1
    local first = self:peek()
    local before = self.i
    self:expression()

    -- A lone string literal is something a context may know, like a role name.
    if fn and first.t == 'str' and self.i == before + 1 then
      table.insert(self.out.strings, { fn = fn, index = count, tok = first })
    end

    if self:at(',') then
      self:next()
    else
      break
    end
  end

  self:expect(')', "Missing ')'")

  return count
end

---A qualified name inside T(...) or after new.
function Parser:qualified()
  local parts = {}
  local first = self:peek()

  while self:peek() and self:peek().t == 'ident' do
    table.insert(parts, self:next().v)

    if self:at('.') and self:peek(1) and self:peek(1).t == 'ident' then
      self:next()
    else
      break
    end
  end

  if #parts == 0 then
    self:error(first, 'Expected a type name')
  end

  return table.concat(parts, '.')
end

function Parser:primary()
  local t = self:peek()

  if not t then
    self:error(nil, 'Expression ends too early')
    return
  end

  if t.t == 'num' or t.t == 'placeholder' then
    self:next()

    if t.t == 'placeholder' and t.open then
      self:error(t, "Missing '}' for ${...}")
      self.unclosed = true
    end
  elseif t.t == 'str' then
    self:next()

    if t.open then
      self:error(t, 'String is not closed')
      self.unclosed = true
    end
  elseif t.t == 'bad' then
    self:next()
    self:error(t, ("Unexpected '%s'"):format(t.v))
  elseif t.t == 'var' then
    self:next()
    local name = { name = t.v, s = t.s, e = t.e }

    if self:at('(') then
      self:next()
      name.args = self:args(nil)
    end

    table.insert(self.out.vars, name)
  elseif t.t == 'bean' then
    self:next()
    table.insert(self.out.beans, { name = t.v, s = t.s, e = t.e })
  elseif t.t == 'op' and t.v == '(' then
    self:next()
    self:expression()
    self:expect(')', "Missing ')'")
  elseif t.t == 'op' and t.v == '{' then
    self:inline()
  elseif t.t == 'op' and t.v == '[' then
    -- An indexer on the root object, like Spring Data's ?#{[0]} for the first argument.
    self:next()
    self:expression()
    self:expect(']', "Missing ']'")
  elseif lexer.is_keyword(t, 'true') or lexer.is_keyword(t, 'false') or lexer.is_keyword(t, 'null') then
    self:next()
  elseif lexer.is_keyword(t, 'new') then
    self:next()
    self:qualified()

    if self:at('(') then
      self:next()
      self:args(nil)
    elseif self:at('[') then
      while self:at('[') do
        self:next()

        if not self:at(']') then
          self:expression()
        end

        self:expect(']', "Missing ']'")
      end

      if self:at('{') then
        self:inline()
      end
    end
  elseif t.t == 'ident' and t.v == 'T' and self:peek(1) and self:peek(1).t == 'op' and self:peek(1).v == '(' then
    self:next()
    self:next()
    self:qualified()

    while self:at('[') and self:peek(1) and self:peek(1).v == ']' do
      self:next()
      self:next()
    end

    self:expect(')', "Missing ')' after the type")
  elseif t.t == 'ident' and not lexer.KEYWORDS[t.v:lower()] then
    self:next()

    if self:at('(') then
      self:next()
      local count = self:args(self.scoped == 0 and t.v or nil)

      if self.scoped == 0 then
        table.insert(self.out.calls, { name = t.v, s = t.s, e = t.e, args = count })
      end
    elseif self.scoped == 0 then
      table.insert(self.out.props, { name = t.v, s = t.s, e = t.e })
    end
  else
    self:next()
    self:error(t, ("Unexpected '%s'"):format(t.v))
  end
end

---An inline list `{1, 2}` or map `{a: 1}`, or `{}` and `{:}`.
function Parser:inline()
  self:next()

  if self:at('}') then
    self:next()
    return
  end

  if self:at(':') and self:peek(1) and self:peek(1).v == '}' then
    self:next()
    self:next()
    return
  end

  while self:peek() do
    self:expression()

    if self:at(':') then
      self:next()
      self:expression()
    end

    if self:at(',') then
      self:next()
    else
      break
    end
  end

  self:expect('}', "Missing '}'")
end

function Parser:postfix()
  self:primary()

  while true do
    if self:at('.') or self:at('?.') then
      self:next()
      local name = self:peek()

      if name and name.t == 'ident' then
        self:next()

        if self:at('(') then
          self:next()
          self:args(nil)
        end
      else
        self:error(name, 'Expected a property or method name')
        return
      end
    elseif self:at('[') then
      self:next()
      self:expression()
      self:expect(']', "Missing ']'")
    elseif self:at('.?[') or self:at('.^[') or self:at('.$[') or self:at('.![') then
      -- Names inside refer to each element, not to the root object.
      self:next()
      self.scoped = self.scoped + 1
      self:expression()
      self.scoped = self.scoped - 1
      self:expect(']', "Missing ']'")
    elseif self:at('++') or self:at('--') then
      self:next()
    else
      return
    end
  end
end

function Parser:unary()
  if self:at('!') or self:at('-') or self:at('+') or self:at('++') or self:at('--') or self:at_word('not') then
    self:next()
    return self:unary()
  end

  self:postfix()
end

function Parser:binary(ops, words, operand)
  operand(self)

  while true do
    local t = self:peek()
    local hit = t and ((t.t == 'op' and ops[t.v]) or (t.t == 'ident' and words[t.v:lower()]))

    if not hit then
      return
    end

    self:next()

    if not self:peek() then
      self:error(nil, ("Missing the right side of '%s'"):format(t.v))
      return
    end

    operand(self)
  end
end

function Parser:power()
  self:binary({ ['^'] = true }, {}, Parser.unary)
end

function Parser:multiplicative()
  self:binary({ ['*'] = true, ['/'] = true, ['%'] = true }, { div = true, mod = true }, Parser.power)
end

function Parser:additive()
  self:binary({ ['+'] = true, ['-'] = true }, {}, Parser.multiplicative)
end

function Parser:relational()
  self:additive()
  local t = self:peek()

  if t and ((t.t == 'op' and RELATIONAL[t.v]) or (t.t == 'ident' and RELATIONAL[t.v:lower()])) then
    self:next()

    if not self:peek() then
      self:error(nil, ("Missing the right side of '%s'"):format(t.v))
      return
    end

    self:additive()
  end
end

function Parser:logical_and()
  self:binary({ ['&&'] = true }, { ['and'] = true }, Parser.relational)
end

function Parser:logical_or()
  self:binary({ ['||'] = true }, { ['or'] = true }, Parser.logical_and)
end

function Parser:ternary()
  self:logical_or()

  if self:at('?') then
    self:next()
    self:expression()
    self:expect(':', "Missing ':' of the ternary")
    self:expression()
  elseif self:at('?:') then
    self:next()
    self:ternary()
  end
end

function Parser:expression()
  self:ternary()

  if self:at('=') then
    self:next()
    self:expression()
  end
end

---Parses an expression.
---@param text string
---@return java-tools.spel.Parsed
function M.parse(text)
  local toks = lexer.tokenize(text)
  local out = { calls = {}, props = {}, vars = {}, beans = {}, strings = {}, errors = {}, tokens = toks }
  local p = setmetatable({ toks = toks, i = 1, out = out, scoped = 0 }, Parser)

  if #toks == 0 then
    table.insert(out.errors, { s = 1, e = 1, message = 'Empty expression' })
    return out
  end

  p:expression()

  -- Keep going after a stray token, so names further on still get checked.
  while p:peek() do
    local t = p:next()
    p:error(t, ("Unexpected '%s'"):format(t.v))

    if p:peek() then
      p:expression()
    end
  end

  return out
end

return M
