local fixture = require('spec.support.fixture')

describe('spec fixtures', function()
  it('fails loudly on a fixture that does not exist', function()
    assert.has_error(function()
      fixture.text('nope/Missing.java')
    end)
  end)

  it('reads a file without its last line break', function()
    local text = fixture.text('repositories/src/main/java/app/BookRepository.java')

    assert.equal('package app;', fixture.lines('repositories/src/main/java/app/BookRepository.java')[1])
    assert.is_nil(text:find('\n$'))
  end)

  it('copies a folder so a spec can change it freely', function()
    local root = fixture.project('repositories')

    assert.equal(1, vim.fn.filereadable(root .. '/src/main/java/app/Book.java'))
    assert.is_nil(root:find('spec/fixtures', 1, true))
  end)
end)
