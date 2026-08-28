rockspec_format = '3.0'
package = 'java-tools.nvim'
version = 'scm-1'

description = {
  summary = '☕ A full Java and Spring Boot IDE in Neovim. jdtls, the Spring Boot server and our own tools, with no setup call.',
  license = 'MIT',
  labels = { 'neovim', 'nvim', 'plugin', 'java', 'spring-boot', 'jpa', 'maven', 'gradle', 'jdtls', 'lsp' },
}

dependencies = {
  'lua == 5.1',
}

test_dependencies = {
  'nlua',
}

source = {
  url = 'git://github.com/Daniel-Brai/' .. package,
}

build = {
  type = 'builtin',
  copy_directories = {
    'doc',
    'plugin',
  },
}
