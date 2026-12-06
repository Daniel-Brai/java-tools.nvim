-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local support = require('spec.support.modern')
local fixture = require('spec.support.fixture')
local imports = require('java-tools.java.imports')

local check, compiles = support.check, support.compiles

---The source after the fix of problem `i` of a rule, with the imports the fix asks for.
---@param rule string
---@param text string
---@param i? integer
---@return string
local function fixed(rule, text, i)
  local fix = check(rule, text, 8)[i or 1].fix

  return imports.add(support.apply(text, fix.edits), fix.imports or {})
end

---Applies the fix of every problem of a rule, which must not overlap.
---@param rule string
---@param text string
---@return string
local function fixed_all(rule, text)
  local edits, names = {}, {}

  for _, p in ipairs(check(rule, text, 8)) do
    vim.list_extend(edits, p.fix.edits)
    vim.list_extend(names, p.fix.imports or {})
  end

  return imports.add(support.apply(text, edits), names)
end

---Whether `text` has `needle` as plain text.
---@param text string
---@param needle string
---@return boolean
local function has(text, needle)
  return text:find(needle, 1, true) ~= nil
end

describe('new Date().getTime()', function()
  local text = fixture.text('modern/time/MillisNow.java')

  it('is not offered below Java 8', function()
    assert.same({}, check('time', text, 7))
  end)

  it('is not offered for java.sql.Date, for a wildcard that could mean it, or when the version is unknown', function()
    assert.same({}, check('time', fixture.text('modern/time/SqlDate.java'), 17))
    assert.same({}, check('time', fixture.text('modern/time/DateWithWildcards.java'), 17))
    assert.same({}, check('time', text, nil))
  end)

  it('becomes currentTimeMillis and drops the import nothing uses anymore', function()
    local problems = check('time', text, 8)

    assert.equal(1, #problems)
    assert.equal('modern.date-millis', problems[1].code)

    local result = fixed('time', text)

    assert.is_true(has(result, 'return System.currentTimeMillis();'))
    assert.is_false(has(result, 'import java.util.Date;'))
    compiles(result, 8)
  end)

  it('keeps the import when more than one fix needs to share it', function()
    local twice = fixture.text('modern/time/MillisNowTwice.java')
    local result = fixed_all('time', twice)

    assert.is_true(has(result, 'return System.currentTimeMillis() - System.currentTimeMillis();'))
    assert.is_true(has(result, 'import java.util.Date;'))
    compiles(result, 8)
  end)

  it('keeps the import while a Date is still used', function()
    local shared = fixture.text('modern/time/MillisNowShared.java')
    local result = fixed('time', shared)

    assert.is_true(has(result, 'System.currentTimeMillis() - created.getTime()'))
    assert.is_true(has(result, 'import java.util.Date;'))
    compiles(result, 8)
  end)
end)

describe('a Date local that becomes an Instant', function()
  local text = fixture.text('modern/time/DateLocals.java')

  it('is not offered below Java 8, for java.sql.Date, or in a JPA entity field', function()
    assert.same({}, check('time', text, 7))
    assert.same({}, support.codes(check('time', fixture.text('modern/time/SqlDate.java'), 17)))
    assert.same({}, check('time', fixture.text('modern/time/JpaEntity.java'), 17))
  end)

  it('is not offered when the date is printed, passed, returned, stored, changed or captured', function()
    assert.same({}, check('time', fixture.text('modern/time/DateRefused.java'), 17))
  end)

  it('is not offered when a name of java.time is already taken by another class', function()
    local other = text:gsub('import java.util.Date;', 'import java.util.Date;\nimport org.joda.time.Instant;')

    assert.same({}, check('time', other, 17))
  end)

  it('converts a date that is only read as milliseconds or compared, and compiles', function()
    local problems = check('time', text, 8)

    assert.equal(4, #problems)
    assert.same(
      { false, false, false, false },
      vim.tbl_map(function(p)
        return p.fix.bulk
      end, problems)
    )

    local result = fixed_all('time', text)

    assert.is_true(has(result, 'Instant start = Instant.ofEpochMilli(since);'))
    assert.is_true(has(result, 'return start.toEpochMilli();'))
    assert.is_true(has(result, 'Instant a = Instant.ofEpochMilli(millis);'))
    assert.is_true(has(result, 'Instant b = Instant.ofEpochMilli(System.currentTimeMillis());'))
    assert.is_true(has(result, 'a.isBefore(b) || b.isAfter(a) || a.equals(b)'))
    assert.is_true(has(result, 'now.compareTo(due) > 0'))
    assert.is_true(has(result, 'final Instant d = Instant.now();'))
    assert.is_true(has(result, 'import java.time.Instant;'))
    compiles(result, 8)
  end)

  it('drops the import of Date when the one fix took its last use', function()
    local result = fixed('time', fixture.text('modern/time/DateSingle.java'))

    assert.is_true(has(result, 'import java.time.Instant;'))
    assert.is_false(has(result, 'import java.util.Date;'))
    compiles(result, 8)
  end)

  it('converts a compared pair together, so one fix never leaves the other a Date', function()
    local problem = check('time', text, 8)[2]
    local result = imports.add(support.apply(text, problem.fix.edits), problem.fix.imports)

    assert.is_true(has(result, 'Instant a = '))
    assert.is_true(has(result, 'Instant b = '))
    assert.is_true(has(result, 'Date start = new Date(since);'))
    assert.is_true(has(result, 'import java.util.Date;'))
    compiles(result, 8)
  end)
end)

describe('a Calendar local that becomes a LocalDateTime or LocalDate', function()
  local text = fixture.text('modern/time/CalendarFields.java')

  it('is not offered below Java 8', function()
    assert.same({}, check('calendar', text, 7))
  end)

  it('is not offered when the calendar is set, added to, read as a date, zoned or passed on', function()
    assert.same({}, check('calendar', fixture.text('modern/time/CalendarRefused.java'), 17))
  end)

  it('reads the same fields from a LocalDateTime and compiles', function()
    local result = fixed('calendar', text)

    assert.is_true(has(result, 'LocalDateTime c = LocalDateTime.now();'))
    assert.is_true(has(result, 'int year = c.getYear();'))
    assert.is_true(has(result, 'int month = c.getMonthValue();'))
    assert.is_true(has(result, 'int zeroBased = c.getMonthValue() - 1;'))
    assert.is_true(has(result, 'int day = c.getDayOfMonth();'))
    assert.is_true(has(result, 'int hour = c.getHour();'))
    assert.is_true(has(result, 'int minute = c.getMinute();'))
    assert.is_true(has(result, 'int second = c.getSecond();'))
    assert.is_true(has(result, 'import java.time.LocalDateTime;'))
    assert.is_false(has(result, 'import java.util.Calendar;'))
    compiles(result, 8)
  end)

  it('uses a LocalDate when only date fields are read, and keeps precedence and week days right', function()
    local dates = fixture.text('modern/time/CalendarDates.java')
    local problems = check('calendar', dates, 8)

    assert.equal(4, #problems)

    local result = fixed_all('calendar', dates)

    assert.is_true(has(result, 'LocalDate today = LocalDate.now();'))
    assert.is_true(has(result, '(today.getMonthValue() - 1) == Calendar.JANUARY'))
    assert.is_true(has(result, '2 * (c.getMonthValue() - 1) + (c.getDayOfWeek().getValue() % 7 + 1)'))
    assert.is_true(has(result, '3 * (c.getMonthValue() - 1) + 1'))
    assert.is_true(has(result, '(c.getMonthValue() - 1) + 1 * 2'))
    assert.is_true(has(result, 'import java.util.Calendar;'))
    compiles(result, 8)
  end)
end)

describe('a SimpleDateFormat that becomes a DateTimeFormatter', function()
  local field = fixture.text('modern/time/FormatterField.java')

  it('is not offered below Java 8, or when Date is java.sql.Date', function()
    assert.same({}, check('formatter', field, 7))
    assert.same({}, check('formatter', fixture.text('modern/time/FormatterSqlDate.java'), 17))
  end)

  it('is not offered when it parses, changes its zone, is passed on, is exposed or takes a locale', function()
    assert.same({}, check('formatter', fixture.text('modern/time/FormatterRefused.java'), 17))
  end)

  it('is not offered for a pattern whose letters mean something else in java.time', function()
    for _, pattern in ipairs { 'YYYY', 'uuuu', 'k', 'K', 'F', 'W', 'w', 'D', 'X', 'L', 'S', 'SS', 'yyyyy', 'MMMMM' } do
      local text = field:gsub('"yyyy%-MM%-dd"', '"' .. pattern .. '"')

      assert.same({}, check('formatter', text, 17), pattern)
    end

    for _, pattern in ipairs { 'yyyy-MM-dd[HH]', "yyyy 'open", 'yyyy#', 'yyyy1', 'ab' } do
      local text = field:gsub('"yyyy%-MM%-dd"', '"' .. pattern .. '"')

      assert.same({}, check('formatter', text, 17), pattern)
    end
  end)

  it('formats a date or the current time and compiles', function()
    local problems = check('formatter', field, 8)

    assert.equal(1, #problems)
    assert.is_truthy(problems[1].message:find('concurrent', 1, true))

    local result = fixed('formatter', field)

    assert.is_true(
      has(result, 'private static final DateTimeFormatter DAY = DateTimeFormatter.ofPattern("yyyy-MM-dd");')
    )
    assert.is_true(has(result, 'DAY.format(Instant.now().atZone(ZoneId.systemDefault()))'))
    assert.is_true(has(result, 'DAY.format(Instant.ofEpochMilli(issued.getTime()).atZone(ZoneId.systemDefault()))'))
    assert.is_true(has(result, 'import java.time.format.DateTimeFormatter;'))
    assert.is_false(has(result, 'import java.text.SimpleDateFormat;'))
    assert.is_true(has(result, 'import java.util.Date;'))
    compiles(result, 8)
  end)

  it('converts a local with quoted text, milliseconds and a zone', function()
    local result = fixed('formatter', fixture.text('modern/time/FormatterLocal.java'))

    assert.is_true(
      has(result, 'DateTimeFormatter f = DateTimeFormatter.ofPattern("EEE, d MMM yyyy HH:mm:ss.SSS z \'local\'");')
    )
    assert.is_true(has(result, 'return f.format(Instant.ofEpochMilli(at.getTime()).atZone(ZoneId.systemDefault()));'))
    compiles(result, 8)
  end)
end)
