---@mod java-tools.java.annotations annotation docs
---
---@brief [[
---Short descriptions and links to the official docs for the annotations of Spring,
---Spring Data, Spring Boot, Jakarta Persistence, Hibernate, Bean Validation, Lombok,
---JUnit and Mockito. Hover shows them next to what jdtls says.
---@brief ]]

local M = {}

local SPRING = 'https://docs.spring.io/spring-framework/docs/current/javadoc-api/'
local BOOT = 'https://docs.spring.io/spring-boot/api/java/'
local DATA = 'https://docs.spring.io/spring-data/jpa/docs/current/api/'
local JPA = 'https://jakarta.ee/specifications/persistence/3.2/apidocs/jakarta.persistence/jakarta/persistence/'
local HIB = 'https://docs.jboss.org/hibernate/orm/7.0/javadocs/org/hibernate/annotations/'
local VAL = 'https://jakarta.ee/specifications/bean-validation/3.1/apidocs/jakarta/validation/constraints/'
local LOMBOK = 'https://projectlombok.org/features/'
local JUNIT = 'https://docs.junit.org/current/api/org.junit.jupiter.api/org/junit/jupiter/api/'

---@type table<string, { [1]: string, [2]: string, group: string }>
M.DOCS = {}

local function add(group, base, list)
  for name, v in pairs(list) do
    local url = v[2]

    if url and not url:match('^https?://') then
      url = base .. url
    end

    -- Same simple name in two libraries (Spring @Value, Lombok @Value): keep both.
    local key = M.DOCS[name] and (group .. ':' .. name) or name
    M.DOCS[key] = { v[1], url, group = group }
  end
end

