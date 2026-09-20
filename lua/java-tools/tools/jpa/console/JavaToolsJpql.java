import jakarta.persistence.Embeddable;
import jakarta.persistence.Entity;
import jakarta.persistence.MappedSuperclass;
import jakarta.persistence.Parameter;
import jakarta.persistence.Query;
import jakarta.persistence.metamodel.Attribute;
import jakarta.persistence.metamodel.EntityType;
import jakarta.persistence.metamodel.SingularAttribute;
import java.io.File;
import java.io.IOException;
import java.lang.reflect.Field;
import java.lang.reflect.Member;
import java.lang.reflect.Method;
import java.math.BigDecimal;
import java.math.BigInteger;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.LocalTime;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Comparator;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.stream.Stream;
import org.hibernate.Session;
import org.hibernate.SessionFactory;
import org.hibernate.Transaction;
import org.hibernate.boot.MetadataSources;
import org.hibernate.boot.registry.StandardServiceRegistry;
import org.hibernate.boot.registry.StandardServiceRegistryBuilder;
import org.hibernate.resource.jdbc.spi.StatementInspector;

/**
 * Hibernate helper of the JPQL console in java-tools.nvim.
 *
 * <p>It runs next to {@link JavaToolsDb}, which it is compiled with and whose JSON and reply code it shares. It boots
 * a Hibernate SessionFactory from the compiled entity classes of the project, on the runtime classpath jdtls
 * resolved, against the datasource the database tool resolved. The schema is only validated, never created or
 * changed. A query runs in a read-only transaction that is always rolled back, and the SQL Hibernate generated for
 * it goes back with the rows.
 */
public class JavaToolsJpql {

    private static final Map<String, SessionFactory> FACTORIES = new HashMap<>();
    private static final ThreadLocal<List<String>> CAPTURED_SQL = new ThreadLocal<>();

    private static final Pattern SELECT_ONLY =
            Pattern.compile("^\\s*(select|from|with)\\b", Pattern.CASE_INSENSITIVE);
    private static final Pattern GENERIC_COLLECTION =
            Pattern.compile("^(?:java\\.util\\.)?(List|Set|Collection|Iterable)<\\s*(.+)>$");
    private static final Pattern FROM_CLAUSE =
            Pattern.compile("\\bfrom\\s+([\\w.]+)(?:\\s+(?:as\\s+)?(\\w+))?", Pattern.CASE_INSENSITIVE);
    private static final Pattern SELECT_LIST = Pattern.compile(
            "^\\s*select\\s+(?:distinct\\s+)?(.*?)\\s+from\\b", Pattern.CASE_INSENSITIVE | Pattern.DOTALL);
    private static final Pattern ALIAS = Pattern.compile("\\s+as\\s+(\\w+)$", Pattern.CASE_INSENSITIVE);

    private static final String CLASS_EXTENSION = ".class";
    private static final String CAMEL_CASE_NAMING =
            "org.hibernate.boot.model.naming.CamelCaseToUnderscoresNamingStrategy";

    /** Records every statement Hibernate prepares while a query runs, and leaves it unchanged. */
    public static class Capture implements StatementInspector {

        @Override
        public String inspect(String sql) {
            List<String> captured = CAPTURED_SQL.get();
            if (captured != null) {
                captured.add(sql);
            }
            return sql;
        }
    }

    public static void main(String[] args) throws Exception {
        ExecutorService worker = Executors.newSingleThreadExecutor();
        JavaToolsDb.send(Map.of("id", 0, "ok", true, "ready", true));
        JavaToolsDb.readRequests(request -> worker.submit(() -> handle(request)));
        JavaToolsDb.awaitTermination(List.of(worker));
        FACTORIES.values().forEach(SessionFactory::close);
        System.exit(0);
    }

