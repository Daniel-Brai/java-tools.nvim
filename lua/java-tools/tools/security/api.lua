---@mod java-tools.tools.security.api API use in a security configuration
---
---@brief [[
---Calls the Spring Security reference marks as deprecated or removed, CSRF turned off,
---and role names that make hasRole() fail at startup.
---
---  authorizeRequests, antMatchers, mvcMatchers, regexMatchers and
---  WebSecurityConfigurerAdapter were removed in 6.0:
---  https://docs.spring.io/spring-security/reference/6.0/migration/servlet/config.html
---  and() and configurers called without a Customizer were deprecated in 6.1 and removed
---  in 7.0: https://docs.spring.io/spring-security/reference/migration-7/configuration.html
---  @EnableGlobalMethodSecurity gave way to @EnableMethodSecurity:
---  https://docs.spring.io/spring-security/reference/servlet/authorization/method-security.html
---  When CSRF can be off:
---  https://docs.spring.io/spring-security/reference/features/exploits/csrf.html#csrf-when
---@brief ]]

local rules = require('java-tools.tools.security.rules')

local M = {}

local ERROR, WARN, INFO = 1, 2, 3
local DEPRECATED = 2

-- Configurers of HttpSecurity that take a Customizer since 6.1.
local CONFIGURERS = {
  authorizeHttpRequests = true,
  cors = true,
  csrf = true,
  exceptionHandling = true,
  formLogin = true,
  frameOptions = true,
  headers = true,
  httpBasic = true,
  jwt = true,
  logout = true,
  oauth2Login = true,
  oauth2ResourceServer = true,
  rememberMe = true,
  requiresChannel = true,
  sessionManagement = true,
}

local RENAMED_MATCHERS = { antMatchers = true, mvcMatchers = true }

---@param toks java-tools.java.Token[]
---@param i integer
---@param ... string
local function at(toks, i, ...)
  for k, v in ipairs { ... } do
    local t = toks[i + k - 1]

    if not t or t.v ~= v then
      return false
    end
  end

  return true
end

---An edit that renames the token.
---@param t java-tools.java.Token
---@param name string
local function rename(t, name)
  return { s = t.s, e = t.e + 1, text = name }
end

---Whether a file configures HttpSecurity or ServerHttpSecurity.
---@param text string
local function configures_http(text)
  return text:find('HttpSecurity', 1, true) ~= nil
end

---Whether an authorizeRequests block passes a string to access(), which
---authorizeHttpRequests doesn't take.
---@param blocks java-tools.security.Block[]
---@param call java-tools.java.Token
local function uses_string_access(blocks, call)
  for _, block in ipairs(blocks) do
    if block.call == call then
      for _, rule in ipairs(block.rules) do
        if rule.access and rule.access.v == 'access' and #rule.access_args > 0 then
          return true
        end
      end
    end
  end

  return false
end

---Whether the configurer call at i turns it off: csrf(AbstractHttpConfigurer::disable),
---csrf(c -> c.disable()) or csrf().disable().
---@param toks java-tools.java.Token[]
---@param i integer
local function disabled(toks, i)
  local close = rules.close(toks, i + 1)

  if not close then
    return false
  end

  for k = i + 2, close - 1 do
    if toks[k].v == 'disable' then
      return true
    end
  end

  return close == i + 2 and at(toks, close + 1, '.', 'disable')
end

-- Logins that leave a session cookie in the browser.
local BROWSER_LOGINS = { formLogin = true, oauth2Login = true, rememberMe = true, saml2Login = true }

---How CSRF being off reads in this file, or nil when it's off for a stateless API.
---@param text string
---@param toks java-tools.java.Token[]
---@return integer|nil severity, string|nil message
local function csrf_verdict(text, toks)
  for i, t in ipairs(toks) do
    if t.t == 'ident' and BROWSER_LOGINS[t.v] and at(toks, i + 1, '(') and not disabled(toks, i) then
      return WARN,
        ('CSRF protection is off, but %s() logs users in through the browser, so the session cookie goes with every request and a forged form on another site can act as them. Turn it off only for stateless APIs that take a token in a header.'):format(
          t.v
        )
    end
  end

  if text:find('STATELESS', 1, true) or text:find('oauth2ResourceServer', 1, true) then
    return nil
  end

  return INFO,
    'CSRF protection is off. That is fine for a stateless API that takes a token in a header, like a JWT. If browsers log in with a session cookie, keep it on.'
end

