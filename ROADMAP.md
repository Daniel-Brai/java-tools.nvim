# Roadmap

What java-tools.nvim covers next to IntelliJ IDEA Ultimate with its Spring and JPA Buddy plugins.

- `[x]` works and was tested against real servers and projects
- `[~]` works but is partial or untested in some cases, the note says how
- `[ ]` not there yet

## Java editing

- [x] Completion, diagnostics, quick fixes, inlay hints and code lenses from jdtls
- [x] Generate menu: constructors, getters and setters, equals and hashCode, toString, delegates, override and implement
- [x] New files: class, interface, enum, record, annotation, exception, controller, service, repository, entity, configuration, test
- [x] Refactor: extract method, variable, constant, field and interface, inline, change signature, move, introduce parameter, rename
- [x] Organize imports, with a picker when a name is ambiguous
- [x] Search classes and symbols across the project and libraries, hierarchies, implementations, usages, super method
- [x] Library sources and decompiled classes with navigation inside them, javap bytecode
- [x] Formatting, format on save, Eclipse and IntelliJ code style files
- [x] Lombok in jdtls, delombok
- [x] Per-project Java version, JDK install with SDKMAN or Adoptium
- [~] Live templates and postfix completion. jdtls gives postfix and its own snippets, there are no custom templates yet
- [ ] Structural search and replace
- [ ] Safe delete with a usage preview

## Run, test and debug

- [x] Run the test under the cursor, a class, file, package or everything, without nvim-dap
- [x] Results inline, failures as diagnostics and quickfix, a results panel, rerun failed, rerun last
- [x] Debug tests and main classes through nvim-dap
- [x] Navigate between a class and its test, and create the test when it's missing
- [x] Run configurations with VM options, program args, env vars, profiles, JDK and working dir
- [x] Import of IntelliJ run configurations from `.idea`
- [x] Running apps panel with logs, stop and restart
- [~] Coverage. Signs work, only main sources count
- [~] Attach to a remote JVM and hot swap. Built, not tested against a real remote JVM yet
- [ ] Compare actual and expected in a diff view

## Maven and Gradle

- [x] Tool window panels with lifecycle, plugins, profiles, tasks and dependencies
- [x] Goals and tasks in a terminal with errors in quickfix, offline and skip tests toggles, history
- [x] Maven Central search inside Neovim, add with BOM-managed versions left out, background reimport
- [x] Dependency upgrades for dependencies, plugins, parent and version catalogs
- [x] Dependency conflicts as diagnostics with fixes: version change, exclusion, dependencyManagement, Gradle constraints
- [x] pom.xml completion of coordinates, schema-aware XML through LemMinX
- [x] Effective POM, dependency tree, archetypes, `gradle init`
- [~] Multi-module per-module runs (`-pl -am`). Built, not tried on a large build
- [~] Gradle Kotlin DSL scripts with `val` versions or `platform()` are not analyzed for conflicts
- [ ] Liquibase

## Spring

- [x] application.properties and YAML completion, hover with type, default and description, unknown key warnings
- [x] Your own @ConfigurationProperties keys with completion and go to definition
- [x] Beans and endpoints pickers, property usages, profile switching
- [x] `.http` request for the endpoint under the cursor
- [x] Annotation hover docs with links for Spring, Boot, Data, JPA, Hibernate, Validation, Lombok and JUnit
- [x] Spring Initializr screen and adding starters to an existing project
- [x] Live metrics, health, env, beans, mappings and logger levels through Actuator
- [~] Bean wiring checks come from the Spring Boot server and are shallower than IntelliJ's
- [ ] Spring Modulith structure view
- [ ] Spring Security matcher inspections

## JPA, Hibernate and databases

- [x] JPQL and HQL completion, diagnostics, hover and go to definition inside `@Query` and `createQuery`
- [x] Native queries checked against the Flyway schema
- [x] Spring Data method name completion and checks
- [x] Entity inspections and Hibernate pitfalls, `ddl-auto` against Flyway
- [x] Generate a repository, DTO, record or projection, an entity from a table, DDL from an entity
- [x] Flyway schema from migrations, SQL completion, migrations generated from entity changes, next version
- [x] Jump between entity, repository, table and migration
- [x] Datasources read like Spring Boot reads them, including compose services
- [x] Schema browser, SQL console with completion, paged grid with editing, Redis browser
- [~] MySQL, SQL Server and Oracle consoles. Built on JDBC, only H2 and Postgres were tested live
- [~] In-memory H2 inside a running app needs its TCP server or console turned on
- [ ] Entity designer
- [ ] Liquibase changelogs

## Web

- [x] Thymeleaf views, fragments, model attributes, messages and URLs, both ways
- [~] Model attribute types only infer from simple cases, others show `?`
- [ ] URL completion in MockMvc and RestTemplate strings
- [ ] OpenAPI generation from endpoints

## Operations

- [x] Dockerfile, .dockerignore, compose services, Buildpacks images, containers panel
- [x] logback-spring.xml and log4j2 generation, log levels in config and live, completion in logging XML