add('Spring', SPRING, {
  Component = {
    'Marks a class as a Spring bean found by component scanning.',
    'org/springframework/stereotype/Component.html',
  },
  Service = { 'A @Component that holds business logic.', 'org/springframework/stereotype/Service.html' },
  Repository = {
    'A @Component for data access. Persistence exceptions are translated to DataAccessException.',
    'org/springframework/stereotype/Repository.html',
  },
  Controller = {
    'A @Component that handles web requests and returns views.',
    'org/springframework/stereotype/Controller.html',
  },
  RestController = {
    '@Controller + @ResponseBody: every handler writes its return value to the response body.',
    'org/springframework/web/bind/annotation/RestController.html',
  },
  Configuration = {
    'A class that declares @Bean methods. Proxied so inter-bean calls return the same bean.',
    'org/springframework/context/annotation/Configuration.html',
  },
  Bean = {
    'The method returns a bean managed by the container. The bean name is the method name.',
    'org/springframework/context/annotation/Bean.html',
  },
  Autowired = {
    'Injects a bean by type. Prefer constructor injection; a single constructor needs no @Autowired.',
    'org/springframework/beans/factory/annotation/Autowired.html',
  },
  Qualifier = {
    'Picks one bean when several have the same type.',
    'org/springframework/beans/factory/annotation/Qualifier.html',
  },
  Primary = {
    'This bean wins when several have the same type.',
    'org/springframework/context/annotation/Primary.html',
  },
  Value = {
    'Injects a property or SpEL value: @Value("${app.name:default}").',
    'org/springframework/beans/factory/annotation/Value.html',
  },
  Profile = {
    'The bean only exists when one of the given profiles is active.',
    'org/springframework/context/annotation/Profile.html',
  },
  Scope = {
    'Bean scope: singleton (default), prototype, request, session...',
    'org/springframework/context/annotation/Scope.html',
  },
  Lazy = { 'Creates the bean on first use instead of at startup.', 'org/springframework/context/annotation/Lazy.html' },
  Import = { 'Imports other @Configuration classes.', 'org/springframework/context/annotation/Import.html' },
  ComponentScan = { 'Packages to scan for components.', 'org/springframework/context/annotation/ComponentScan.html' },
  Transactional = {
    'Runs the method in a transaction. Only works on public methods called through the proxy, not from the same class.',
    'org/springframework/transaction/annotation/Transactional.html',
  },
  Async = {
    'Runs the method on a task executor. Needs @EnableAsync.',
    'org/springframework/scheduling/annotation/Async.html',
  },
  Scheduled = {
    'Runs the method on a schedule: fixedRate, fixedDelay or cron. Needs @EnableScheduling.',
    'org/springframework/scheduling/annotation/Scheduled.html',
  },
  EventListener = {
    'The method handles application events of its parameter type.',
    'org/springframework/context/event/EventListener.html',
  },
  TransactionalEventListener = {
    'Handles the event at a transaction phase, AFTER_COMMIT by default.',
    'org/springframework/transaction/event/TransactionalEventListener.html',
  },
  Cacheable = {
    'Caches the result by arguments. Needs @EnableCaching.',
    'org/springframework/cache/annotation/Cacheable.html',
  },
  CacheEvict = { 'Removes entries from a cache.', 'org/springframework/cache/annotation/CacheEvict.html' },
  RequestMapping = {
    'Maps requests to a handler by path, method, params, headers, consumes and produces.',
    'org/springframework/web/bind/annotation/RequestMapping.html',
  },
  GetMapping = { 'Maps HTTP GET requests to the method.', 'org/springframework/web/bind/annotation/GetMapping.html' },
  PostMapping = {
    'Maps HTTP POST requests to the method.',
    'org/springframework/web/bind/annotation/PostMapping.html',
  },
  PutMapping = { 'Maps HTTP PUT requests to the method.', 'org/springframework/web/bind/annotation/PutMapping.html' },
  DeleteMapping = {
    'Maps HTTP DELETE requests to the method.',
    'org/springframework/web/bind/annotation/DeleteMapping.html',
  },
  PatchMapping = {
    'Maps HTTP PATCH requests to the method.',
    'org/springframework/web/bind/annotation/PatchMapping.html',
  },
  PathVariable = {
    'Binds a {placeholder} of the URL path.',
    'org/springframework/web/bind/annotation/PathVariable.html',
  },
  RequestParam = { 'Binds a query or form parameter.', 'org/springframework/web/bind/annotation/RequestParam.html' },
  RequestBody = {
    'Reads the request body with a message converter (JSON by default).',
    'org/springframework/web/bind/annotation/RequestBody.html',
  },
  RequestHeader = { 'Binds a request header.', 'org/springframework/web/bind/annotation/RequestHeader.html' },
  ResponseBody = {
    'Writes the return value to the response body instead of resolving a view.',
    'org/springframework/web/bind/annotation/ResponseBody.html',
  },
  ResponseStatus = {
    'Sets the HTTP status of the response.',
    'org/springframework/web/bind/annotation/ResponseStatus.html',
  },
  ExceptionHandler = {
    'Handles exceptions thrown by handlers of this controller, or all with @ControllerAdvice.',
    'org/springframework/web/bind/annotation/ExceptionHandler.html',
  },
  ControllerAdvice = {
    'Shares @ExceptionHandler, @ModelAttribute and @InitBinder methods across controllers.',
    'org/springframework/web/bind/annotation/ControllerAdvice.html',
  },
  RestControllerAdvice = {
    '@ControllerAdvice + @ResponseBody.',
    'org/springframework/web/bind/annotation/RestControllerAdvice.html',
  },
  ModelAttribute = {
    'Adds the return value to the model, or binds request data to a parameter.',
    'org/springframework/web/bind/annotation/ModelAttribute.html',
  },
  CrossOrigin = {
    'Allows cross-origin requests to the handler.',
    'org/springframework/web/bind/annotation/CrossOrigin.html',
  },
  Validated = {
    'Validates arguments with groups, and enables method validation on the class.',
    'org/springframework/validation/annotation/Validated.html',
  },
  PreAuthorize = {
    'Checks a SpEL expression before the call: @PreAuthorize("hasRole(\'ADMIN\')"). Needs @EnableMethodSecurity.',
    'https://docs.spring.io/spring-security/reference/servlet/authorization/method-security.html',
  },
  EnableWebSecurity = {
    'Turns on Spring Security web configuration.',
    'https://docs.spring.io/spring-security/reference/servlet/configuration/java.html',
  },
  EnableMethodSecurity = {
    'Turns on @PreAuthorize, @PostAuthorize and friends.',
    'https://docs.spring.io/spring-security/reference/servlet/authorization/method-security.html',
  },
})

