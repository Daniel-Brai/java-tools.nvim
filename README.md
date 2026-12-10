# ☕ java-tools.nvim

Because Java deserves love too 🙂

Write, run and debug Java in [Neovim](https://neovim.io/). Spring Boot, JPA, Maven and Gradle
come along for the ride, and you never leave the keyboard.

https://github.com/user-attachments/assets/a982ca97-21e7-4d0c-bb85-80e73f9ecd9f

```lua
{ 'Daniel-Brai/java-tools.nvim' }
```

That's the whole setup. Open a Java file and it fetches what it needs on its own.

---

## Motivation

People say Java needs a heavy IDE. I didn't want to leave Neovim to write it.

This plugin brings the parts I missed. Code that writes itself. Refactors you can trust.
A play button on every `main`. A real debugger. Tooling that knows what Spring Boot and
Hibernate are doing in your project.

It reads your project before it helps. A Boot 2 app gets `javax` and Security 5 advice. A
Boot 4 app gets Security 7 and JUnit 6. Each Java version from 8 to 28 only gets code it can
compile.

Eclipse jdtls does the compiling, the same engine VS Code uses. The rest is this plugin's own
Lua.

## What it's like to use

- There's nothing to configure. No `setup` call and no Mason. The servers install themselves
  the first time you open Java.
- It stays out of the way until you need it. It loads with your first Java file and costs under
  a millisecond to source. Typing stays fast even in a 5000-line file.
- The code stays clean on screen. Run, Debug and reference counts sit dim at the end of their
  line and never push your code apart. `<leader>jvv` hides them all and brings them back.
- The keys are yours. Every action lives under `<leader>j` and moves anywhere with one line of
  config.
- It won't run a stranger's code. A project you haven't trusted never runs its build, tests or
  apps.

## A quick tour

### Writing Java

Getters, setters, constructors and builders come with or without Lombok. Imports appear as you
type. You can extract, inline, rename, move and change signatures. New files look like the rest
of your project, imports grouped the way it groups them.

Search reaches every class in your code and its libraries. Library sources open as code you can
jump around in, decompiled when there's no source jar.

The modern Java checks know your Java version. Records, pattern matching, text blocks and
sealed types get suggested only where they compile, each with a fix. Old `Date`, `Calendar` and
`SimpleDateFormat` code becomes java.time only where it behaves the same. The concurrency checks know
virtual threads, structured concurrency and Reactor. Findings from Error Prone, SpotBugs, PMD
and Checkstyle show up as you work.

### Running and debugging

Every runnable `main` gets a dim `▶ Run  Debug` at the end of its line. Click it or press
`<leader>jxp` and the app starts in a terminal at the bottom. Your cursor stays in the code.

A lone `.java` file runs too, with no build around it. java-tools works out which JDK can run it
and adds preview flags when it has to.

Tests run from the cursor, the class or the whole project. Failures show inline with a diff, and
coverage marks the lines that ran. Debugging goes through
[nvim-dap](https://github.com/mfussenegger/nvim-dap). Values show in
[nvim-dap-ui](https://github.com/rcarriga/nvim-dap-ui) when you have it.

A running app can be recorded with Java Flight Recorder, summarised in a buffer, and its heap
can be dumped after a check of how big it is (`:Java jvm`, keys under `<leader>jJ`). Run
configurations get presets for out of memory dumps and GC logs, and a lint for VM flags the
project's Java has removed.

| Key | Does |
| --- | --- |
| `<leader>jxp` | Run the main under the cursor |
| `<leader>jxP` | Debug it |
| `<leader>jdb` | Toggle a breakpoint |
| `<leader>jdB` | Breakpoint with a condition |
| `<leader>jdc` | Continue |
| `<leader>jdn` | Step over |
| `<leader>jdi` | Step into |
| `<leader>jdo` | Step out |
| `<leader>jdr` | Run to the cursor |
| `<leader>jde` | Evaluate the word or selection |
| `<leader>jdx` | End the session |

### Spring Boot

Properties and YAML come with docs and the values they take. Bean wiring checks understand your
profiles. SpEL, Security matchers and AOP pointcuts get completion and checks, and a pointcut
shows which methods it hits. The Spring Initializr is a screen inside Neovim. Actuator shows a
running app's metrics and lets you change log levels live.

`.http` requests run through [rest.nvim](https://github.com/rest-nvim/rest.nvim) or
[kulala.nvim](https://github.com/dont-be-evil-company/kulala.nvim), whichever you have.

### Data

JPQL inside `@Query` gets completion and errors, and Spring Data method names get checked as you
type. The JPQL console runs the query under your cursor through Hibernate. You see the rows and
the SQL it made. An SQL log points out N+1 selects request by request.

While you debug, the capture records each statement the app runs with its values, its time and
the line of your code behind it, and flags N+1 selects, without stopping the app or moving your
editor. Any statement runs again in the SQL console with its values filled in, or shows its plan
the way that database explains one.

Flyway and Liquibase migrations can come straight from your entity changes. The database browser
has an SQL console and a grid you can edit. MapStruct mappers get checked while you type, the
way the processor would at build time.

### Builds

Maven and Gradle get panels, per-module goals and errors in quickfix. Maven Central search lives
right in the editor. Every dependency is checked against [OSV](https://osv.dev) for known
vulnerabilities, with a fix to the first safe release.

`:Java new java` starts a project. Pick Maven or Gradle and an app, a library or several of each
that use one another. Tests and the wrapper come with it. OpenRewrite upgrades take Boot 2 to 3
to 4 and javax to jakarta, and you review the diff before anything changes.

### Around the app

Logback and Log4j2 configs switch between sync and async in one action. A request id lands in
MDC with a filter it writes for you. The SLF4J checks turn `System.out` and string concatenation
into proper logging. Testcontainers, Docker and compose round it out.

Every tool is listed in [`:h java-tools`](./doc/java-tools.txt), and
[ROADMAP.md](./ROADMAP.md) says what's done.

## Getting started

You'll need Neovim 0.12 or newer, `curl`, `tar` and `unzip`. The servers want a JDK 21 or newer.
Your projects can use any Java, since java-tools finds every JDK on the machine.

These are nice to have:

- [nvim-dap](https://github.com/mfussenegger/nvim-dap) and
  [nvim-dap-ui](https://github.com/rcarriga/nvim-dap-ui) to debug
- [nvim-cmp](https://github.com/hrsh7th/nvim-cmp) or [blink.cmp](https://github.com/Saghen/blink.cmp)
  for completion menus
- [telescope.nvim](https://github.com/nvim-telescope/telescope.nvim), snacks.nvim or fzf-lua
  for pickers
- [which-key.nvim](https://github.com/folke/which-key.nvim) to browse the keys
- Docker for containers

Add the line at the top to [lazy.nvim](https://github.com/folke/lazy.nvim) and open any `.java`
file. `:Java` lists every action and `:Java keys` every key. `:checkhealth java-tools` tells you
what it found.

## Make it yours

It all works without config. Set `vim.g.java_tools` before the first Java buffer opens to change
anything.

```lua
vim.g.java_tools = {
  trusted = { '~/Code' },              -- projects here never ask before their build runs
  jdtls = {
    jvm_args = { '-Xmx4g' },
    protobuf = 'generate',             -- 'ask', 'generate' or 'skip'
  },
  keymaps = {
    prefix = '<leader>j',
    ['run.play'] = '<F5>',             -- move any action to any key
    ['debug.step_over'] = '<F10>',
    ['maven.add'] = false,             -- or drop it
  },
  ui = { lenses = true, inlay_hints = false, inline_hints = true },
  tools = {
    format = { on_save = true },
    docker = { enabled = false },
    maven = { licenses = { deny = { 'GPL-3.0', 'AGPL-3.0' } } },
  },
}
```

Client options like `on_attach` go in `vim.lsp.config('jdtls', ...)`. Put
`require('java-tools').statusline()` in your status line to see when jdtls is ready.

## Your code stays yours

The vulnerability check sends [OSV](https://osv.dev) a `group:artifact` and a version per
dependency, and nothing else. Your project's name, paths and sources never leave your machine.
Answers are cached for a day. `tools.maven.audit = false` turns the check off.

Importing a build runs that project's code, and java-tools asks once per project whether you
trust it. An untrusted project still gets completion and go to definition. Nothing of its build
runs. `:Java trust` changes your answer.

## When something's off

- `:checkhealth java-tools` checks JDKs, servers and every tool
- `:Java info` shows versions and running servers
- `:Java log` opens the project's jdtls log
- `:Java clean` wipes the project's jdtls data and restarts, which fixes most broken imports
- `:Java install update` moves every server to its latest release

## Hacking on it

Each feature is a tool, a folder under `lua/java-tools/tools/` whose `init.lua` returns its
actions, keys and language features. `:h java-tools.tools` has the details. A tool can live in
your own config too.

```sh
make deps        # test tools into .luarocks
make test        # the specs
make lint        # luacheck, 120 columns
make test-deps   # jars the specs compile Java against
make test-all    # everything, with a real jdtls and OSV
```

## Thanks

[nvim-jdtls](https://github.com/mfussenegger/nvim-jdtls) and
[nvim-java](https://github.com/nvim-java/nvim-java) showed how to drive jdtls.
[spring-boot.nvim](https://github.com/JavaHello/spring-boot.nvim) showed the Spring Boot server
handshake.
