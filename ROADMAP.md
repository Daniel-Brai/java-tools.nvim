# Roadmap

What java-tools.nvim covers for Java, Spring Boot, JPA and the builds around them.

- `[x]` works and was tested against real servers and projects
- `[~]` works but is partial in some cases, the note says how
- `[ ]` not there yet

## Java editing

- [x] Completion, diagnostics, quick fixes, inlay hints and code lenses from jdtls
- [x] Generate constructors, getters and setters, equals and hashCode, toString, delegates, override and implement
- [x] Builders for classes, records and generic types, or `@Builder` in Lombok projects
- [x] New files: class, interface, enum, record, annotation, exception, controller, service, repository, entity, configuration, test
- [x] Refactor: extract method, variable, constant, field and interface, inline, change signature, move, introduce parameter, rename
- [x] Safe delete with a usage preview
- [x] Imports added as you type when one class fits, a picker when several do, sorted into place
- [x] Generated code and fixes write Java the way people do: package, import groups in the project's order and the type set apart by blank lines, unused imports dropped
- [x] Live templates and postfix completion, plus your own templates
- [x] Structural search and replace with a catalog of fixes
- [x] Search classes and symbols across the project and libraries, hierarchies, implementations, usages, super method
- [x] Library sources and decompiled classes with navigation inside them, javap bytecode
- [x] Formatting, format on save, Eclipse code styles and `.idea` code style files
- [x] Lombok in jdtls, delombok
- [x] Error Prone, SpotBugs, PMD and Checkstyle findings as diagnostics from the build's own plugins, run through Maven or Gradle, with suppress and docs code actions, quickfix, run on save and setup of SpotBugs or PMD
- [x] OpenRewrite upgrades that fit the project's versions, run as a dry run through Maven or Gradle (multi-module too) with a per-file diff review, `git apply` of the accepted files and a jdtls reimport, `:Java migrate` to start
- [x] Per-project Java version, the newest Java release and the LTS ones to install with SDKMAN or Adoptium

## Concurrency

- [x] Virtual threads: pinning on Java 21 to 23, pooled or unclosed virtual executors, ThreadLocal where ScopedValue fits
- [x] Structured concurrency and scoped values judged by the project's Java, from the preview APIs of 21 to the final ones of 28, with `--enable-preview` added to the build and to runs
- [x] CompletableFuture stages that are dropped or block, `@Async` mistakes, blocking calls inside Reactor operators, with fixes that compile
- [x] Live templates for scopes, virtual-thread executors, scoped values and CompletableFuture fan-out
- [x] A live view of a running app's threads, virtual ones included, grouped by scope

## Modern Java

- [x] Hints judged by the project's Java version, with preview features only when the build enables preview
- [x] Pattern matching for instanceof: in `if`, after an early return and in `equals`
- [x] Switch statements as switch expressions, `instanceof` chains as switches over patterns, record patterns
- [x] Data classes, plain or Lombok `@Value`, as records, never entities, embeddables or Spring beans
- [x] Concatenated lines as text blocks with the right indentation and escapes, `var` for obvious types (off by default)
- [x] Sealed hierarchies, `isBlank`, `List.of` and `Map.of`, `Stream.toList()`, `Optional.isEmpty()`
- [x] "Modernize this file" applies every fix that is safe everywhere, `:Java modern file`

## Run, test and debug

