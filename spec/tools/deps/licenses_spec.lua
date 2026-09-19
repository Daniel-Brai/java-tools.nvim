local analysis = require('java-tools.tools.maven.conflicts.analysis')
local fixture = require('spec.support.fixture')
local license_pom = require('java-tools.tools.maven.licenses.pom')
local licenses = require('java-tools.tools.maven.licenses')
local spdx = require('java-tools.tools.maven.licenses.spdx')
local support = require('spec.support.deps')

local APACHE_POM = fixture.text('deps/apache-license.pom.xml')
local CHILD_POM = fixture.text('deps/child.pom.xml')

local pom_url = support.pom_url
local requests = support.requests
local serve = support.serve
local settle = support.settle

describe('licenses', function()
  before_each(support.fresh_cache)
  after_each(support.restore)

  it('maps the names POMs use to SPDX ids', function()
    assert.are.equal('Apache-2.0', spdx.id('The Apache Software License, Version 2.0'))
    assert.are.equal('Apache-2.0', spdx.id(nil, 'https://www.apache.org/licenses/LICENSE-2.0.txt'))
    assert.are.equal('MIT', spdx.id('The MIT License'))
    assert.are.equal('EPL-2.0', spdx.id('Eclipse Public License v2.0'))
    assert.are.equal('GPL-3.0', spdx.id('GNU General Public License, version 3'))
    assert.are.equal('LGPL-2.1', spdx.id('GNU Lesser General Public License, Version 2.1'))
    assert.are.equal('AGPL-3.0', spdx.id('GNU Affero General Public License v3'))
    assert.are.equal(
      'GPL-2.0-with-classpath-exception',
      spdx.id('GNU General Public License, version 2, with the Classpath Exception')
    )
    assert.is_nil(spdx.id('Our own terms'))
  end)

  it('matches a denied id with its -only and -or-later forms', function()
    assert.is_true(licenses.is_denied('GPL-3.0-or-later', { 'GPL-3.0' }))
    assert.is_true(licenses.is_denied('GPL-3.0', { 'GPL-3.0-only' }))
    assert.is_true(licenses.is_denied('our own terms', { 'Our Own Terms' }))
    assert.is_false(licenses.is_denied('GPL-2.0-with-classpath-exception', { 'GPL-2.0' }))
    assert.is_false(licenses.is_denied('Apache-2.0', { 'GPL-3.0' }))
  end)

  it('follows the parent when a POM names no license, and caches what each POM said', function()
    local files = {
      [pom_url('org.example', 'child', '1')] = CHILD_POM,
      [pom_url('org.example', 'parent', '1')] = APACHE_POM,
    }
    serve { files = files }
    local found

    license_pom.of({ g = 'org.example', a = 'child', v = '1' }, function(l)
      found = l
    end)
    settle()

    assert.are.same({
      { name = 'The Apache Software License, Version 2.0', url = 'https://www.apache.org/licenses/LICENSE-2.0.txt' },
    }, found)
    assert.are.equal(2, #requests)

    license_pom.of({ g = 'org.example', a = 'child', v = '1' }, function() end)
    settle()
    assert.are.equal(2, #requests)
  end)

  it('groups the resolved tree, flags the denied licenses and lists unknown ones last', function()
    local files = {
      [pom_url('org.example', 'a', '1')] = APACHE_POM,
      [pom_url('org.example', 'b', '1')] = (APACHE_POM:gsub('The Apache Software License, Version 2.0', 'GNU GPL v3')),
      [pom_url('org.example', 'c', '1')] = '<project></project>',
    }
    serve { files = files }

    local real_ready = analysis.ready
    analysis.ready = function(_, cb)
      cb {
        { g = 'org.example', a = 'a', v = '1', direct = 'org.example:a' },
        { g = 'org.example', a = 'a', v = '1', direct = 'org.example:b', module = 'other' },
        { g = 'org.example', a = 'b', v = '1', direct = 'org.example:b' },
        { g = 'org.example', a = 'c', v = '1', direct = 'org.example:c' },
        { g = 'org.example', a = 'gone', v = '1', direct = 'org.example:gone' },
      }
    end

    local groups
    licenses.collect({ root = '/x', build = 'gradle', stamp = 'a' }, { 'GPL-3.0' }, function(g)
      groups = g
    end)
    settle()
    analysis.ready = real_ready

    assert.are.same(
      { 'GPL-3.0', 'Apache-2.0', 'Unknown' },
      vim.tbl_map(function(g)
        return g.license
      end, groups)
    )
    assert.is_true(groups[1].denied)
    assert.is_false(groups[2].denied)
    assert.are.same({ 'org.example:a:1' }, groups[2].artifacts)
    assert.are.same({ 'org.example:c:1', 'org.example:gone:1' }, groups[3].artifacts)

    local text = table.concat(licenses.render('demo', groups), '\n')
    assert.is_truthy(text:find('## GPL-3.0 (1)  NOT ALLOWED', 1, true))
    assert.is_truthy(text:find('1 artifact under a license that is not allowed.', 1, true))
  end)
end)
