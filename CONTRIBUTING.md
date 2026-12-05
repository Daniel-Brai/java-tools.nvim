# Contributing

Thanks for wanting to make java-tools better. Bug reports, fixes, docs and new tools are all welcome.

A big feature is worth an issue first. It saves you building something that clashes with where the plugin is going.
Small fixes can go straight to a pull request.

## Setting up

You'll need Neovim 0.12 or newer, `luarocks` for Lua 5.1 and a JDK 21 or newer.
Maven is only needed for the specs that compile Java against real jars.

```sh
make deps        # busted, nlua and luacheck into .luarocks
make test-deps   # optional: the jars of spec/deps.txt into ~/.m2
```

Formatting uses [stylua](https://github.com/JohnnyMorganz/StyLua), so have it on your PATH.

## Trying your change

Point your plugin manager at your clone. lazy.nvim needs one line.

```lua
{ dir = '~/Code/java-tools.nvim' }
```

A separate `NVIM_APPNAME` keeps your test setup away from your daily config, and its jdtls data too.

```sh
NVIM_APPNAME=java-tools-dev nvim
```

`:checkhealth java-tools` and `:Java log` are the first places to look when something misbehaves.

## How the code is laid out

Each feature is a tool, a folder under `lua/java-tools/tools/` whose `init.lua` returns its description, actions,
keys and language features. `lua/java-tools/core/tools.lua` documents every field a tool can give.
Shared pieces like jdtls, async helpers, downloads and the trust gate live in `lua/java-tools/core/`.

The specs mirror that layout under `spec/`, with helpers in `spec/support/` and the files they read in
`spec/fixtures/`.

## What we look for

- Code stays readable. Files stay under about 400 lines and lines under 120 columns. Nothing duplicated or left
  unused.
- Work happens lazily. Nothing loads before the first Java buffer, and typing in a large file stays fast.
- Optional plugins stay optional. A missing nvim-dap or telescope turns a feature off and never raises an error.
- Generated code fits the project. The Java version decides what the plugin writes, from Java 8 to 28, and the Spring
  Boot version decides between Boot 2, 3 and 4 and between `javax` and `jakarta`.
- A project the user hasn't trusted never runs its build, tests or apps. Go through `trust.permit` before running
  anything from the project.
- Generated and fixture Java reads like code a person wrote, with grouped imports and real names.

## Specs

Every change comes with specs that test behaviour, failure cases first. A source longer than one line goes in a
file under `spec/fixtures/`, not inline in the spec.

```sh
make test        # the specs
make check       # lint, format check and specs, like CI
make test-all    # also a real jdtls and the live OSV lookup
```

CI runs on a fresh Ubuntu runner through Lux, so a spec can't lean on your machine.
The runner has no `~/.m2` and its default `java` is 17. A spec that needs a jar or a newer JDK should find it and
call `pending` when it's missing, like the ones in `spec/tools/logging/` and `spec/support/modern.lua` do.

## Docs

The tool sections of `doc/java-tools.txt` come from the tool registry. Run `make docs` after you change a tool's
description, actions or keys, and commit the result. The README covers the big picture, so a new tool may want a
line there too.

## Commits and pull requests

Pull request titles follow [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/), like
`feat: hover docs for jpql functions` or `fix: keep the cursor after organize imports`. Pull requests are squash
merged, and [Release Please](https://github.com/googleapis/release-please) builds the changelog and the next version
from those titles. `feat` bumps the minor version, `fix` the patch, and `docs`, `refactor`, `test` or `chore` leave
it alone.

Keep a pull request to one change. Run `make check` before you push, and say in the description how you tried it.