    private static void handle(Map<String, Object> request) {
        Object id = request.get("id");
        try {
            String operation = String.valueOf(request.get("op"));
            switch (operation) {
                case "run" -> JavaToolsDb.reply(id, run(request));
                case "disconnect" -> {
                    SessionFactory old = FACTORIES.remove(String.valueOf(request.get("key")));
                    if (old != null) {
                        old.close();
                    }
                    JavaToolsDb.reply(id, Map.of());
                }
                default -> throw new IllegalArgumentException("unknown op " + operation);
            }
        } catch (Throwable e) {
            JavaToolsDb.fail(id, mostUsefulCause(e));
        }
    }

    /** The deepest cause with a message is the useful one: a syntax error, a missing table. */
    private static Throwable mostUsefulCause(Throwable error) {
        Throwable best = error;
        for (Throwable cause = error; cause != null && cause.getCause() != cause; cause = cause.getCause()) {
            if (cause.getMessage() != null) {
                best = cause;
            }
        }
        return best;
    }

    private static List<String> strings(Object value) {
        List<String> strings = new ArrayList<>();
        if (value instanceof Collection<?> items) {
            for (Object item : items) {
                strings.add(String.valueOf(item));
            }
        }
        return strings;
    }

    /** The entity, mapped superclass and embeddable classes found in the given class directories. */
    private static List<Class<?>> mappedClasses(List<String> directories) throws IOException {
        List<Class<?>> mapped = new ArrayList<>();
        for (String directory : directories) {
            Path base = Paths.get(directory);
            if (!Files.isDirectory(base)) {
                continue;
            }
            try (Stream<Path> files = Files.walk(base)) {
                Iterable<Path> classFiles = files.filter(path -> path.toString().endsWith(CLASS_EXTENSION))::iterator;
                for (Path classFile : classFiles) {
                    loadMapped(className(base, classFile), mapped);
                }
            }
        }
        return mapped;
    }

    private static String className(Path base, Path classFile) {
        String relative = base.relativize(classFile).toString();
        String withoutExtension = relative.substring(0, relative.length() - CLASS_EXTENSION.length());
        return withoutExtension.replace(File.separatorChar, '.');
    }

    private static void loadMapped(String className, List<Class<?>> into) {
        try {
            Class<?> type = Class.forName(className, false, JavaToolsJpql.class.getClassLoader());
            if (type.isAnnotationPresent(Entity.class) || type.isAnnotationPresent(MappedSuperclass.class)
                    || type.isAnnotationPresent(Embeddable.class)) {
                into.add(type);
            }
        } catch (Throwable skipped) {
            // A class that cannot load is not an entity of this project.
        }
    }

    /** The first of the class names that is on the classpath, or null. */
    private static String firstAvailable(String... classNames) {
        for (String className : classNames) {
            try {
                Class.forName(className);
                return className;
            } catch (Throwable ignored) {
                // Try the next name.
            }
        }
        return null;
    }

    private static SessionFactory factory(Map<String, Object> request) throws IOException {
        String key = String.valueOf(request.get("key"));
        SessionFactory known = FACTORIES.get(key);
        if (known != null) {
            return known;
        }

        StandardServiceRegistry registry = registryBuilder(request).build();
        try {
            MetadataSources sources = new MetadataSources(registry);
            for (Class<?> type : mappedClasses(strings(request.get("classes")))) {
                sources.addAnnotatedClass(type);
            }
            SessionFactory created = sources.buildMetadata().buildSessionFactory();
            FACTORIES.put(key, created);
            return created;
        } catch (RuntimeException e) {
            StandardServiceRegistryBuilder.destroy(registry);
            throw e;
        }
    }

