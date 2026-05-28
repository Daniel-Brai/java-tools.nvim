<!-- markdownlint-disable -->
<br />
<div align="center">
  <h1>java-tools.nvim</h1>
  <p align="center">
    <a href="./doc/java-tools.txt"><strong>Explore the docs »</strong></a>
    <br />
    <br />
    <a href="https://github.com/Daniel-Brai/java-tools.nvim/issues/new?labels=bug">Report Bug</a>
    ·
    <a href="https://github.com/Daniel-Brai/java-tools.nvim/issues/new?labels=enhancement">Request Feature</a>
  </p>
  <p>
    <strong>
      Java, Spring Boot, JPA, Maven and Gradle in <a href="https://neovim.io/">Neovim</a>, the way IntelliJ Ultimate does them
    </strong>
  </p>
  <p>☕</p>
</div>
<!-- markdownlint-restore -->

> [!NOTE]
>
> - Just works. No `setup` call and no Mason.
> - Installs and runs its own servers. jdtls, the debugger, the test runner, the Spring Boot server and LemMinX.
> - Loads nothing until the first Java file or build file opens. Sourcing the plugin costs under a millisecond.
> - Keyboard first. Every action has a key under `<leader>j` and a `<Plug>` map.

## :grey_question: Do I need java-tools.nvim

You want it if you write Java in Neovim and miss what IntelliJ Ultimate gave you.
That means generating code, refactoring, running and debugging tests, Spring Boot config hover, JPQL checks, Flyway migrations, the Maven and Gradle tool windows and the Spring Initializr.

It runs Eclipse jdtls, the same Java engine VS Code uses, so the compiler and the refactorings are solid.
Everything on top of it is this plugin's own code, in Lua.

## :pencil: Prerequisites

- `neovim >= 0.12`
- A JDK 21 or newer to run the servers. Your projects can use any Java, it finds every JDK on your machine.
- `curl`, `tar` and `unzip` for the downloads

Optional

- [nvim-dap](https://github.com/mfussenegger/nvim-dap) to debug. Tests run without it.
- [nvim-cmp](https://github.com/hrsh7th/nvim-cmp) or [blink.cmp](https://github.com/Saghen/blink.cmp) for completion menus
- [telescope.nvim](https://github.com/nvim-telescope/telescope.nvim), snacks.nvim or fzf-lua for live search
- [which-key.nvim](https://github.com/folke/which-key.nvim) to see the key groups
- Docker for the docker tool

## :inbox_tray: Installation

[lazy.nvim](https://github.com/folke/lazy.nvim)

```lua
{ 'Daniel-Brai/java-tools.nvim' }
```

That's all. Open a Java file and it installs jdtls and friends in the background, then starts.
`:checkhealth java-tools` shows what it found.

## :books: Features

Every feature is a tool in its own folder under `lua/java-tools/tools/`. `:Java` opens a picker of all of them and `:Java keys` lists the keys.

| Tool | What you get |
| --- | --- |
| generate | Every item of IntelliJ's Generate menu, and new files like controllers, entities and tests shaped by what you test |
| refactor | Extract method, variable, constant, field and interface, inline, change signature, move, introduce parameter |
| search | Live class and symbol search across your project and every library, hierarchies, usages, super methods |
| decompile | Library classes open as source, or as decompiled code, and keep go-to-definition working inside them |
| format | jdtls formatting, format on save, Eclipse and IntelliJ code style files |
| jdk | Every JDK on your machine, set the project's Java version, install missing ones with SDKMAN |
| test | Run the test under the cursor, a class, a package or everything, with results inline, rerun failed and coverage |
| debug | nvim-dap for main classes and tests, attach to a JVM, hot swap on save |
| run | IntelliJ style run configurations with VM options, env vars and profiles. Imports yours from `.idea` |
| actuator | Live JVM metrics of a running app, health, beans, mappings and log levels you change live |
| maven | The Maven tool window, goals with errors in quickfix, Maven Central search and add, upgrades, conflicts with fixes |
| gradle | The same for Gradle, version catalogs included |
| initializr | The Spring Initializr as a Neovim screen. Pick starters, generate, open |
| new | New Spring Boot, Maven archetype, Gradle or plain Java projects |
| spring | The Spring Boot server for properties and YAML, beans, endpoints, profiles, `.http` requests and annotation docs |
| jpa | JPQL and HQL completion and errors, Spring Data method names, entity and Hibernate inspections, generators |
| flyway | A schema built from your migrations, SQL completion, migrations generated from entity changes |
| thymeleaf | Views, fragments, model attributes, messages and URLs, both ways between controller and template |
| database | Datasources read like Spring Boot reads them, schema browser, SQL console, data grid, Redis |
| logging | logback-spring.xml and log4j2 generation, log levels, completion in logging XML |
| docker | Dockerfile, compose services, Buildpacks images, a containers panel |
| xml | LemMinX for pom.xml and any XML with a schema |
| lombok | Lombok in jdtls and delombok |

[ROADMAP.md](./ROADMAP.md) tracks what matches IntelliJ Ultimate and what doesn't yet.

## :gear: Configuration

Set `vim.g.java_tools` before the first Java buffer opens. Everything is optional.

```lua
vim.g.java_tools = {
  jdtls = {
    jvm_args = { '-Xmx4g' },
    settings = { java = { format = { enabled = true } } },
  },
  keymaps = {
    prefix = '<leader>j',
    ['test.nearest'] = '<leader>tt',
    ['maven.add'] = false,
  },
  tools = {
    format = { on_save = true },
    docker = { enabled = false },
    spring = { memory = '2G' },
  },
}
```

Client fields like `on_attach` go in `vim.lsp.config('jdtls', ...)`, `'spring-boot'`, `'lemminx'` or `'java-tools'`.

Put `require('java-tools').statusline()` in your status line to see when jdtls is ready.

## :wrench: Adding a tool

Make a folder `lua/java-tools/tools/<name>/` with an `init.lua` that returns a table.
It can give actions, keys, jdtls bundles and settings, and completion, hover, definitions and diagnostics through the in-process `java-tools` server.
`:h java-tools.tools` has the contract. The folder can live in this plugin or in your own config.

## :stethoscope: Troubleshooting

- `:checkhealth java-tools` checks JDKs, servers and every tool.
- `:Java info` shows versions, JDKs and running servers.
- `:Java log` opens the jdtls log of the project.
- `:Java clean` wipes the jdtls data of the project and restarts. It fixes most broken imports.
- `:Java install update` moves every server to its latest release.

## :link: Related projects

- [nvim-jdtls](https://github.com/mfussenegger/nvim-jdtls) and [nvim-java](https://github.com/nvim-java/nvim-java), which showed how to drive jdtls
- [spring-boot.nvim](https://github.com/JavaHello/spring-boot.nvim), for the Spring Boot server handshake
- [rocq-tools.nvim](https://github.com/Daniel-Brai/rocq-tools.nvim), the sibling plugin this one is shaped after