add('Spring Boot', BOOT, {
  SpringBootApplication = {
    '@Configuration + @EnableAutoConfiguration + @ComponentScan of this package and below.',
    'org/springframework/boot/autoconfigure/SpringBootApplication.html',
  },
  ConfigurationProperties = {
    'Binds properties under a prefix to this class. Register it with @EnableConfigurationProperties or '
      .. '@ConfigurationPropertiesScan.',
    'org/springframework/boot/context/properties/ConfigurationProperties.html',
  },
  EnableConfigurationProperties = {
    'Registers @ConfigurationProperties classes as beans.',
    'org/springframework/boot/context/properties/EnableConfigurationProperties.html',
  },
  ConfigurationPropertiesScan = {
    'Finds @ConfigurationProperties classes by package scanning.',
    'org/springframework/boot/context/properties/ConfigurationPropertiesScan.html',
  },
  ConditionalOnProperty = {
    'The bean exists only when a property has a value.',
    'org/springframework/boot/autoconfigure/condition/ConditionalOnProperty.html',
  },
  ConditionalOnMissingBean = {
    'The bean exists only when no other bean of the type does.',
    'org/springframework/boot/autoconfigure/condition/ConditionalOnMissingBean.html',
  },
  ConditionalOnClass = {
    'The bean exists only when a class is on the classpath.',
    'org/springframework/boot/autoconfigure/condition/ConditionalOnClass.html',
  },
  SpringBootTest = {
    'Starts the whole application context for a test.',
    'org/springframework/boot/test/context/SpringBootTest.html',
  },
  WebMvcTest = {
    'Test slice: only the MVC layer, with MockMvc. Mock the services.',
    'https://docs.spring.io/spring-boot/reference/testing/spring-boot-applications.html',
  },
  DataJpaTest = {
    'Test slice: only JPA, with an embedded database and rollback after each test.',
    'https://docs.spring.io/spring-boot/reference/testing/spring-boot-applications.html',
  },
  JsonTest = {
    'Test slice: only JSON mapping.',
    'https://docs.spring.io/spring-boot/reference/testing/spring-boot-applications.html',
  },
  MockitoBean = {
    'Replaces a bean in the test context with a Mockito mock.',
    'https://docs.spring.io/spring-framework/reference/testing/annotations/integration-spring/annotation-'
      .. 'mockitobean.html',
  },
  ServiceConnection = {
    'Connects a Testcontainers container to the app without properties.',
    'https://docs.spring.io/spring-boot/reference/testing/testcontainers.html',
  },
})

add('Spring Data', DATA, {
  Query = {
    'The query this repository method runs. JPQL by default, SQL with nativeQuery = true.',
    'org/springframework/data/jpa/repository/Query.html',
  },
  Modifying = {
    'Marks an @Query as UPDATE or DELETE. Needs @Transactional.',
    'org/springframework/data/jpa/repository/Modifying.html',
  },
  EntityGraph = {
    'Fetches the named attributes in the same query, to avoid N+1 selects.',
    'org/springframework/data/jpa/repository/EntityGraph.html',
  },
  Lock = { 'Lock mode for the query.', 'org/springframework/data/jpa/repository/Lock.html' },
  Param = {
    'Names a parameter for :name in @Query.',
    'https://docs.spring.io/spring-data/commons/docs/current/api/org/springframework/data/repository/query/Param.html',
  },
  EnableJpaRepositories = {
    'Turns on JPA repositories. Spring Boot does it for you.',
    'org/springframework/data/jpa/repository/config/EnableJpaRepositories.html',
  },
  EnableJpaAuditing = {
    'Fills @CreatedDate, @LastModifiedDate, @CreatedBy and @LastModifiedBy.',
    'org/springframework/data/jpa/repository/config/EnableJpaAuditing.html',
  },
  CreatedDate = {
    'Set to the creation time by auditing.',
    'https://docs.spring.io/spring-data/jpa/reference/auditing.html',
  },
  LastModifiedDate = {
    'Set to the last change time by auditing.',
    'https://docs.spring.io/spring-data/jpa/reference/auditing.html',
  },
  CreatedBy = {
    'Set from AuditorAware on creation.',
    'https://docs.spring.io/spring-data/jpa/reference/auditing.html',
  },
  LastModifiedBy = {
    'Set from AuditorAware on every change.',
    'https://docs.spring.io/spring-data/jpa/reference/auditing.html',
  },
})

