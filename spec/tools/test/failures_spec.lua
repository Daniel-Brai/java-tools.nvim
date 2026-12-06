local failures = require('java-tools.tools.test.failures')
local fixture = require('spec.support.fixture')
local results = require('java-tools.tools.test.results')
local stub = require('spec.support.stub')
local util = require('java-tools.core.util')

---Catches what the actions tell the user, so nothing is shown after the spec ends.
---@param shown string[]
---@return fun() restore
local function catch(shown)
  return stub.stub(util, {
    notify = function(msg)
      table.insert(shown, msg)
    end,
  })
end

local function trace(name)
  return fixture.lines('test/failures/' .. name)
end

describe('stepping between failed tests', function()
  it('finds nothing when there are no failures', function()
    assert.is_nil(failures.step({}, 5, 1, 1))
    assert.is_nil(failures.step({}, 5, -1, 1))
  end)

  it('finds nothing past the last failure or before the first', function()
    assert.is_nil(failures.step({ 3, 8 }, 8, 1, 1))
    assert.is_nil(failures.step({ 3, 8 }, 3, -1, 1))
  end)

  it('steps from a row that is not a failure', function()
    assert.equal(8, failures.step({ 3, 8, 12 }, 5, 1, 1))
    assert.equal(3, failures.step({ 3, 8, 12 }, 5, -1, 1))
  end)

  it('skips failures with a count, stopping at the last one there is', function()
    assert.equal(12, failures.step({ 3, 8, 12 }, 0, 1, 3))
    assert.equal(12, failures.step({ 3, 8, 12 }, 0, 1, 9))
    assert.equal(3, failures.step({ 3, 8, 12 }, 20, -1, 3))
  end)
end)

describe('failed tests of a buffer', function()
  local buf, restore, uncatch, shown

  local function failed(method, row, status)
    local key = results.key('com.acme.CartTest', method)
    results.state[key] = { class = 'com.acme.CartTest', method = method, status = status or 'failed', trace = {} }
    results.locations[key] = {
      uri = vim.uri_from_bufnr(buf),
      range = { start = { line = row, character = 4 }, ['end'] = { line = row, character = 20 } },
    }
  end

  before_each(function()
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. '/CartTest.java')
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, fixture.lines('test/failures/src/test/java/com/acme/CartTest.java'))
    restore = stub.stub(results, { state = {}, locations = {} })
    shown = {}
    uncatch = catch(shown)
  end)

  after_each(function()
    uncatch()
    restore()
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it('has no rows before anything ran', function()
    assert.same({}, failures.rows(buf))
  end)

  it('ignores tests that passed or were skipped', function()
    failed('checkoutWithPrices', 14, 'passed')
    failed('checkoutTwice', 19, 'skipped')

    assert.same({}, failures.rows(buf))
  end)

  it('ignores failures of other files', function()
    failed('checkoutWithPrices', 14)
    local other = results.key('com.acme.OtherTest', 'fails')
    results.state[other] = { status = 'failed' }
    results.locations[other] = { uri = 'file:///elsewhere/OtherTest.java', range = { start = { line = 3 } } }

    assert.same({ 14 }, failures.rows(buf))
  end)

  it('lists the failed tests top to bottom', function()
    failed('checkoutTwice', 19)
    failed('checkoutOfAnEmptyCart', 9)

    assert.same({ 9, 19 }, failures.rows(buf))
  end)

  it('says so when the file has no failed test', function()
    vim.api.nvim_set_current_buf(buf)
    failures.jump(1)

    assert.same({ 'No failed tests in this file' }, shown)
  end)

  it('moves the cursor to the next and previous failure and stays at the ends', function()
    failed('checkoutOfAnEmptyCart', 9)
    failed('checkoutTwice', 19)
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })

    failures.jump(1)
    assert.equal(10, vim.api.nvim_win_get_cursor(0)[1])

    failures.jump(1)
    assert.equal(20, vim.api.nvim_win_get_cursor(0)[1])

    failures.jump(1)
    assert.equal(20, vim.api.nvim_win_get_cursor(0)[1])
    assert.same({ 'No failed tests below' }, shown)

    failures.jump(-1)
    assert.equal(10, vim.api.nvim_win_get_cursor(0)[1])

    failures.jump(-1)
    assert.equal(10, vim.api.nvim_win_get_cursor(0)[1])
    assert.same({ 'No failed tests below', 'No failed tests above' }, shown)
  end)
end)

