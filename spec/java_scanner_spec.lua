-- luassert takes a failure message after the value. The lua-language-server stubs don't know that.
---@diagnostic disable: redundant-parameter

local scanner = require('java-tools.java.scanner')

---@param lines string[]
---@return java-tools.java.File
local function scan(lines)
  return scanner.scan(table.concat(lines, '\n'))
end

describe('the Java scanner', function()
  it('reads the package, imports and an entity with annotated fields', function()
    local f = scan {
      'package com.acme.jobs;',
      '',
      'import jakarta.persistence.*;',
      'import static org.junit.Assert.assertTrue;',
      '',
      '/** A job. */',
      '@Entity',
      '@Table(name = "jobs")',
      'public class Job extends BaseEntity implements Serializable {',
      '    @Id',
      '    @GeneratedValue(strategy = GenerationType.IDENTITY)',
      '    private Long id;',
      '',
      '    @Column(name = "title", nullable = false, length = 120)',
      '    private String title; // the title',
      '',
      '    @ManyToOne(fetch = FetchType.LAZY)',
      '    @JoinColumn(name = "company_id")',
      '    private Company company;',
      '',
      '    @OneToMany(mappedBy = "job")',
      '    private Set<JobApplication> applications = new HashSet<>();',
      '}',
    }

    assert.equal('com.acme.jobs', f.package)
    assert.same({ 'jakarta.persistence.*' }, f.imports)
    assert.same({ 'org.junit.Assert.assertTrue' }, f.static_imports)

    local t = f.types[1]
    assert.equal('Job', t.name)
    assert.equal('com.acme.jobs.Job', t.qualified)
    assert.same({ 'BaseEntity' }, t.extends)
    assert.same({ 'Serializable' }, t.implements)
    assert.equal('jobs', scanner.arg_string(scanner.find(t.annotations, 'Table'), 'name'))

    local names = vim.tbl_map(function(x)
      return x.name
    end, t.fields)
    assert.same({ 'id', 'title', 'company', 'applications' }, names)

    local title = t.fields[2]
    local col = scanner.find(title.annotations, 'Column')
    assert.equal('title', scanner.arg_string(col, 'name'))
    assert.equal('false', scanner.arg_text(col, 'nullable'))
    assert.equal('120', scanner.arg_text(col, 'length'))
    assert.equal(14, title.row)

    assert.equal('Set<JobApplication>', t.fields[4].type)
    assert.equal('JobApplication', scanner.element(t.fields[4].type))
    assert.equal('job', scanner.arg_string(scanner.find(t.fields[4].annotations, 'OneToMany'), 'mappedBy'))
  end)

  it('keeps text blocks and concatenated strings of @Query', function()
    local f = scan {
      'interface UserRepository extends JpaRepository<User, Long> {',
      '    @Query("select u from User u " +',
      '           "where u.email = :email")',
      '    Optional<User> byEmail(String email);',
      '',
      '    @Query(value = """',
      '        select *',
      '        from users',
      '        """, nativeQuery = true)',
      '    List<User> all();',
      '}',
    }

    local t = f.types[1]
    assert.equal('interface', t.kind)
    assert.same({ 'JpaRepository<User, Long>' }, t.extends)

    local q1 = scanner.find(t.methods[1].annotations, 'Query')
    assert.equal('select u from User u where u.email = :email', scanner.arg_string(q1))
    assert.equal(2, #q1.args.value.strings)

    local q2 = scanner.find(t.methods[2].annotations, 'Query')
    assert.truthy(scanner.arg_string(q2):find('from users', 1, true))
    assert.equal('true', scanner.arg_text(q2, 'nativeQuery'))
  end)

  it('reads records, enums, nested types and generic methods', function()
    local f = scan {
      'public record JobDto(Long id, @NotNull String title, List<String> tags) {',
      '    public static <T> T pick(T a, T b) { return a; }',
      '    enum Kind { FULL_TIME("ft"), PART_TIME("pt") { }; Kind(String c) {} }',
      '}',
    }

    local t = f.types[1]
    assert.equal('record', t.kind)
    assert.same(
      { 'id', 'title', 'tags' },
      vim.tbl_map(function(x)
        return x.name
      end, t.components)
    )
    assert.equal('pick', t.methods[1].name)
    assert.equal('T', t.methods[1].type)

    local kind = t.types[1]
    assert.equal('enum', kind.kind)
    assert.same({ 'FULL_TIME', 'PART_TIME' }, kind.constants)
    assert.equal('JobDto.Kind', kind.qualified)
  end)

  it('keeps view names and model attributes from controller methods', function()
    local f = scan {
      '@Controller',
      'class JobPages {',
      '    @GetMapping({"/jobs", "/all"})',
      '    String list(Model model) {',
      '        model.addAttribute("jobs", repo.findAll());',
      '        if (x) { return "redirect:/"; }',
      '        return "jobs/list";',
      '    }',
      '}',
    }

    local m = f.types[1].methods[1]
    assert.same({ '/jobs', '/all' }, scanner.arg_strings(scanner.find(m.annotations, 'GetMapping')))
    assert.same({ 'redirect:/', 'jobs/list' }, m.returns)
    assert.same({ 'jobs' }, m.model)
    assert.equal('repo . findAll ( )', m.model_exprs.jobs)
  end)

  it('survives code that does not compile yet', function()
    local f = scan {
      'package a;',
      '@Entity class Half {',
      '    @Column(name = "x"',
      '    private String x',
      '    private int y;',
      '    void broken( {',
    }

    assert.equal('Half', f.types[1].name)
    assert.truthy(#f.types[1].fields >= 1)
  end)

  it('scans a thousand-line class in a few milliseconds', function()
    local lines = { 'class Big {' }

    for i = 1, 1000 do
      lines[#lines + 1] = ('    @Column(name = "c%d") private String f%d; // %d'):format(i, i, i)
    end

    lines[#lines + 1] = '}'

    local t0 = vim.uv.hrtime()
    local f = scan(lines)
    local ms = (vim.uv.hrtime() - t0) / 1e6

    assert.equal(1000, #f.types[1].fields)
    assert.truthy(ms < 100, ('took %.1f ms'):format(ms))
  end)
end)