add('Jakarta Persistence', JPA, {
  Entity = {
    'A class mapped to a table. Needs an @Id and a no-argument constructor, and must not be final.',
    'Entity.html',
  },
  Table = { 'The table of the entity. Defaults to the class name in snake_case with Spring Boot.', 'Table.html' },
  Id = { 'The primary key.', 'Id.html' },
  GeneratedValue = {
    'How the key is generated: IDENTITY (database column), SEQUENCE, UUID, or AUTO.',
    'GeneratedValue.html',
  },
  SequenceGenerator = { 'Sequence used by @GeneratedValue(strategy = SEQUENCE).', 'SequenceGenerator.html' },
  Column = { 'Column mapping: name, nullable, length, precision, scale, unique.', 'Column.html' },
  JoinColumn = { 'The foreign key column of a relation.', 'JoinColumn.html' },
  JoinTable = { 'The join table of a many-to-many or unidirectional one-to-many relation.', 'JoinTable.html' },
  ManyToOne = {
    'Many of this to one target. Owns the foreign key. EAGER by default: use fetch = LAZY.',
    'ManyToOne.html',
  },
  OneToMany = {
    'One of this to many targets. Use mappedBy to the @ManyToOne side, or it needs a join table.',
    'OneToMany.html',
  },
  OneToOne = { 'One to one. EAGER by default.', 'OneToOne.html' },
  ManyToMany = { 'Many to many through a join table. The side with mappedBy is the inverse one.', 'ManyToMany.html' },
  ElementCollection = { 'A collection of basic or embeddable values in its own table.', 'ElementCollection.html' },
  Embedded = { 'Fields of an @Embeddable stored in this table.', 'Embedded.html' },
  Embeddable = { 'A value type stored inside the tables of its owners.', 'Embeddable.html' },
  EmbeddedId = { 'A composite key from an @Embeddable.', 'EmbeddedId.html' },
  MappedSuperclass = { 'Fields inherited by entities. Not an entity itself.', 'MappedSuperclass.html' },
  Inheritance = { 'Inheritance strategy: SINGLE_TABLE, JOINED or TABLE_PER_CLASS.', 'Inheritance.html' },
  Enumerated = {
    'How an enum is stored. Use EnumType.STRING: ORDINAL breaks when constants are reordered.',
    'Enumerated.html',
  },
  Lob = { 'A large object: text or bytes.', 'Lob.html' },
  Transient = { 'Not persisted.', 'Transient.html' },
  Version = { 'Optimistic locking version.', 'Version.html' },
  NamedQuery = { 'A named JPQL query checked at startup.', 'NamedQuery.html' },
  Convert = { 'Converts the attribute with an AttributeConverter.', 'Convert.html' },
  PrePersist = { 'Called before the entity is first saved.', 'PrePersist.html' },
  PreUpdate = { 'Called before an update.', 'PreUpdate.html' },
  EntityListeners = { 'Classes whose callbacks run on entity events.', 'EntityListeners.html' },
  OrderBy = { 'Order of a to-many collection when loaded.', 'OrderBy.html' },
  Index = { 'An index in @Table(indexes = ...).', 'Index.html' },
  UniqueConstraint = { 'A unique constraint in @Table(uniqueConstraints = ...).', 'UniqueConstraint.html' },
})

