rockspec_format = '3.0'
package = 'java-tools.nvim'
version = 'scm-1'

description = {
  summary = '☕ IntelliJ-grade Java, Spring Boot, JPA, Maven and Gradle in Neovim. jdtls, Spring Boot LS and our own tools, no setup call.',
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