    private static StandardServiceRegistryBuilder registryBuilder(Map<String, Object> request) {
        StandardServiceRegistryBuilder builder = new StandardServiceRegistryBuilder();
        builder.applySetting("hibernate.connection.url", request.get("url"));
        if (request.get("user") != null) {
            builder.applySetting("hibernate.connection.username", request.get("user"));
        }
        if (request.get("password") != null) {
            builder.applySetting("hibernate.connection.password", request.get("password"));
        }
        if (request.get("driver") != null) {
            builder.applySetting("hibernate.connection.driver_class", request.get("driver"));
        }
        builder.applySetting("hibernate.connection.pool_size", "2");
        builder.applySetting("hibernate.hbm2ddl.auto", "validate");
        builder.applySetting("hibernate.session_factory.statement_inspector", Capture.class.getName());
        builder.applySetting("hibernate.physical_naming_strategy", CAMEL_CASE_NAMING);
        String implicitNaming = firstAvailable("org.springframework.boot.hibernate.SpringImplicitNamingStrategy",
                "org.springframework.boot.orm.jpa.hibernate.SpringImplicitNamingStrategy");
        if (implicitNaming != null) {
            builder.applySetting("hibernate.implicit_naming_strategy", implicitNaming);
        }
        return builder;
    }

    /** Runs a select query in a read-only transaction that is rolled back, and answers rows plus the SQL. */
    private static Map<String, Object> run(Map<String, Object> request) throws Exception {
        String jpql = String.valueOf(request.get("jpql"));
        if (!SELECT_ONLY.matcher(jpql).find()) {
            throw new IllegalArgumentException("Only select queries run here, this one would change data");
        }

        int maxRows = ((Number) request.get("max")).intValue();
        long startedAt = System.nanoTime();
        SessionFactory sessionFactory = factory(request);
        List<String> sql = new ArrayList<>();
        CAPTURED_SQL.set(sql);

        try (Session session = sessionFactory.openSession()) {
            session.setDefaultReadOnly(true);
            Transaction transaction = session.beginTransaction();
            try {
                session.doWork(connection -> connection.setReadOnly(true));
                Query query = session.createQuery(jpql);
                bind(query, request.get("params"));
                // One row more than wanted tells whether the result was cut.
                query.setMaxResults(maxRows + 1);
                List<?> found = query.getResultList();
                boolean truncated = found.size() > maxRows;
                List<?> kept = truncated ? found.subList(0, maxRows) : found;
                Map<String, Object> resultSet = table(sessionFactory, jpql, kept);
                resultSet.put("more", false);

                Map<String, Object> response = new LinkedHashMap<>();
                response.put("results", List.of(resultSet));
                response.put("sql", sql);
                response.put("truncated", truncated);
                response.put("ms", (System.nanoTime() - startedAt) / 1_000_000);
                return response;
            } finally {
                try {
                    session.doWork(connection -> connection.setReadOnly(false));
                } catch (Throwable ignored) {
                    // The rollback below matters more than restoring the flag.
                }
                transaction.rollback();
            }
        } finally {
            CAPTURED_SQL.remove();
        }
    }

    private static void bind(Query query, Object rawParameters) {
        if (!(rawParameters instanceof Collection<?> parameters)) {
            return;
        }
        for (Object entry : parameters) {
            Map<String, Object> parameter = JavaToolsDb.Json.asObject(entry);
            Object key = parameter.get("name") != null
                    ? parameter.get("name")
                    : ((Number) parameter.get("index")).intValue();
            Object value = convert(textOrNull(parameter.get("value")), textOrNull(parameter.get("type")),
                    declaredType(query, key));
            if (key instanceof String name) {
                query.setParameter(name, value);
            } else {
                query.setParameter((Integer) key, value);
            }
        }
    }

    private static String textOrNull(Object value) {
        return value == null ? null : String.valueOf(value);
    }

    /** The type the query declares for a parameter, or null when it does not say. */
    private static Class<?> declaredType(Query query, Object key) {
        try {
            Parameter<?> declared =
                    key instanceof String name ? query.getParameter(name) : query.getParameter((Integer) key);
            return declared.getParameterType();
        } catch (RuntimeException unknown) {
            // The query does not say, so the type from the method signature has to do.
            return null;
        }
    }

