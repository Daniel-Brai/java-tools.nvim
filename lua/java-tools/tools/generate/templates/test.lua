---@mod java-tools.tools.generate.templates.test the test template
---
---@brief [[
---The source of a new test class. The shape follows what the class under test is: a
---controller slice, a repository slice, a service with Mockito or a plain test.
---@brief ]]

local blocks = require('java-tools.tools.generate.templates.lines')

local header, body, strip = blocks.header, blocks.body, blocks.strip

---@param o java-tools.generate.Opts
---@return string[]
return function(o)
  local subject = o.subject or strip(o.cls, { 'Tests', 'Test', 'IT' })
  local var = subject:sub(1, 1):lower() .. subject:sub(2)
  local kind = o.subject_kind or 'plain'

  -- spring-boot-starter-test ships AssertJ, and organize imports never adds static ones.
  local assertj = o.boot_major and 'static org.assertj.core.api.Assertions.assertThat' or nil

  if kind == 'controller' then
    local lines = header(o, {
      'org.junit.jupiter.api.Test',
      'org.springframework.beans.factory.annotation.Autowired',
      (o.boot_major or 3) >= 4 and 'org.springframework.boot.webmvc.test.autoconfigure.WebMvcTest'
        or 'org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest',
      'org.springframework.test.web.servlet.MockMvc',
      assertj,
    })
    table.insert(lines, '@WebMvcTest(' .. subject .. '.class)')

    return body(lines, 'class ' .. o.cls, {
      '@Autowired',
      'private MockMvc mockMvc;',
      '',
      '@Test',
      'void contextLoads() throws Exception {',
      '}',
    })
  elseif kind == 'repository' then
    local lines = header(o, {
      'org.junit.jupiter.api.Test',
      'org.springframework.beans.factory.annotation.Autowired',
      (o.boot_major or 3) >= 4 and 'org.springframework.boot.data.jpa.test.autoconfigure.DataJpaTest'
        or 'org.springframework.boot.test.autoconfigure.orm.jpa.DataJpaTest',
      assertj,
    })
    table.insert(lines, '@DataJpaTest')

    return body(lines, 'class ' .. o.cls, {
      '@Autowired',
      'private ' .. subject .. ' ' .. var .. ';',
      '',
      '@Test',
      'void savesAndFinds() {',
      '}',
    })
  elseif kind == 'service' then
    local lines = header(o, {
      'org.junit.jupiter.api.Test',
      'org.junit.jupiter.api.extension.ExtendWith',
      'org.mockito.InjectMocks',
      'org.mockito.junit.jupiter.MockitoExtension',
      assertj,
    })
    table.insert(lines, '@ExtendWith(MockitoExtension.class)')

    return body(lines, 'class ' .. o.cls, {
      '@InjectMocks',
      'private ' .. subject .. ' ' .. var .. ';',
      '',
      '@Test',
      'void works() {',
      '}',
    })
  end

  local lines = header(o, { 'org.junit.jupiter.api.Test', 'static org.junit.jupiter.api.Assertions.*' })

  return body(lines, 'class ' .. o.cls, {
    '@Test',
    'void works() {',
    '}',
  })
end
