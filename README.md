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
      Java, Spring Boot, JPA, Maven and Gradle in <a href="https://neovim.io/">Neovim</a>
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

You want it if you write Java in Neovim and don't want to give up a real IDE to do it.
You get code generation, refactoring, tests you can run and debug, Spring Boot config hover, JPQL checks, migrations, Maven and Gradle panels and the Spring Initializr.

It reads the Spring Boot, Security, Hibernate, Jackson and JUnit versions your project uses and works the way they do.
A Boot 2 project gets `javax` imports and Security 5 advice. A Boot 4 project gets Security 7, Jackson 3 and JUnit 6.

The compiler comes from Eclipse jdtls, the same engine VS Code uses, so builds and refactorings are solid.
Everything on top of it is this plugin's own Lua.

## :pencil: Prerequisites

- `neovim >= 0.12`
- A JDK 21 or newer to run the servers. Your projects can use any Java version since it finds every JDK on your machine.
- `curl`, `tar` and `unzip` for the downloads

Optional

- [nvim-dap](https://github.com/mfussenegger/nvim-dap) to debug. Tests run without it.
- [nvim-cmp](https://github.com/hrsh7th/nvim-cmp) or [blink.cmp](https://github.com/Saghen/blink.cmp) for completion menus
- [rest.nvim](https://github.com/rest-nvim/rest.nvim) or [kulala.nvim](https://github.com/dont-be-evil-company/kulala.nvim) to run the `.http` requests java-tools writes
- [telescope.nvim](https://github.com/nvim-telescope/telescope.nvim), snacks.nvim or fzf-lua for live search
- [which-key.nvim](https://github.com/folke/which-key.nvim) to see the key groups
- Docker for the docker tool

## :inbox_tray: Installation

[lazy.nvim](https://github.com/folke/lazy.nvim)

```lua
{ 'Daniel-Brai/java-tools.nvim' }
```

That's it. Open a Java file and it installs jdtls and the rest in the background before it starts.
`:checkhealth java-tools` shows what it found.

## :books: Features

Each feature is a tool in its own folder under `lua/java-tools/tools/`, and the Spring ones sit under `tools/spring/`.
`:Java` opens a picker of every action and `:Java keys` lists the keys.

| Tool | What you get |
| --- | --- |
| generate | Getters, setters, constructors, `toString`, `equals`, builders, delegates and overrides, with or without Lombok. New files like controllers, entities and tests shaped by what you test |
| imports | Imports added as you type when only one class fits, a picker when several do |
| templates | Live templates like `sout`, `psvm` and `iter`, and postfix completion like `.nn` and `.var` |
| refactor | Extract method, variable, constant, field and interface, inline, change signature, move, safe delete |
| ssr | Structural search and replace with a catalog of fixes |
| search | Live class and symbol search across your project and every library, hierarchies, usages, super methods |
| decompile | Library classes open as source, or as decompiled code, and keep go-to-definition working inside them |
| format | jdtls formatting, format on save, Eclipse code styles and `.idea` code style files |
| analysis | Error Prone, SpotBugs, PMD and Checkstyle findings as diagnostics, from the plugins your build already configures and run through Maven or Gradle. Suppress and docs code actions, quickfix list, setup for a build that has none |
| jdk | Every JDK on your machine, the newest release and the LTS ones to install with SDKMAN, and the project's Java version |
| test | Run the test under the cursor, a class, a package or everything, with results inline, a diff of failed assertions, rerun failed and coverage |
| debug | nvim-dap for main classes and tests, attach to a JVM, hot swap on save |
| concurrency | Virtual threads, structured concurrency and scoped values judged by your Java version, CompletableFuture, `@Async` and Reactor checks with fixes, and a live view of an app's threads |
| modern | Modern Java for your Java version, each with a fix that compiles: pattern matching, switch expressions and patterns, records, text blocks, sealed hierarchies, `isBlank`, `Stream.toList()`, and a whole-file "Modernize this file" |
| run | Run configurations with VM options, env vars and profiles, groups that start several services, and import from `.idea`. A Java file outside a Maven or Gradle build runs as it is: a compact source file, an instance main, module imports and the files of its folder it uses, on the JDK whose Java version supports them (with the preview flags where it needs them) |
| maven | A Maven panel, goals per module with errors in quickfix, Maven Central search and add, upgrades, conflicts with fixes |
| gradle | The same for Gradle with Kotlin DSL, named version catalogs, task completion and wrapper upgrades, run on a JDK the wrapper supports |
| deps | Known vulnerabilities from OSV as diagnostics on every dependency and plugin, transitive ones on the dependency that pulls them in, with a fix to the first release that has none. `:Java deps audit` for the whole project and `:Java deps licenses` for a license report with a deny list |
| new | New projects. `:Java new java` asks Maven or Gradle (Kotlin or Groovy DSL) and writes an application, a library, an application with its library, or several libraries and applications that use each other, with tests, a README and the wrapper. Also Spring Boot, Maven archetypes, `gradle init` and plain Java |
| spring | Properties and YAML with docs and possible values, beans and wiring checks, endpoints, profiles, SpEL, `.http` requests |
| spring/initializr | The Spring Initializr as a Neovim screen. Pick starters, generate, open |
| spring/security | Request matcher paths, method security, SpEL in `@PreAuthorize`, deprecated APIs judged by your Security version |
| spring/aop | Pointcut expressions: completion, hover with the methods matched, checks, named pointcut navigation, advised method lenses |
| spring/actuator | Live JVM metrics of a running app, health, beans, mappings and log levels you change live |
| spring/cloud | A services panel for a microservice workspace, Gateway routes, Feign and HTTP clients, messaging topics |
| spring/http | Runs `.http` requests with rest.nvim or kulala.nvim, whichever is installed (`tools.http.runner` picks): a Send request lens on controller methods, a `local` environment in `http-client.env.json`, run the request or the file |
| spring/modulith | Module boundaries, events and verification for Spring Modulith |
| spring/openapi | springdoc specs, spec diffs, `.http` files and OpenAPI Generator |
| mapstruct | The checks the processor only runs at build time, while you type: unmapped target properties by `unmappedTargetPolicy`, unknown or misspelled `@Mapping` names through nested types, types it cannot convert, ambiguous sources, with fixes (ignore, map from a picked source property, correct a name). Completion, go-to-definition and a hover table in `@Mapping`. `:Java mapstruct new` writes a mapper between two types or a new record DTO: a MapStruct interface, or hand-written Java in today's style without it |
| spring/thymeleaf | Views, fragments, model attributes, messages and URLs, both ways between controller and template |
| jpa | JPQL and HQL completion and errors, Spring Data method names, entity and Hibernate inspections, generators. `:Java jpa run` runs the JPQL or derived Spring Data method under the cursor through Hibernate itself (a helper JVM of 256 MB on the project's runtime classpath, schema validated and never changed, read-only and rolled back), asks the parameters in one form with the types of the method, and shows the rows in the database grid with the SQL Hibernate generated beside them. `:Java jpa sql-log` restarts a run configuration with Hibernate SQL logging through its environment, never your files, and flags N+1 selects per request with the entity and the class that triggered them |
| designer | An entity designer for attributes and relations, edited with keys |
| flyway | A schema built from your migrations, SQL completion, migrations generated from entity changes, live status |
| liquibase | Changelogs with the same schema model, completion, generated change sets, live status and rollback |
| database | Datasources read like Spring Boot reads them, schema browser, SQL console, data grid, Redis, H2 in a running app |
| logging | logback-spring.xml and log4j2 generation, log levels, completion in logging XML |
| docker | Dockerfile, compose services, Buildpacks images, a containers panel |
| testcontainers | Declared containers read from your code: `@ServiceConnection` and `@DynamicPropertySource` checks that know your Boot version, image tag and lifecycle checks with fixes, hover with ports and Spring properties, `:Java testcontainers up` and `down` with plain `docker run`, running containers listed in the database tool, and running `TestXxxApplication` |
| xml | LemMinX for pom.xml and any XML with a schema |
| lombok | Lombok in jdtls and delombok |
| migrate | OpenRewrite upgrades chosen from your versions: Boot 2 to 3 to 4, jakarta, Java, JUnit 5, Security, Hibernate. Dry run through your build, a diff review, apply per file |

[ROADMAP.md](./ROADMAP.md) tracks what's done and what isn't yet.

## :gear: Configuration

Set `vim.g.java_tools` before the first Java buffer opens. Everything is optional.

```lua
vim.g.java_tools = {
  trusted = { '~/Code' },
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
    gradle = { java_home = '~/.sdkman/candidates/java/21.0.9-tem' },
    maven = {
      audit = true, -- check dependencies against OSV, on by default
      licenses = { deny = { 'GPL-3.0', 'AGPL-3.0' } },
    },
  },
}
```

### What the dependency audit sends

The audit asks [OSV](https://osv.dev) which advisories affect your dependencies.
Per artifact it sends only `group:artifact` and the version, as `POST https://api.osv.dev/v1/querybatch`
(`{ package = { ecosystem = "Maven", name = "g:a" }, version = "x" }`), and the advisory id to
`GET https://api.osv.dev/v1/vulns/{id}` for its details.
Looking for the first fixed release without a vulnerability sends the same shape for the later versions of that artifact.
Your project's name, paths, sources and other files are never sent.
Spring Boot's BOM, imported BOMs and the POMs behind the license report come from Maven Central (`repo1.maven.org`).
Answers are cached on disk for a day and never block typing, and a network that is down is not asked again for five minutes.
Set `tools.maven.audit = false` to turn it off.

Importing a build runs code from the project, so the first time a project opens java-tools asks whether to trust it.
An untrusted project still gets completion and navigation in its own files, but nothing from its build runs.
Projects under `trusted` folders never ask, and `:Java trust` changes the answer later.

Client fields like `on_attach` go in `vim.lsp.config('jdtls', ...)`, `'spring-boot'`, `'lemminx'` or `'java-tools'`.

Put `require('java-tools').statusline()` in your status line to see when jdtls is ready.

## :wrench: Adding a tool

Make a folder `lua/java-tools/tools/<name>/` with an `init.lua` that returns a table.
A tool can group others under its own folder by listing them in `tools`, the way `spring` lists `security` and `cloud`.
A tool can add actions, keys, jdtls bundles and settings. It can also answer completion, hover, definitions and diagnostics through the in-process `java-tools` server.
`:h java-tools.tools` has the contract. The folder can live in this plugin or in your own config.

`make deps` installs the test tools, `make test` runs the specs, `make lint` checks the code and `make docs` rebuilds the help file.
`make integration` runs the plugin against a real jdtls, and `make help` lists the rest.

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