    /** Converts the text of a parameter to the Java type named by the method signature, or to the declared enum. */
    private static Object convert(String text, String type, Class<?> declaredType) {
        if (text == null) {
            return null;
        }
        String typeName = type == null ? "" : type.trim();
        Matcher generic = GENERIC_COLLECTION.matcher(typeName);
        if (generic.matches()) {
            return convertCollection(text, generic.group(1), generic.group(2));
        }
        return switch (typeName) {
            case "String" -> text;
            case "Long", "long" -> Long.valueOf(text);
            case "Integer", "int" -> Integer.valueOf(text);
            case "Short", "short" -> Short.valueOf(text);
            case "Byte", "byte" -> Byte.valueOf(text);
            case "Double", "double" -> Double.valueOf(text);
            case "Float", "float" -> Float.valueOf(text);
            case "Boolean", "boolean" -> Boolean.valueOf(text);
            case "BigDecimal" -> new BigDecimal(text);
            case "BigInteger" -> new BigInteger(text);
            case "LocalDate" -> LocalDate.parse(text);
            case "LocalTime" -> LocalTime.parse(text);
            case "LocalDateTime" -> LocalDateTime.parse(text.replace(' ', 'T'));
            case "Instant" -> Instant.parse(text);
            case "UUID" -> UUID.fromString(text);
            default -> declaredType != null && declaredType.isEnum() ? enumValue(declaredType, text) : text;
        };
    }

    /** A comma separated list for a parameter typed List, Set, Collection or Iterable of something. */
    private static Object convertCollection(String text, String collectionType, String elementType) {
        List<Object> items = new ArrayList<>();
        for (String part : text.split(",")) {
            if (!part.isBlank()) {
                items.add(convert(part.trim(), elementType, null));
            }
        }
        return collectionType.equals("Set") ? new LinkedHashSet<>(items) : items;
    }

    @SuppressWarnings({"unchecked", "rawtypes"})
    private static Object enumValue(Class<?> type, String name) {
        return Enum.valueOf((Class<? extends Enum>) type, name);
    }

    /** Labels of the select list: an alias, the last name of a path, or the expression itself. */
    private static List<String> labels(String jpql) {
        Matcher selectList = SELECT_LIST.matcher(jpql);
        List<String> labels = new ArrayList<>();
        if (!selectList.find()) {
            return labels;
        }
        StringBuilder item = new StringBuilder();
        int depth = 0;
        for (char character : (selectList.group(1) + ",").toCharArray()) {
            if (character == '(') {
                depth++;
            }
            if (character == ')') {
                depth--;
            }
            if (character == ',' && depth == 0) {
                labels.add(label(item.toString().trim()));
                item.setLength(0);
            } else {
                item.append(character);
            }
        }
        return labels;
    }

    private static String label(String item) {
        Matcher alias = ALIAS.matcher(item);
        if (alias.find()) {
            return alias.group(1);
        }
        return item.matches("[\\w.]+") ? item.substring(item.lastIndexOf('.') + 1) : item;
    }

    /** The entity a query selects whole, from {@code select b from Book b} or a plain {@code from Book}. */
    private static EntityType<?> selectedEntity(SessionFactory sessionFactory, String jpql, List<String> labels) {
        Matcher from = FROM_CLAUSE.matcher(jpql);
        if (!from.find()) {
            return null;
        }
        boolean selectsAlias = labels.size() == 1 && labels.get(0).equals(from.group(2));
        if (!labels.isEmpty() && !selectsAlias) {
            return null;
        }
        for (EntityType<?> entity : sessionFactory.getMetamodel().getEntities()) {
            if (entity.getName().equals(from.group(1)) || entity.getJavaType().getName().equals(from.group(1))) {
                return entity;
            }
        }
        return null;
    }