describe('the project code a failure ran into', function()
  local root

  before_each(function()
    root = fixture.project('test/failures')
  end)

  local function result(name)
    return { class = 'com.acme.CartTest', method = 'checkoutOfAnEmptyCart', status = 'failed', trace = trace(name) }
  end

  it('finds nothing when the failure never left the test', function()
    assert.is_nil(failures.project_frame(result('trace-test-only.txt'), root))
  end)

  it('finds nothing without a trace', function()
    assert.is_nil(failures.project_frame({ class = 'com.acme.CartTest', trace = {} }, root))
  end)

  it('skips library frames and takes the innermost frame of the main sources', function()
    local frame = failures.project_frame(result('trace.txt'), root)

    assert.equal(vim.fs.joinpath(root, 'src/main/java/com/acme/Pricing.java'), frame.file)
    assert.equal(9, frame.line)
  end)

  it('does not take frames of the test sources', function()
    local r = result('trace.txt')
    r.class = 'com.acme.Cart'

    local frame = failures.project_frame(r, root)

    assert.equal(vim.fs.joinpath(root, 'src/main/java/com/acme/Pricing.java'), frame.file)
  end)

  describe('opened from the last run', function()
    local restore, uncatch, shown

    before_each(function()
      shown = {}
      uncatch = catch(shown)
    end)

    local function last_run(r)
      restore = stub.stub(require('java-tools.tools.test.runner'), {
        last = {
          root = root,
          parser = {
            tests = function()
              return { { status = 'passed', trace = {} }, r }
            end,
          },
        },
      })
    end

    after_each(function()
      uncatch()

      if restore then
        restore()
        restore = nil
      end
    end)

    it('opens the file at the line of the frame', function()
      last_run(result('trace.txt'))
      failures.jump_to_source()

      assert.equal(vim.fs.joinpath(root, 'src/main/java/com/acme/Pricing.java'), vim.api.nvim_buf_get_name(0))
      assert.equal(9, vim.api.nvim_win_get_cursor(0)[1])
    end)

    it('stays in the buffer before any test ran', function()
      local before = vim.api.nvim_get_current_buf()
      restore = stub.stub(require('java-tools.tools.test.runner'), { last = false })
      failures.jump_to_source()

      assert.equal(before, vim.api.nvim_get_current_buf())
      assert.same({ 'No failed test to follow' }, shown)
    end)

    it('stays in the buffer when no test failed', function()
      local before = vim.api.nvim_get_current_buf()
      last_run { status = 'passed', trace = {} }
      failures.jump_to_source()

      assert.equal(before, vim.api.nvim_get_current_buf())
      assert.same({ 'No failed test to follow' }, shown)
    end)

    describe('with the cursor in a test', function()
      local test_file, state

      before_each(function()
        test_file = vim.fs.joinpath(root, 'src/test/java/com/acme/CartTest.java')
        vim.cmd.edit(vim.fn.fnameescape(test_file))
        local key = results.key('com.acme.CartTest', 'checkoutOfAnEmptyCart')
        local failed_here = result('trace.txt')
        failed_here.status = 'failed'
        state = stub.stub(results, {
          state = { [key] = failed_here },
          locations = {
            [key] = {
              uri = vim.uri_from_bufnr(0),
              range = { start = { line = 9, character = 4 }, ['end'] = { line = 9, character = 30 } },
            },
          },
        })
        last_run {
          class = 'com.acme.CartTest',
          method = 'other',
          status = 'failed',
          trace = trace('trace-test-only.txt'),
        }
      end)

      after_each(function()
        state()
      end)

      it('follows the failure of the test the cursor is in, not the last one', function()
        vim.api.nvim_win_set_cursor(0, { 11, 8 })
        failures.jump_to_source()

        assert.equal(vim.fs.joinpath(root, 'src/main/java/com/acme/Pricing.java'), vim.api.nvim_buf_get_name(0))
        assert.equal(9, vim.api.nvim_win_get_cursor(0)[1])
        assert.same({}, shown)
      end)

      it('follows the last failure when the cursor is in a test that did not fail', function()
        vim.api.nvim_win_set_cursor(0, { 16, 8 })
        failures.jump_to_source()

        assert.equal(test_file, vim.api.nvim_buf_get_name(0))
        assert.same({ 'The failure never left the test' }, shown)
      end)

      it('follows the last failure when the cursor is outside any method', function()
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
        failures.jump_to_source()

        assert.same({ 'The failure never left the test' }, shown)
      end)
    end)

    it('says when the failure never left the test', function()
      last_run(result('trace-test-only.txt'))
      failures.jump_to_source()

      assert.same({ 'The failure never left the test' }, shown)
    end)
  end)
end)