---Problems with the API a file uses.
---@param text string
---@param toks java-tools.java.Token[]
---@return java-tools.security.Problem[]
function M.check(text, toks)
  local out = {}
  local http = configures_http(text)
  local blocks

  local function push(p)
    out[#out + 1] = p
  end

  for i, t in ipairs(toks) do
    local dot_call = t.t == 'ident' and toks[i - 1] and toks[i - 1].v == '.' and at(toks, i + 1, '(')

    if t.v == 'authorizeRequests' and at(toks, i + 1, '(') then
      blocks = blocks or rules.find(text, toks)
      push {
        s = t.s,
        e = t.e,
        severity = WARN,
        tags = { DEPRECATED },
        code = 'security.deprecated',
        message = 'authorizeRequests() was removed in Spring Security 6.0. Use authorizeHttpRequests(), which checks every request, error and forward dispatches included.',
        fix = not uses_string_access(blocks, t)
            and { title = 'Use authorizeHttpRequests', edits = { rename(t, 'authorizeHttpRequests') } }
          or nil,
      }
    elseif dot_call and RENAMED_MATCHERS[t.v] then
      push {
        s = t.s,
        e = t.e,
        severity = WARN,
        tags = { DEPRECATED },
        code = 'security.deprecated',
        message = ('%s() was removed in Spring Security 6.0. Use requestMatchers(), which picks the MVC or Ant matcher for you.'):format(
          t.v
        ),
        fix = { title = 'Use requestMatchers', edits = { rename(t, 'requestMatchers') } },
      }
    elseif dot_call and t.v == 'regexMatchers' then
      push {
        s = t.s,
        e = t.e,
        severity = WARN,
        tags = { DEPRECATED },
        code = 'security.deprecated',
        message = 'regexMatchers() was removed in Spring Security 6.0. Use requestMatchers(RegexRequestMatcher.regexMatcher("...")).',
      }
    elseif t.v == 'WebSecurityConfigurerAdapter' and toks[i - 1] and toks[i - 1].v == 'extends' then
      push {
        s = t.s,
        e = t.e,
        severity = ERROR,
        tags = { DEPRECATED },
        code = 'security.deprecated',
        message = 'WebSecurityConfigurerAdapter was removed in Spring Security 6.0. Declare a SecurityFilterChain @Bean that takes HttpSecurity instead.',
      }
    elseif t.v == 'EnableGlobalMethodSecurity' and toks[i - 1] and toks[i - 1].v == '@' then
      local edits = {}

      for _, x in ipairs(toks) do
        if x.t == 'ident' and x.v == 'EnableGlobalMethodSecurity' then
          edits[#edits + 1] = rename(x, 'EnableMethodSecurity')
        end
      end

      push {
        s = toks[i - 1].s,
        e = t.e,
        severity = WARN,
        tags = { DEPRECATED },
        code = 'security.deprecated',
        message = '@EnableGlobalMethodSecurity is deprecated. Use @EnableMethodSecurity, which turns on @PreAuthorize and @PostAuthorize by default.',
        fix = { title = 'Use @EnableMethodSecurity', edits = edits },
      }
    elseif http and dot_call and t.v == 'and' and at(toks, i + 1, '(', ')') then
      push {
        s = t.s,
        e = toks[i + 2].e,
        severity = WARN,
        tags = { DEPRECATED },
        code = 'security.deprecated',
        message = 'and() is deprecated since Spring Security 6.1 and removed in 7.0. Give each configurer a lambda, like http.csrf(csrf -> ...), and no and() is needed.',
      }
    elseif http and dot_call and CONFIGURERS[t.v] and at(toks, i + 1, '(', ')') then
      local fix

      if at(toks, i + 3, '.', 'disable', '(', ')') then
        fix = {
          title = ('Use %s(c -> c.disable())'):format(t.v),
          edits = { { s = t.s, e = toks[i + 6].e + 1, text = t.v .. '(c -> c.disable())' } },
        }
      end

      push {
        s = t.s,
        e = toks[i + 2].e,
        severity = WARN,
        tags = { DEPRECATED },
        code = 'security.deprecated',
        message = ('%s() without a Customizer is deprecated since Spring Security 6.1 and removed in 7.0. Pass one, like %s(Customizer.withDefaults()) or %s(c -> ...).'):format(
          t.v,
          t.v,
          t.v
        ),
        fix = fix,
      }
    end

    if http and t.v == 'csrf' and at(toks, i + 1, '(') and disabled(toks, i) then
      local severity, message = csrf_verdict(text, toks)

      if severity then
        push { s = t.s, e = t.e, severity = severity, code = 'security.csrf-disabled', message = message }
      end
    end

    if dot_call and (t.v == 'hasRole' or t.v == 'hasAnyRole') then
      local close = rules.close(toks, i + 1) or i

      for k = i + 2, close - 1 do
        local arg = toks[k]
        local bare = arg.t == 'string' and arg.v:match('^ROLE_(.+)$')

        if bare then
          push {
            s = arg.s,
            e = arg.e,
            severity = ERROR,
            code = 'security.role-prefix',
            message = ("%s() adds ROLE_ itself and rejects a role that already has it, so the app fails to start. Write '%s', or use hasAuthority('%s')."):format(
              t.v,
              bare,
              arg.v
            ),
            fix = { title = ("Change to '%s'"):format(bare), edits = { { s = arg.vs, e = arg.vs + 5, text = '' } } },
          }
        end
      end
    end
  end

  return out
end

return M