    private static Map<String, Object> table(SessionFactory sessionFactory, String jpql, List<?> found)
            throws Exception {
        List<String> labels = labels(jpql);
        EntityType<?> entity = selectedEntity(sessionFactory, jpql, labels);
        return entity != null
                ? entityTable(sessionFactory, entity, found)
                : projectionTable(sessionFactory, labels, found);
    }

    /** A table with one column per attribute of the entity, the id first. */
    private static Map<String, Object> entityTable(SessionFactory sessionFactory, EntityType<?> entity, List<?> found)
            throws Exception {
        List<SingularAttribute<?, ?>> attributes = new ArrayList<>(entity.getSingularAttributes());
        // The id first, then the rest by name: the metamodel gives no declaration order.
        attributes.sort(Comparator.comparing((SingularAttribute<?, ?> a) -> !a.isId())
                .thenComparing(Attribute::getName));

        List<Map<String, Object>> columns = new ArrayList<>();
        for (SingularAttribute<?, ?> attribute : attributes) {
            columns.add(column(attribute.getName(), attribute.getJavaType().getSimpleName()));
        }
        List<Object> rows = new ArrayList<>();
        for (Object entityInstance : found) {
            List<Object> cells = new ArrayList<>();
            for (SingularAttribute<?, ?> attribute : attributes) {
                cells.add(cell(sessionFactory, read(attribute, entityInstance)));
            }
            rows.add(cells);
        }
        return resultSet(columns, rows);
    }

    /** A table for a select list of values: one column per selected expression. */
    private static Map<String, Object> projectionTable(SessionFactory sessionFactory, List<String> labels,
            List<?> found) {
        int width = found.isEmpty() ? labels.size() : (found.get(0) instanceof Object[] values ? values.length : 1);
        List<Map<String, Object>> columns = new ArrayList<>();
        for (int index = 0; index < width; index++) {
            columns.add(column(index < labels.size() ? labels.get(index) : "c" + (index + 1), ""));
        }
        List<Object> rows = new ArrayList<>();
        for (Object row : found) {
            List<Object> cells = new ArrayList<>();
            if (row instanceof Object[] values) {
                for (Object value : values) {
                    cells.add(cell(sessionFactory, value));
                }
            } else {
                cells.add(cell(sessionFactory, row));
            }
            rows.add(cells);
        }
        return resultSet(columns, rows);
    }

    private static Map<String, Object> resultSet(List<Map<String, Object>> columns, List<Object> rows) {
        Map<String, Object> resultSet = new LinkedHashMap<>();
        resultSet.put("columns", columns);
        resultSet.put("rows", rows);
        return resultSet;
    }

    private static Map<String, Object> column(String name, String type) {
        Map<String, Object> column = new LinkedHashMap<>();
        column.put("name", name);
        column.put("type", type);
        return column;
    }

    /** Reads an attribute from its field or getter, whatever its visibility. */
    private static Object read(Attribute<?, ?> attribute, Object entityInstance) throws Exception {
        Member member = attribute.getJavaMember();
        if (member instanceof Field field) {
            field.setAccessible(true);
            return field.get(entityInstance);
        }
        Method getter = (Method) member;
        getter.setAccessible(true);
        return getter.invoke(entityInstance);
    }

    /** A cell is a plain value. A related entity shows as its id, so no lazy load starts. */
    private static Object cell(SessionFactory sessionFactory, Object value) {
        if (value == null) {
            return null;
        }
        if (value instanceof Number || value instanceof Boolean) {
            return value;
        }
        if (isEntity(sessionFactory, value) || value.getClass().getName().contains("$HibernateProxy")) {
            Object id = sessionFactory.getPersistenceUnitUtil().getIdentifier(value);
            return value.getClass().getSimpleName().replaceAll("\\$.*", "") + "#" + id;
        }
        return value.toString();
    }

    private static boolean isEntity(SessionFactory sessionFactory, Object value) {
        return sessionFactory.getMetamodel().getEntities().stream()
                .anyMatch(entity -> entity.getJavaType().isInstance(value));
    }
}