add('Hibernate', HIB, {
  NaturalId = {
    'A business key, unique and immutable by default. Load it with session.bySimpleNaturalId().',
    'NaturalId.html',
  },
  Formula = { 'A read-only attribute computed by an SQL expression.', 'Formula.html' },
  BatchSize = { 'Loads lazy collections or proxies in batches, against N+1 selects.', 'BatchSize.html' },
  Fetch = { 'Fetch mode: SELECT, JOIN or SUBSELECT.', 'Fetch.html' },
  DynamicUpdate = { 'UPDATE statements set only the changed columns.', 'DynamicUpdate.html' },
  DynamicInsert = { 'INSERT statements leave out null columns.', 'DynamicInsert.html' },
  SQLRestriction = {
    'An SQL condition added to every load of the entity or collection. Replaces @Where.',
    'SQLRestriction.html',
  },
  Where = { 'Deprecated since Hibernate 6.3. Use @SQLRestriction.', 'Where.html' },
  SoftDelete = { 'Deletes set a flag instead of removing the row.', 'SoftDelete.html' },
  Type = { 'A custom UserType for the attribute.', 'Type.html' },
  JdbcTypeCode = { 'The JDBC type, like SqlTypes.JSON for a JSON column.', 'JdbcTypeCode.html' },
  CreationTimestamp = { 'Set to the current time on insert.', 'CreationTimestamp.html' },
  UpdateTimestamp = { 'Set to the current time on every update.', 'UpdateTimestamp.html' },
  ColumnDefault = { 'Default value in generated DDL.', 'ColumnDefault.html' },
  Filter = { 'A filter enabled per session.', 'Filter.html' },
  FilterDef = { 'Declares a filter and its parameters.', 'FilterDef.html' },
  Immutable = { 'The entity or collection is never updated.', 'Immutable.html' },
  OnDelete = { 'ON DELETE action of the foreign key in generated DDL.', 'OnDelete.html' },
  Cache = { 'Second-level cache strategy for the entity or collection.', 'Cache.html' },
  Audited = {
    'Hibernate Envers keeps the history of the entity in _AUD tables.',
    'https://docs.jboss.org/hibernate/orm/7.0/javadocs/org/hibernate/envers/Audited.html',
  },
  NotAudited = {
    'Envers leaves this attribute out of the history.',
    'https://docs.jboss.org/hibernate/orm/7.0/javadocs/org/hibernate/envers/NotAudited.html',
  },
})

add('Bean Validation', VAL, {
  NotNull = { 'Must not be null.', 'NotNull.html' },
  NotBlank = { 'Must contain a non-whitespace character.', 'NotBlank.html' },
  NotEmpty = { 'Must not be null or empty.', 'NotEmpty.html' },
  Size = { 'Length or size between min and max.', 'Size.html' },
  Min = { 'Number at least the value.', 'Min.html' },
  Max = { 'Number at most the value.', 'Max.html' },
  Email = { 'Must be a well-formed email address.', 'Email.html' },
  Pattern = { 'Must match the regular expression.', 'Pattern.html' },
  Positive = { 'Must be greater than 0.', 'Positive.html' },
  Past = { 'Must be a date in the past.', 'Past.html' },
  Future = { 'Must be a date in the future.', 'Future.html' },
  Valid = {
    'Validates the nested object too.',
    'https://jakarta.ee/specifications/bean-validation/3.1/apidocs/jakarta/validation/valid',
  },
})

