-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local scanner = require('java-tools.java.scanner')
local repositories = require('java-tools.java.index.repositories')
local queries = require('java-tools.tools.jpa.queries')

local fixture = require('spec.support.fixture')

local DIR = 'spec/fixtures/repositories/src/main/java/app/'

local function source(name)
  return fixture.text('repositories/src/main/java/app/' .. name .. '.java')
end

---Repositories of the fixture, by name.
local function found()
  local entries = {}

  for name in vim.fs.dir(DIR) do
    entries[#entries + 1] = { path = DIR .. name, file = scanner.scan(source((name:gsub('%.java$', '')))) }
  end

  local out = {}

  for _, r in ipairs(repositories.find(entries)) do
    out[r.type.name] = r
  end

  return out
end

describe('Spring Data repositories', function()
  local repos = found()

  it('skips interfaces that reach no Spring Data interface, even through a cycle', function()
    assert.is_nil(repos.Listener)
    assert.is_nil(repos.Cycle)
    assert.is_nil(repos.Loop)
  end)

  it('treats @NoRepositoryBean interfaces as bases, never repositories', function()
    assert.is_nil(repos.BaseRepository)
    assert.is_nil(repos.BookBase)
  end)

  it('follows a generic base of the project to the entity and id', function()
    local r = repos.BookRepository

    assert.truthy(r, vim.inspect(vim.tbl_keys(repos)))
    assert.equal('Book', r.entity)
    assert.equal('Long', r.id)
    assert.is_false(r.reactive)
  end)

  it('inherits the entity a base fixes', function()
    assert.equal('Book', repos.ArchiveRepository.entity)
    assert.equal('Long', repos.ArchiveRepository.id)
  end)

  it('reads @RepositoryDefinition when there is no base', function()
    assert.equal('Book', repos.AuditRepository.entity)
    assert.equal('Long', repos.AuditRepository.id)
  end)

  it('knows the other stores and which of them are reactive', function()
    assert.is_false(repos.SearchRepository.reactive)
    assert.is_true(repos.ReviewRepository.reactive)
    assert.is_true(repos.LedgerRepository.reactive)
    assert.equal('Review', repos.ReviewRepository.entity)
  end)
end)

describe('@Query of other stores', function()
  it('leaves a MongoDB query alone instead of reading it as JPQL', function()
    assert.same({}, queries.find(source('ReviewRepository')))
  end)

  it('reads an R2DBC query as SQL', function()
    local q = queries.find(source('LedgerRepository'))[1]

    assert.truthy(q)
    assert.is_true(q.native)
  end)
end)
