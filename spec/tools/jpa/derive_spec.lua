local support = require('spec.support.jpa')

local PROPERTIES = support.PROPERTIES
local project = support.project

describe('jpql console', function()
  describe('derived methods as JPQL', function()
    local derive = require('java-tools.tools.jpa.console.derive')

    local function jpql(name)
      local root = project(PROPERTIES)
      local model = require('java-tools.java.index').model(root)
      local d, err = derive.jpql(model, model.entities.Book, name)

      return d and d.jpql or err, d
    end

    it('reads operators, ignore case and order', function()
      assert.equals(
        "select e from Book e where upper(e.title) like concat(upper(?1), '%') order by e.year desc",
        (jpql('findByTitleStartingWithIgnoreCaseOrderByYearDesc'))
      )
    end)

    it('groups And inside Or the way Spring Data does, and joins a collection path', function()
      assert.equals(
        'select e from Book e where e.shelf.name = ?1 or (e.author = ?2 and e.year between ?3 and ?4)',
        (jpql('findByShelfNameOrAuthorAndYearBetween'))
      )
    end)

    it('counts', function()
      assert.equals('select count(e) from Book e where e.author = ?1', (jpql('countByAuthor')))
    end)

    it('labels the value of each criterion', function()
      local _, d = jpql('findByAuthorContainingAndYearGreaterThan')

      assert.same({ 'author', 'year' }, d.labels)
    end)
  end)
end)