- [x] Run the test under the cursor, a class, file, package or everything, without nvim-dap
- [x] Results inline, failures as diagnostics and quickfix, a results panel, rerun failed, rerun last
- [x] Expected and actual of a failed assertion side by side in a diff
- [x] Debug tests and main classes through nvim-dap
- [x] Attach to a remote JVM, conditional breakpoints and hot swap on save
- [x] Navigate between a class and its test, and create the test when it's missing
- [x] Run configurations with VM options, program args, env vars, profiles, JDK and working dir
- [x] Run configurations imported from `.idea`
- [x] `:Java run` on a Java file outside any Maven or Gradle build: reads whether it is a compact source file, has an instance main, uses `import module` or needs sibling files, and runs it on the JDK that fits (Java 11 source launcher, 21 to 24 preview with `--enable-preview --source`, 22 multi-file, 25 final, javac into the cache for older JDKs), or says which Java version it needs and why
- [x] Run and Debug code lenses above every main (classic, instance or no-arg where the project's Java allows it, compact source file, `@SpringBootApplication`), read from the scan so they cost nothing
- [x] Run from a lens or `<leader>jxp` at once with no picker, in the output split at the bottom, reused by the next run; click on a lens at the end of the line to run it
- [x] Debug the same targets (Spring Boot, plain mains, files outside a build compiled with `-g`) through nvim-dap, with breakpoint, conditional, logpoint, step over, into and out, continue, run to cursor, evaluate and terminate keys, values in nvim-dap-ui, nvim-dap-virtual-text or nvim-dap's own scopes
- [x] Running apps panel with logs, stop and restart
- [x] Groups that start several services together
- [x] Coverage of main sources with line and branch signs, and a per-file report worst first

## Maven and Gradle

- [x] Gradle on par with Maven: version hints with a one-key bump, catalog accessor completion and navigation, named catalogs, task completion, skip-tests and cache toggles, effective build, dependency tree
- [x] Vulnerabilities from OSV on every dependency and plugin (inline, property, variable, catalog, BOM-managed and transitive), with a bump to the first fixed release that has none, and `:Java deps audit` for the project
- [x] License report for the resolved tree of Maven and Gradle builds, grouped by SPDX id, with a deny list (`:Java deps licenses`)
- [x] Wrapper upgrades for Gradle and Maven, checked against the installed JDKs and the Spring Boot version
- [x] Panels with lifecycle, plugins, profiles, tasks, modules and dependencies
- [x] Goals and tasks per module in a terminal with errors in quickfix, offline and skip tests toggles, history
- [x] Maven Central search inside Neovim, add with BOM-managed versions left out, background reimport
- [x] Dependency upgrades for dependencies, plugins, parent and version catalogs
- [x] Dependency conflicts per module as diagnostics with fixes: version change, exclusion, dependencyManagement, Gradle constraints
- [x] Multi-module Maven builds and Gradle builds with included builds
- [x] Gradle Kotlin DSL and Groovy scripts, `val` and `ext` versions, `platform()`
- [x] Gradle runs on a JDK its wrapper supports, Java 27 included
- [x] pom.xml completion of coordinates, schema-aware XML through LemMinX
- [x] Effective POM, dependency tree, archetypes, `gradle init`

## Spring

- [x] Spring AOP: pointcut completion, hover and checks, pointcuts that match nothing, self-invocation that skips the proxy, advice on private or final methods, "advised by" navigation both ways
- [x] Behavior follows the project's Spring Boot, Security, Hibernate, Jackson and JUnit versions, Boot 2 to 4
- [x] application.properties and YAML completion, hover with type, default, description and possible values
- [x] Your own @ConfigurationProperties keys with completion, possible values and go to definition
- [x] Bean wiring checks with `@Qualifier` and `@Primary` fixes, judged per profile and property value
- [x] Beans and endpoints pickers, property usages, profile switching
- [x] SpEL completion, hover and checks in `@Value`, `@Cacheable`, event conditions, `@Query` and method security
- [x] Spring Security matcher paths, method security setup, deprecated APIs judged by the Security version in use
- [x] MapStruct: unmapped target properties by policy, unknown and misspelled `@Mapping` names through nested types, conversions the processor refuses, ambiguous sources, quick fixes, `@Mapping` completion, definition and hover, checked against the real processor
- [x] MapStruct mapper generation: `@Mapper` interface or hand-written Java for the build's Java version, new record DTOs
- [x] `.http` request for the endpoint under the cursor
- [x] Run `.http` requests with rest.nvim or kulala.nvim, both optional: a Send request lens, a `local` environment file, run request or file
- [x] Annotation hover docs with links for Spring, Boot, Data, JPA, Hibernate, Validation, Lombok and JUnit
- [x] Spring Initializr screen and adding starters to an existing project
- [x] New plain Java projects with `:Java new java`: Maven, Gradle with the Kotlin DSL or the Groovy DSL, an application, a library, both, or several libraries and applications that use each other (cycles refused). Maven gets a parent pom and one pom per module, Gradle a version catalog and one `buildSrc` convention plugin, each module a class, a test and a `main`, plus a README, `.gitignore` and the wrapper
- [x] Live metrics, health, env, beans, mappings and logger levels through Actuator
- [x] Spring Modulith module boundaries through imports and qualified names, events and verification
- [x] Spring Cloud services panel, Gateway routes, Feign and HTTP clients, Kafka topics, Resilience4j names
- [x] Spring Cloud, Modulith, Spring AI and other BOM versions checked against the Spring Boot version, from start.spring.io

## JPA, Hibernate and databases

- [x] JPQL and HQL completion, diagnostics, hover and go to definition inside `@Query` and `createQuery`
- [x] Native queries checked against the migration schema
- [x] Spring Data method name completion and checks
- [x] Repositories of every Spring Data store, through your own base interfaces and `@RepositoryDefinition`, with other stores' `@Query` left alone and R2DBC `@Query` read as SQL
- [x] Entity inspections, reserved-word columns per database, Hibernate pitfalls, `ddl-auto` against migrations
- [x] Generate a repository, DTO, record or projection, an entity from a table, DDL from an entity
- [x] Entity designer for attributes and relations
- [x] Flyway schema from migrations, SQL completion, migrations generated from entity changes, next version
- [x] Liquibase changelogs with the same schema model and generated change sets
- [x] Flyway and Liquibase goals with live status: applied, pending, failed and checksum mismatches
- [x] Jump between entity, repository, table and migration
- [x] Datasources read like Spring Boot reads them, including compose services
- [x] Schema browser, SQL console with completion, paged grid with editing, Redis browser
- [x] Postgres, MySQL, MariaDB, SQL Server, Oracle and H2, each run live in a container
- [x] H2 inside a running app through its console or a TCP server
- [x] JPQL console: run a `@Query`, `createQuery`, named query or derived Spring Data method through Hibernate, parameters in one form, rows in the database grid, the generated SQL beside them
- [x] N+1 detection: SQL logging for a run of the run tool, statements grouped by request, repeated selects by id flagged with entity and place
- [x] Debug-time capture: every statement of the app under the debugger with values, time, rows and place, N+1 flags, from Hibernate 5.6 to 7, nothing stopped
- [x] Replay of a captured statement in the SQL console, its values written as that database's literals, or of its repository method in the JPQL console
- [x] Plans of a statement per database, plain and measured: EXPLAIN and EXPLAIN ANALYZE, Oracle's DBMS_XPLAN with DISPLAY_CURSOR, SQL Server's SHOWPLAN and STATISTICS PROFILE
- [x] Liquibase through Maven and Gradle, run live: update, status, rollback, checksum mismatches, setup for both builds

## Web

- [x] Thymeleaf views, fragments, model attributes, messages and URLs, both ways
- [x] Thymeleaf model types through pages, streams, reactive types and local variables, with `Page` properties as you type
- [x] URL completion, go to definition and checks in MockMvc, WebTestClient and RestTemplate strings
- [x] OpenAPI specs through springdoc, spec diffs, `.http` files and OpenAPI Generator

## Safety and speed

- [x] A trust prompt before a project's build is imported, with trusted folders and `:Java trust`
- [x] No shell ever sees a project value, secrets never reach a command line or a generated file, downloads are checked against published checksums and installed atomically
- [x] Datasource placeholders resolve from project files only, and a remote database host needs your confirmation first
- [x] Servers stop with Neovim, jdtls grows from 100 MB, and JVM flags are checked per JDK so a new Java release can't stop jdtls from starting
- [x] An edit inside a method body costs about 2 ms of model work on a 3000-file project, and completion about 1 ms per keystroke on a 5000-line file

## Operations

- [x] Dockerfile, .dockerignore, compose services, Buildpacks images, containers panel
- [x] Testcontainers: `@Container`, `@ServiceConnection`, `@DynamicPropertySource` and `TestXxxApplication` read from the index, checks by Boot version with fixes, hover, `up` and `down` with `docker run`, Kafka included, running containers as database datasources
- [x] logback-spring.xml and log4j2-spring.xml (logback.xml and log4j2.xml outside Spring) with the MDC keys of the project and the trace ids in the pattern, log levels in config and live, completion in logging XML and of MDC keys in `%X{...}` and `MDC.get("...")`
- [x] Synchronous or asynchronous logging chosen when a config is created, and converted both ways on one that exists, to give back the file it was: an `AsyncAppender` around each appender Logback loggers use (or only in prod), `AsyncLogger` and `AsyncRoot` or the all-async context selector in Log4j2 with the LMAX Disruptor added to and removed from the build, structured logging from Spring Boot 3.4 and logstash-logback-encoder before, Spring Boot from Logback to Log4j2
- [x] MDC: a request id filter for the servlet stack (javax or jakarta) and WebFlux, a `TaskDecorator` with its `@Async` executor, a wrapper for Runnable, Callable and CompletableFuture
- [x] SLF4J checks with quick fixes judged by the project's SLF4J: `{}` placeholders for `+` and `String.format`, placeholder counts, the exception as the last argument, costly debug arguments (fluent API from SLF4J 2, an `isDebugEnabled()` guard before), logger declarations, other logging APIs, `System.out` and `printStackTrace` with a logger added or `@Slf4j`