add('Lombok', LOMBOK, {
  Getter = { 'Generates getters.', 'GetterSetter' },
  Setter = { 'Generates setters.', 'GetterSetter' },
  Data = { '@Getter @Setter @ToString @EqualsAndHashCode @RequiredArgsConstructor. Avoid on JPA entities.', 'Data' },
  Value = { 'An immutable class: final fields, getters, equals, hashCode, toString, all-args constructor.', 'Value' },
  Builder = { 'Generates a builder: Type.builder().a(1).build().', 'Builder' },
  NoArgsConstructor = { 'Generates a constructor without arguments. JPA entities need one.', 'constructor' },
  AllArgsConstructor = { 'Generates a constructor with every field.', 'constructor' },
  RequiredArgsConstructor = {
    'Constructor for final and @NonNull fields. Handy for constructor injection.',
    'constructor',
  },
  ToString = { 'Generates toString(). Exclude lazy relations on entities.', 'ToString' },
  EqualsAndHashCode = { 'Generates equals and hashCode. On entities, compare by id only.', 'EqualsAndHashCode' },
  Slf4j = { 'Adds private static final org.slf4j.Logger log.', 'log' },
  Log4j2 = { 'Adds a Log4j2 logger named log.', 'log' },
  NonNull = { 'Null check on parameters and setters.', 'NonNull' },
  SneakyThrows = { 'Throws checked exceptions without declaring them.', 'SneakyThrows' },
  With = { 'Generates withX methods that return a copy.', 'With' },
  Singular = { 'Builder adds one element at a time to a collection.', 'BuilderSingular' },
  Cleanup = { 'Closes the resource at the end of the scope.', 'Cleanup' },
  Accessors = { 'Accessor naming: fluent, chain, prefix.', 'experimental/Accessors' },
  FieldDefaults = { 'Default modifiers for fields, like makeFinal and level = PRIVATE.', 'experimental/FieldDefaults' },
  SuperBuilder = { 'A builder that works with inheritance.', 'experimental/SuperBuilder' },
})

add('JUnit', JUNIT, {
  Test = { 'A test method.', 'Test.html' },
  ParameterizedTest = {
    'Runs once per argument set from a source like @ValueSource or @CsvSource.',
    'https://docs.junit.org/current/user-guide/#writing-tests-parameterized-tests',
  },
  BeforeEach = { 'Runs before each test.', 'BeforeEach.html' },
  AfterEach = { 'Runs after each test.', 'AfterEach.html' },
  BeforeAll = { 'Runs once before all tests. Static unless the class is PER_CLASS.', 'BeforeAll.html' },
  AfterAll = { 'Runs once after all tests.', 'AfterAll.html' },
  DisplayName = { 'Name shown in reports.', 'DisplayName.html' },
  Disabled = { 'Skips the test.', 'Disabled.html' },
  Nested = { 'An inner class of tests.', 'Nested.html' },
  Tag = { 'Tags tests for filtering.', 'Tag.html' },
  Mock = {
    'Mockito creates a mock. Needs @ExtendWith(MockitoExtension.class).',
    'https://javadoc.io/doc/org.mockito/mockito-core/latest/org.mockito/org/mockito/Mock.html',
  },
  InjectMocks = {
    'Mockito builds the class under test with the mocks.',
    'https://javadoc.io/doc/org.mockito/mockito-core/latest/org.mockito/org/mockito/InjectMocks.html',
  },
  ExtendWith = { 'Registers JUnit extensions, like MockitoExtension or SpringExtension.', 'extension/ExtendWith.html' },
})

local PACKAGES = {
  ['Spring'] = 'org.springframework',
  ['Spring Boot'] = 'org.springframework.boot',
  ['Spring Data'] = 'org.springframework.data',
  ['Jakarta Persistence'] = 'jakarta.persistence',
  ['Hibernate'] = 'org.hibernate',
  ['Bean Validation'] = 'jakarta.validation',
  ['Lombok'] = 'lombok',
  ['JUnit'] = 'org.junit',
}

---Markdown for an annotation, or nil when it is unknown.
---@param name string Simple name.
---@param imports? string[] Imports of the file, to tell same-named annotations apart.
---@return string|nil
function M.markdown(name, imports)
  local d = M.DOCS[name]

  for _, imp in ipairs(imports or {}) do
    local last = imp:match('([%w_]+)$')

    if last == name or last == '*' then
      for group, pkg in pairs(PACKAGES) do
        local alt = M.DOCS[group .. ':' .. name]

        if alt and vim.startswith(imp, pkg) then
          d = alt
        end
      end
    end
  end

  if not d then
    return nil
  end

  return ('**@%s** · %s\n\n%s\n\n[Docs](%s)'):format(name, d.group, d[1], d[2])
end

return M
