local fixture = require('spec.support.fixture')
local util = require('java-tools.core.util')
local wizard = require('spec.support.wizard')

local function folder()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')

  return dir
end

---Whether a folder holds nothing.
local function empty(dir)
  return #vim.fn.readdir(dir) == 0
end

local function contains(list, text)
  return vim.iter(list):any(function(item)
    return item:find(text, 1, true) ~= nil
  end)
end

describe('new Java project wizard', function()
  describe('cancelling', function()
    -- Esc at question k: the answers stop there, and nothing may be written.
    for name, steps in pairs { maven_app_lib = 7, maven_libs_apps = 13 } do
      for k = 0, steps - 1 do
        it(('writes nothing when %s is cancelled at question %d'):format(name, k + 1), function()
          local parent = folder()
          local answers = wizard.answers(wizard.CASES[name], parent)
          local run = wizard.run(vim.list_slice(answers, 1, k))

          assert.is_nil(run.spec)
          assert.is_nil(run.ok)
          assert.are.equal(k + 1, #run.asked)
          assert.is_true(empty(parent))
          assert.are.equal(0, run.wrapper)
          assert.are.same({}, run.errors)
        end)
      end
    end

    it('treats an explicit Esc like running out of answers', function()
      local parent = folder()
      local run = wizard.run { 'Maven', false }

      assert.is_nil(run.spec)
      assert.is_true(empty(parent))
      assert.are.same({ 'Build tool', 'What to create' }, run.asked)
    end)

    it('does not ask the folder before the Java version', function()
      local run = wizard.run(wizard.answers(wizard.CASES.maven_app_lib, folder()))

      assert.are.same({
        'Build tool',
        'What to create',
        'Group id',
        'Base package',
        'Project name',
        'Java version',
        'Create in folder',
      }, run.asked)
    end)
  end)

  describe('a folder that is taken', function()
    it('refuses a folder that exists and is not empty, and writes nothing there', function()
      local parent = folder()
      util.write_file(vim.fs.joinpath(parent, 'shop', 'notes.txt'), 'mine\n')

      local answers = wizard.answers(wizard.CASES.maven_app_lib, parent)
      local run = wizard.run(answers)

      assert.is_nil(run.spec)
      assert.is_true(contains(run.errors, 'already exists and is not empty'))
      assert.is_true(contains(run.errors, vim.fs.joinpath(parent, 'shop')))
      assert.are.same({ 'notes.txt' }, vim.fn.readdir(vim.fs.joinpath(parent, 'shop')))
      assert.are.equal('mine\n', util.read_file(vim.fs.joinpath(parent, 'shop', 'notes.txt')))
      assert.are.equal(0, run.wrapper)
    end)

    it('refuses a file with the project name', function()
      local parent = folder()
      util.write_file(vim.fs.joinpath(parent, 'shop'), 'a file\n')

      local run = wizard.run(wizard.answers(wizard.CASES.maven_app_lib, parent))

      assert.is_nil(run.spec)
      assert.is_true(contains(run.errors, 'already exists'))
    end)

    it('asks for another folder and uses it', function()
      local taken, free = folder(), folder()
      util.write_file(vim.fs.joinpath(taken, 'shop', 'notes.txt'), 'mine\n')

      local answers = wizard.answers(wizard.CASES.maven_app_lib, taken)
      table.insert(answers, free)

      local run = wizard.run(answers)

      assert.is_true(run.ok)
      assert.are.equal(vim.fs.joinpath(free, 'shop'), run.spec.dir)
      assert.is_true(util.exists(vim.fs.joinpath(free, 'shop', 'pom.xml')))
      assert.are.same({ 'notes.txt' }, vim.fn.readdir(vim.fs.joinpath(taken, 'shop')))
    end)

    it('accepts an empty folder', function()
      local parent = folder()
      vim.fn.mkdir(vim.fs.joinpath(parent, 'shop'), 'p')

      local run = wizard.run(wizard.answers(wizard.CASES.maven_app_lib, parent))

      assert.is_true(run.ok)
      assert.is_true(util.exists(vim.fs.joinpath(parent, 'shop', 'pom.xml')))
    end)
  end)

  describe('dependency cycles', function()
    local function libs(a_uses, b_uses)
      return {
        'Maven',
        'Several',
        'com.acme.shop',
        'com.acme.shop',
        'shop',
        'a, b',
        'cli',
        a_uses,
        b_uses,
        { 'a' },
      }
    end

    it('refuses two libraries that use each other and names the circle', function()
      local parent = folder()
      local answers = libs({ 'b' }, { 'a' })
      vim.list_extend(answers, { 'Java 25', parent })

      local run = wizard.run(answers)

      assert.is_nil(run.spec)
      assert.are.equal(1, #run.errors)
      assert.is_true(contains(run.errors, 'a -> b -> a'))
      assert.is_true(contains(run.errors, 'circle'))
      assert.is_true(empty(parent))
      assert.is_false(vim.tbl_contains(run.asked, 'Java version'))
    end)

    it('accepts libraries that use each other in a line', function()
      local parent = folder()
      local answers = libs({ 'b' }, {})
      vim.list_extend(answers, { 'Java 25', parent })

      local run = wizard.run(answers)

      assert.is_true(run.ok)
      assert.are.same(
        { 'b', 'a', 'cli' },
        vim.tbl_map(function(m)
          return m.name
        end, run.spec.modules)
      )
    end)
  end)

  describe('names that are not valid', function()
    it('asks the package again until it is a Java package', function()
      local parent = folder()
      local answers =
        { 'Maven', 'Application', 'com.acme', 'Com.Acme', 'com.acme.class', 'com.acme', 'greeter', 'Java 25', parent }
      local run = wizard.run(answers)

      assert.is_true(run.ok)
      assert.are.equal(2, #run.errors)
      assert.is_true(contains(run.errors, 'Com.Acme is not a package name'))
      assert.is_true(contains(run.errors, 'class is a Java keyword'))
      assert.are.equal('com.acme', run.spec.package)
    end)

    it('writes nothing when the package is never fixed', function()
      local parent = folder()
      local run = wizard.run { 'Maven', 'Application', 'com.acme', '1abc', parent }

      assert.is_nil(run.spec)
      assert.is_true(contains(run.errors, '1abc is not a package name'))
      assert.is_true(empty(parent))
    end)

    it('refuses a group id with capitals or spaces', function()
      local run = wizard.run { 'Maven', 'Application', 'Com.Acme' }

      assert.is_nil(run.spec)
      assert.is_true(contains(run.errors, 'Com.Acme is not a group id'))
    end)

    it('suggests the package from the group, without dashes', function()
      local run = wizard.run { 'Maven', 'Application', 'org.my-team.tools' }

      assert.are.equal('org.myteam.tools', run.defaults['Base package'])
      assert.are.equal('com.example', run.defaults['Group id'])
    end)

    it('refuses a project name with capitals, spaces or leading digits', function()
      for _, bad in ipairs { 'Shop', '2shop', 'my--shop', 'shop-', 'my.shop' } do
        local run = wizard.run { 'Maven', 'Library', 'com.acme', 'com.acme', bad }

        assert.is_nil(run.spec)
        assert.is_true(contains(run.errors, bad .. ' is not a name'), bad)
      end
    end)

    it('refuses a module name that is not a name, and asks the list again', function()
      local run = wizard.run { 'Maven', 'Several', 'com.acme', 'com.acme', 'shop', 'Core, util', 'core, util', false }

      assert.is_nil(run.spec)
      assert.is_true(contains(run.errors, 'Core is not a name'))
      assert.are.equal('Libraries (comma separated, - for none)', run.asked[6])
      assert.are.equal('Libraries (comma separated, - for none)', run.asked[7])
      assert.are.equal('Applications (comma separated, - for none)', run.asked[8])
    end)

    it('refuses two modules with the same name', function()
      local run = wizard.run { 'Maven', 'Several', 'com.acme', 'com.acme', 'shop', 'core, core', 'app', { 'core' } }

      assert.is_nil(run.spec)
      assert.is_true(contains(run.errors, 'Two modules are called core'))
    end)

    it('refuses a library whose class would hide a java.lang type', function()
      local run = wizard.run { 'Maven', 'Library', 'com.acme', 'com.acme', 'string' }

      assert.is_nil(run.spec)
      assert.is_true(contains(run.errors, 'String'))
    end)

    it('refuses a module name that is a Java keyword in a package', function()
      local run = wizard.run { 'Maven', 'Several', 'com.acme', 'com.acme', 'shop', 'new', 'app', { 'new' } }

      assert.is_nil(run.spec)
      assert.is_true(contains(run.errors, 'new is a Java keyword'))
    end)

    it('needs at least one module', function()
      local run = wizard.run { 'Maven', 'Several', 'com.acme', 'com.acme', 'shop', '-', '-' }

      assert.is_nil(run.spec)
      assert.is_true(contains(run.errors, 'at least one library or application'))
    end)
  end)

  describe('the Java version', function()
    it('offers the installed JDKs and defaults to the newest LTS', function()
      local run = wizard.run(wizard.answers(wizard.CASES.maven_app, folder()))

      assert.are.equal(25, run.spec.java)
    end)

    it('takes another installed version', function()
      local answers = wizard.answers(wizard.CASES.maven_app, folder())
      answers[#answers - 1] = 'Java 21'

      assert.are.equal(21, wizard.run(answers).spec.java)
    end)

    it('offers only the installed versions', function()
      local answers = wizard.answers(wizard.CASES.maven_app, folder())
      answers[#answers - 1] = 'Java 8'

      assert.is_nil(wizard.run(answers).spec)
    end)
  end)

  describe('the command', function()
    it('is the first kind and has its own action', function()
      local new = require('java-tools.tools.new')

      assert.is_true(new.KINDS[1][1]:find('Java project', 1, true) ~= nil)
      assert.is_not_nil(new.actions.java)
      assert.are.equal('java', new.actions.project.complete()[1])
    end)
  end)

  describe('a project', function()
    it('is written with the wrapper step and a README that knows about it', function()
      local parent = folder()
      local run = wizard.run(wizard.answers(wizard.CASES.maven_app_lib, parent))

      assert.is_true(run.ok)
      assert.are.equal(1, run.wrapper)
      assert.is_true(util.read_file(vim.fs.joinpath(parent, 'shop', 'README.md')):find('./mvnw verify', 1, true) ~= nil)
    end)

    it('says how to build without a wrapper when there is none', function()
      local parent = folder()
      local run = wizard.run(wizard.answers(wizard.CASES.maven_app_lib, parent), { wrapper = false })
      local readme = util.read_file(vim.fs.joinpath(parent, 'shop', 'README.md'))

      assert.is_true(run.ok)
      assert.is_nil(readme:find('mvnw', 1, true))
      assert.are.equal(fixture.raw('new/maven_app_lib_no_wrapper/README.md'), readme)
    end)

    it('opens the project when it is started from the command', function()
      local parent = folder()
      local run = wizard.run(wizard.answers(wizard.CASES.maven_lib, parent), { start = true, wrapper = false })

      assert.are.equal(vim.fs.joinpath(parent, 'greeter'), run.opened)
    end)
  end)
end)
