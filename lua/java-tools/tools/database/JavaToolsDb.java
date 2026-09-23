import java.io.BufferedReader;
import java.io.FileDescriptor;
import java.io.FileOutputStream;
import java.io.InputStreamReader;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.sql.Array;
import java.sql.Blob;
import java.sql.Clob;
import java.sql.Connection;
import java.sql.DatabaseMetaData;
import java.sql.Driver;
import java.sql.DriverManager;
import java.sql.ResultSet;
import java.sql.ResultSetMetaData;
import java.sql.SQLException;
import java.sql.SQLWarning;
import java.sql.Statement;
import java.sql.Timestamp;
import java.time.LocalDateTime;
import java.time.OffsetDateTime;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collection;
import java.util.Enumeration;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Properties;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicLong;
import java.util.function.Consumer;

/**
 * JDBC helper of java-tools.nvim.
 *
 * <p>A long-lived process that speaks line-delimited JSON on stdin and stdout. Each request has an "id" and an "op",
 * and each response carries the same "id". Queries run on one thread per connection, so a slow query never blocks
 * the metadata of another connection, and "cancel" reaches a running statement from the reader thread.
 *
 * <p>It uses the JDBC drivers on its classpath, which java-tools takes from the project. It needs nothing beyond the
 * JDK. The Hibernate helper of the JPQL console shares its protocol code.
 */
public class JavaToolsDb {

    private static final PrintStream OUTPUT =
            new PrintStream(new FileOutputStream(FileDescriptor.out), true, StandardCharsets.UTF_8);
    private static final Map<String, Connection> CONNECTIONS = new ConcurrentHashMap<>();
    private static final Map<String, ExecutorService> WORKERS = new ConcurrentHashMap<>();
    private static final Map<Long, Statement> RUNNING = new ConcurrentHashMap<>();
    private static final Map<String, Cursor> CURSORS = new ConcurrentHashMap<>();
    private static final AtomicLong CURSOR_SEQUENCE = new AtomicLong();

    private static final int DEFAULT_PAGE_SIZE = 500;
    private static final int MAX_RESULT_SETS = 64;
    private static final int MAX_BINARY_BYTES = 64;
    private static final int MAX_CLOB_CHARS = 100_000;
    private static final int LOGIN_TIMEOUT_SECONDS = 10;
    private static final int SHUTDOWN_WAIT_SECONDS = 30;
    private static final String[] TABLE_TYPES = {"TABLE", "VIEW", "BASE TABLE", "MATERIALIZED VIEW"};
    private static final String[] COLUMN_FIELDS = {
        "TABLE_SCHEM", "TABLE_NAME", "COLUMN_NAME", "TYPE_NAME", "COLUMN_SIZE", "DECIMAL_DIGITS", "IS_NULLABLE",
        "COLUMN_DEF", "IS_AUTOINCREMENT", "REMARKS", "ORDINAL_POSITION"
    };

    /** An open result set that stays alive between "query" and the "fetch" calls that page through it. */
    private static final class Cursor {

        private final String connection;
        private final Statement statement;
        private final ResultSet resultSet;
        private final List<Map<String, Object>> columns;
        private List<Object> peekedRow;

        Cursor(String connection, Statement statement, ResultSet resultSet, List<Map<String, Object>> columns) {
            this.connection = connection;
            this.statement = statement;
            this.resultSet = resultSet;
            this.columns = columns;
        }
    }

    public static void main(String[] args) throws Exception {
        send(Map.of("id", 0, "ok", true, "ready", true, "drivers", driverNames()));
        readRequests(JavaToolsDb::dispatch);
        // stdin is closed: let the queued work finish, then close every connection.
        awaitTermination(WORKERS.values());
        CONNECTIONS.values().forEach(JavaToolsDb::closeQuietly);
        System.exit(0);
    }

    /**
     * Reads one JSON request per line from stdin until it closes. A line that is not a JSON object is answered with
     * an error and skipped.
     */
    static void readRequests(Consumer<Map<String, Object>> handler) throws Exception {
        BufferedReader input = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8));
        String line;
        while ((line = input.readLine()) != null) {
            if (line.isBlank()) {
                continue;
            }
            Map<String, Object> request;
            try {
                request = Json.asObject(Json.parse(line));
            } catch (Exception e) {
                send(Map.of("id", -1, "ok", false, "error", "bad request: " + e.getMessage()));
                continue;
            }
            handler.accept(request);
        }
    }

    /** Stops the executors from taking new work and waits for what they already have. */
    static void awaitTermination(Collection<ExecutorService> executors) throws InterruptedException {
        executors.forEach(ExecutorService::shutdown);
        for (ExecutorService executor : executors) {
            executor.awaitTermination(SHUTDOWN_WAIT_SECONDS, TimeUnit.SECONDS);
        }
    }

    private static List<String> driverNames() {
        List<String> names = new ArrayList<>();
        for (Enumeration<Driver> drivers = DriverManager.getDrivers(); drivers.hasMoreElements(); ) {
            names.add(drivers.nextElement().getClass().getName());
        }
        return names;
    }

    /** Writes one message line. Synchronized, since several worker threads answer at once. */
    static synchronized void send(Map<String, Object> message) {
        OUTPUT.println(Json.write(message));
    }

    /** Answers a request: the body plus its id, and "ok" unless the body already says otherwise. */
    static void reply(Object id, Map<String, Object> body) {
        Map<String, Object> message = new LinkedHashMap<>(body);
        message.put("id", id);
        message.putIfAbsent("ok", true);
        send(message);
    }

    /** Answers a request with the message of the error, and the SQL state when the driver gives one. */
    static void fail(Object id, Throwable error) {
        String text = error.getMessage() == null ? error.toString() : error.getMessage();
        if (error instanceof SQLException sqlError && sqlError.getSQLState() != null) {
            text = text + " [" + sqlError.getSQLState() + "]";
        }
        Map<String, Object> message = new LinkedHashMap<>();
        message.put("id", id);
        message.put("ok", false);
        message.put("error", text);
        send(message);
    }

    static void closeQuietly(AutoCloseable resource) {
        try {
            resource.close();
        } catch (Exception ignored) {
            // Closing is best effort, there is nothing left to do about a failure.
        }
    }

    private static ExecutorService worker(String connection) {
        return WORKERS.computeIfAbsent(connection, name -> Executors.newSingleThreadExecutor(task -> {
            Thread thread = new Thread(task, "db-" + name);
            thread.setDaemon(true);
            return thread;
        }));
    }

    private static void dispatch(Map<String, Object> request) {
        Object id = request.get("id");
        String operation = String.valueOf(request.get("op"));
        String connection = request.get("conn") == null ? null : String.valueOf(request.get("conn"));

        switch (operation) {
            case "ping" -> reply(id, Map.of("pong", true));
            case "cancel" -> cancel(id, request);
            case "connect" -> worker(connection).submit(() -> connect(id, connection, request));
            case "disconnect" -> worker(connection).submit(() -> disconnect(id, connection));
            case "query" -> worker(connection).submit(() -> query(id, connection, request));
            case "fetch" -> fetch(id, request);
            case "close_cursor" -> {
                closeCursor(String.valueOf(request.get("cursor")));
                reply(id, Map.of());
            }
            case "meta" -> worker(connection).submit(() -> meta(id, connection, request));
            default -> fail(id, new IllegalArgumentException("unknown op " + operation));
        }
    }

    private static void cancel(Object id, Map<String, Object> request) {
        long target = ((Number) request.get("target")).longValue();
        Statement statement = RUNNING.get(target);
        if (statement != null) {
            try {
                statement.cancel();
            } catch (Exception ignored) {
                // A statement that finished meanwhile cannot be cancelled, and that is fine.
            }
        }
        reply(id, Map.of("cancelled", statement != null));
    }

    private static void connect(Object id, String name, Map<String, Object> request) {
        try {
            Connection old = CONNECTIONS.remove(name);
            if (old != null) {
                closeQuietly(old);
            }
            loadDriver(request.get("driver"));
            String url = String.valueOf(request.get("url"));
            Connection connection = DriverManager.getConnection(url, properties(request));
            CONNECTIONS.put(name, connection);
            reply(id, connectionInfo(connection));
        } catch (Throwable e) {
            fail(id, e);
        }
    }

    private static void loadDriver(Object driverClass) {
        if (driverClass == null) {
            return;
        }
        try {
            Class.forName(String.valueOf(driverClass));
        } catch (ClassNotFoundException ignored) {
            // The driver may still register itself through the service loader.
        }
    }

    private static Properties properties(Map<String, Object> request) {
        Properties properties = new Properties();
        if (request.get("user") != null) {
            properties.setProperty("user", String.valueOf(request.get("user")));
        }
        if (request.get("password") != null) {
            properties.setProperty("password", String.valueOf(request.get("password")));
        }
        if (request.get("props") instanceof Map<?, ?> extra) {
            extra.forEach((key, value) -> properties.setProperty(String.valueOf(key), String.valueOf(value)));
        }
        // Oracle cancels through an out-of-band break that NAT and Docker ports drop. In-band always works.
        if (String.valueOf(request.get("url")).startsWith("jdbc:oracle:")) {
            properties.putIfAbsent("oracle.net.disableOob", "true");
        }
        DriverManager.setLoginTimeout(LOGIN_TIMEOUT_SECONDS);
        return properties;
    }

    private static Map<String, Object> connectionInfo(Connection connection) throws SQLException {
        DatabaseMetaData metaData = connection.getMetaData();
        Map<String, Object> info = new LinkedHashMap<>();
        info.put("product", metaData.getDatabaseProductName());
        info.put("version", metaData.getDatabaseProductVersion());
        info.put("driver", metaData.getDriverName() + " " + metaData.getDriverVersion());
        info.put("catalog", emptyIfNull(connection.getCatalog()));
        info.put("schema", emptyIfNull(schemaOf(connection)));
        info.put("quote", emptyIfNull(metaData.getIdentifierQuoteString()));
        return info;
    }

    private static void disconnect(Object id, String name) {
        Connection connection = CONNECTIONS.remove(name);
        if (connection != null) {
            closeQuietly(connection);
        }
        reply(id, Map.of());
    }

    private static void fetch(Object id, Map<String, Object> request) {
        String key = String.valueOf(request.get("cursor"));
        Cursor cursor = CURSORS.get(key);
        if (cursor == null) {
            fail(id, new IllegalStateException("cursor is closed"));
            return;
        }
        worker(cursor.connection).submit(() -> {
            try {
                Map<String, Object> page = new LinkedHashMap<>();
                page.put("columns", cursor.columns);
                readRows(cursor, intValue(request.get("max"), DEFAULT_PAGE_SIZE), page);
                if ((Boolean) page.get("more")) {
                    page.put("cursor", request.get("cursor"));
                } else {
                    closeCursor(key);
                }
                reply(id, Map.of("results", List.of(page)));
            } catch (Throwable e) {
                fail(id, e);
            }
        });
    }

    private static String emptyIfNull(String text) {
        return text == null ? "" : text;
    }

    /** Some drivers do not implement getSchema, and that just means there is no current schema. */
    private static String schemaOf(Connection connection) {
        try {
            return connection.getSchema();
        } catch (Throwable e) {
            return null;
        }
    }

    /** The number a JSON value holds, or the fallback when it is missing or not a number. */
    static int intValue(Object value, int fallback) {
        return value instanceof Number number ? number.intValue() : fallback;
    }

    private static Connection connection(String name) throws SQLException {
        Connection connection = CONNECTIONS.get(name);
        if (connection == null) {
            throw new SQLException("not connected: " + name);
        }
        return connection;
    }

    private static void closeCursor(String key) {
        Cursor cursor = CURSORS.remove(key);
        if (cursor != null) {
            closeQuietly(cursor.resultSet);
            closeQuietly(cursor.statement);
        }
    }

    private static void query(Object id, String connectionName, Map<String, Object> request) {
        long requestId = ((Number) id).longValue();
        long startedAt = System.nanoTime();
        Statement statement = null;
        try {
            Connection connection = connection(connectionName);
            statement = connection.createStatement();
            RUNNING.put(requestId, statement);
            List<Object> results = collectResults(connectionName, statement, request);

            Map<String, Object> body = new LinkedHashMap<>();
            body.put("results", results);
            body.put("ms", (System.nanoTime() - startedAt) / 1_000_000);
            SQLWarning warning = statement.getWarnings();
            if (warning != null) {
                body.put("warning", warning.getMessage());
            }
            body.put("autocommit", connection.getAutoCommit());
            reply(id, body);
        } catch (Throwable e) {
            fail(id, e);
        } finally {
            RUNNING.remove(requestId);
            if (statement != null && !isHeldByCursor(statement)) {
                closeQuietly(statement);
            }
        }
    }

    private static boolean isHeldByCursor(Statement statement) {
        return CURSORS.values().stream().anyMatch(cursor -> cursor.statement == statement);
    }

    /**
     * Runs the SQL and gathers every result set and update count. A result set with more rows than one page stays
     * open as a cursor for "fetch", and it ends the collection.
     */
    private static List<Object> collectResults(String connectionName, Statement statement, Map<String, Object> request)
            throws SQLException {
        int pageSize = intValue(request.get("max"), DEFAULT_PAGE_SIZE);
        List<Object> results = new ArrayList<>();
        boolean isResultSet = statement.execute(String.valueOf(request.get("sql")));
        // Some drivers keep reporting the same update count, so the loop is capped.
        for (int guard = 0; guard < MAX_RESULT_SETS; guard++) {
            if (isResultSet) {
                ResultSet resultSet = statement.getResultSet();
                List<Map<String, Object>> columns = columns(resultSet.getMetaData());
                Map<String, Object> page = new LinkedHashMap<>();
                page.put("columns", columns);
                Cursor cursor = new Cursor(connectionName, statement, resultSet, columns);
                readRows(cursor, pageSize, page);
                if ((Boolean) page.get("more")) {
                    String key = "c" + CURSOR_SEQUENCE.incrementAndGet();
                    CURSORS.put(key, cursor);
                    page.put("cursor", key);
                    results.add(page);
                    break;
                }
                resultSet.close();
                results.add(page);
            } else {
                int updateCount = statement.getUpdateCount();
                if (updateCount == -1) {
                    break;
                }
                results.add(Map.of("count", updateCount));
            }
            isResultSet = statement.getMoreResults();
        }
        return results;
    }

    private static List<Map<String, Object>> columns(ResultSetMetaData metaData) throws SQLException {
        List<Map<String, Object>> columns = new ArrayList<>();
        for (int index = 1; index <= metaData.getColumnCount(); index++) {
            Map<String, Object> column = new LinkedHashMap<>();
            column.put("name", metaData.getColumnLabel(index));
            column.put("type", metaData.getColumnTypeName(index));
            column.put("table", emptyIfNull(tableNameOf(metaData, index)));
            column.put("column", emptyIfNull(columnNameOf(metaData, index)));
            columns.add(column);
        }
        return columns;
    }

    /** Some drivers refuse to name the table of a column, for example of an expression. */
    private static String tableNameOf(ResultSetMetaData metaData, int index) {
        try {
            return metaData.getTableName(index);
        } catch (Exception e) {
            return null;
        }
    }

    private static String columnNameOf(ResultSetMetaData metaData, int index) {
        try {
            return metaData.getColumnName(index);
        } catch (Exception e) {
            return null;
        }
    }

    /**
     * Reads up to pageSize rows into the page. One row past the page is read ahead and kept in the cursor, since
     * forward-only result sets cannot step back.
     */
    private static void readRows(Cursor cursor, int pageSize, Map<String, Object> page) throws SQLException {
        List<Object> rows = new ArrayList<>();
        int columnCount = cursor.columns.size();
        if (cursor.peekedRow != null) {
            rows.add(cursor.peekedRow);
            cursor.peekedRow = null;
        }
        boolean more = false;
        while (cursor.resultSet.next()) {
            List<Object> row = new ArrayList<>(columnCount);
            for (int index = 1; index <= columnCount; index++) {
                row.add(cellValue(cursor.resultSet, index));
            }
            if (rows.size() >= pageSize) {
                cursor.peekedRow = row;
                more = true;
                break;
            }
            rows.add(row);
        }
        page.put("rows", rows);
        page.put("more", more);
    }

    /** One cell as a JSON friendly value. Whatever a driver cannot read falls back to its string form. */
    private static Object cellValue(ResultSet resultSet, int index) {
        try {
            Object value = resultSet.getObject(index);
            if (value == null) {
                return null;
            }
            if (value instanceof byte[] bytes) {
                return hexPreview(bytes);
            }
            // One look for date-times on every database: 2026-01-15 10:01:01, fractions only when there are some.
            if (value.getClass().getName().startsWith("oracle.sql.TIMESTAMP")) {
                Timestamp timestamp = resultSet.getTimestamp(index);
                if (timestamp != null) {
                    value = timestamp;
                }
            }
            return convert(value);
        } catch (Throwable e) {
            return stringOrPlaceholder(resultSet, index, e);
        }
    }

    private static Object convert(Object value) throws SQLException {
        if (value instanceof Timestamp timestamp) {
            return dateTimeText(timestamp.toLocalDateTime());
        }
        if (value instanceof LocalDateTime || value instanceof OffsetDateTime) {
            return dateTimeText(value);
        }
        if (value instanceof Clob clob) {
            return clob.getSubString(1, (int) Math.min(clob.length(), MAX_CLOB_CHARS));
        }
        if (value instanceof Blob blob) {
            return "<blob " + blob.length() + " bytes>";
        }
        if (value instanceof Boolean || value instanceof Integer || value instanceof Long || value instanceof Short) {
            return value;
        }
        if (value instanceof Array array) {
            return Arrays.deepToString((Object[]) array.getArray());
        }
        return value.toString();
    }

    private static String dateTimeText(Object dateTime) {
        return dateTime.toString().replace('T', ' ');
    }

    private static String hexPreview(byte[] bytes) {
        StringBuilder text = new StringBuilder("0x");
        for (int index = 0; index < Math.min(bytes.length, MAX_BINARY_BYTES); index++) {
            text.append(String.format("%02x", bytes[index]));
        }
        if (bytes.length > MAX_BINARY_BYTES) {
            text.append("...(").append(bytes.length).append(" bytes)");
        }
        return text.toString();
    }

    private static Object stringOrPlaceholder(ResultSet resultSet, int index, Throwable failure) {
        try {
            return resultSet.getString(index);
        } catch (Throwable ignored) {
            return "<" + failure.getClass().getSimpleName() + ">";
        }
    }

    /** Turns a metadata result set into rows keyed by the lower-cased names of the requested columns. */
    private static List<Object> metaRows(ResultSet resultSet, String... names) throws SQLException {
        List<Object> rows = new ArrayList<>();
        try (resultSet) {
            while (resultSet.next()) {
                Map<String, Object> row = new LinkedHashMap<>();
                for (String name : names) {
                    row.put(name.toLowerCase(Locale.ROOT), metaValue(resultSet, name));
                }
                rows.add(row);
            }
        }
        return rows;
    }

    /** A column that a driver does not report is null. */
    private static Object metaValue(ResultSet resultSet, String name) {
        Object value;
        try {
            value = resultSet.getObject(name);
        } catch (SQLException e) {
            return null;
        }
        if (value == null || value instanceof Number || value instanceof Boolean) {
            return value;
        }
        return value.toString();
    }

    private static String nullIfEmpty(Object value) {
        return value == null || String.valueOf(value).isEmpty() ? null : String.valueOf(value);
    }

    private static void meta(Object id, String connectionName, Map<String, Object> request) {
        try {
            DatabaseMetaData metaData = connection(connectionName).getMetaData();
            String what = String.valueOf(request.get("what"));
            String catalog = nullIfEmpty(request.get("catalog"));
            String schema = nullIfEmpty(request.get("schema"));
            String table = nullIfEmpty(request.get("table"));
            Map<String, Object> body = new LinkedHashMap<>();
            switch (what) {
                case "schemas" -> {
                    body.put("schemas", metaRows(metaData.getSchemas(), "TABLE_SCHEM", "TABLE_CATALOG"));
                    body.put("catalogs", metaRows(metaData.getCatalogs(), "TABLE_CAT"));
                }
                case "tables" -> body.put("tables", metaRows(metaData.getTables(catalog, schema, "%", TABLE_TYPES),
                        "TABLE_CAT", "TABLE_SCHEM", "TABLE_NAME", "TABLE_TYPE", "REMARKS"));
                case "columns" -> body.put("columns", metaRows(
                        metaData.getColumns(catalog, schema, table == null ? "%" : table, "%"), COLUMN_FIELDS));
                case "indexes" -> body.put("indexes", metaRows(
                        metaData.getIndexInfo(catalog, schema, table, false, true),
                        "INDEX_NAME", "NON_UNIQUE", "COLUMN_NAME", "ORDINAL_POSITION"));
                case "keys" -> {
                    body.put("primary", metaRows(metaData.getPrimaryKeys(catalog, schema, table),
                            "COLUMN_NAME", "KEY_SEQ", "PK_NAME"));
                    body.put("imported", metaRows(metaData.getImportedKeys(catalog, schema, table),
                            "FKCOLUMN_NAME", "PKTABLE_SCHEM", "PKTABLE_NAME", "PKCOLUMN_NAME", "FK_NAME", "KEY_SEQ"));
                }
                default -> throw new IllegalArgumentException("unknown meta " + what);
            }
            reply(id, body);
        } catch (Throwable e) {
            fail(id, e);
        }
    }

    /** A small JSON reader and writer, so the helper needs nothing beyond the JDK. */
    static final class Json {

        private final String text;
        private int position;

        private Json(String text) {
            this.text = text;
        }

        /** Casts a parsed value to a JSON object, or fails when it is anything else. */
        @SuppressWarnings("unchecked")
        static Map<String, Object> asObject(Object value) {
            if (!(value instanceof Map)) {
                throw new IllegalArgumentException("expected an object");
            }
            return (Map<String, Object>) value;
        }

        /** Parses one JSON document into maps, lists, strings, numbers, booleans and null. */
        static Object parse(String text) {
            Json reader = new Json(text);
            Object value = reader.value();
            reader.skipWhitespace();
            if (reader.position != text.length()) {
                throw new IllegalArgumentException("trailing data at " + reader.position);
            }
            return value;
        }

        private void skipWhitespace() {
            while (position < text.length() && Character.isWhitespace(text.charAt(position))) {
                position++;
            }
        }

        private Object value() {
            skipWhitespace();
            switch (text.charAt(position)) {
                case '{':
                    return object();
                case '[':
                    return array();
                case '"':
                    return string();
                case 't':
                    position += "true".length();
                    return true;
                case 'f':
                    position += "false".length();
                    return false;
                case 'n':
                    position += "null".length();
                    return null;
                default:
                    return number();
            }
        }

        private Map<String, Object> object() {
            position++;
            Map<String, Object> members = new LinkedHashMap<>();
            skipWhitespace();
            if (text.charAt(position) == '}') {
                position++;
                return members;
            }
            while (true) {
                skipWhitespace();
                String key = string();
                skipWhitespace();
                position++; // the colon
                members.put(key, value());
                skipWhitespace();
                if (text.charAt(position++) == '}') {
                    return members;
                }
            }
        }

        private List<Object> array() {
            position++;
            List<Object> items = new ArrayList<>();
            skipWhitespace();
            if (text.charAt(position) == ']') {
                position++;
                return items;
            }
            while (true) {
                items.add(value());
                skipWhitespace();
                if (text.charAt(position++) == ']') {
                    return items;
                }
            }
        }

        private Object number() {
            int start = position;
            while (position < text.length() && "+-0123456789.eE".indexOf(text.charAt(position)) >= 0) {
                position++;
            }
            String digits = text.substring(start, position);
            if (digits.contains(".") || digits.contains("e") || digits.contains("E")) {
                return Double.parseDouble(digits);
            }
            return Long.parseLong(digits);
        }

        private String string() {
            StringBuilder result = new StringBuilder();
            position++; // the opening quote
            while (true) {
                char current = text.charAt(position++);
                if (current == '"') {
                    return result.toString();
                }
                if (current == '\\') {
                    result.append(unescape(text.charAt(position++)));
                } else {
                    result.append(current);
                }
            }
        }

        private char unescape(char escaped) {
            return switch (escaped) {
                case 'n' -> '\n';
                case 't' -> '\t';
                case 'r' -> '\r';
                case 'b' -> '\b';
                case 'f' -> '\f';
                case 'u' -> {
                    char unicode = (char) Integer.parseInt(text.substring(position, position + 4), 16);
                    position += 4;
                    yield unicode;
                }
                default -> escaped;
            };
        }

        /** Serializes maps, collections, numbers, booleans and null. Anything else is written as its string form. */
        static String write(Object value) {
            StringBuilder json = new StringBuilder();
            write(value, json);
            return json.toString();
        }

        private static void write(Object value, StringBuilder json) {
            if (value == null) {
                json.append("null");
            } else if (value instanceof Boolean || value instanceof Integer || value instanceof Long
                    || value instanceof Short) {
                json.append(value);
            } else if (value instanceof Map<?, ?> map) {
                writeObject(map, json);
            } else if (value instanceof Collection<?> items) {
                writeArray(items, json);
            } else if (value instanceof Number number) {
                writeNumber(number, json);
            } else {
                writeString(value.toString(), json);
            }
        }

        private static void writeObject(Map<?, ?> map, StringBuilder json) {
            json.append('{');
            boolean first = true;
            for (Map.Entry<?, ?> entry : map.entrySet()) {
                if (!first) {
                    json.append(',');
                }
                first = false;
                writeString(String.valueOf(entry.getKey()), json);
                json.append(':');
                write(entry.getValue(), json);
            }
            json.append('}');
        }

        private static void writeArray(Collection<?> items, StringBuilder json) {
            json.append('[');
            boolean first = true;
            for (Object item : items) {
                if (!first) {
                    json.append(',');
                }
                first = false;
                write(item, json);
            }
            json.append(']');
        }

        /** JSON has no NaN or infinity, so those are written as strings. */
        private static void writeNumber(Number number, StringBuilder json) {
            double asDouble = number.doubleValue();
            if (Double.isNaN(asDouble) || Double.isInfinite(asDouble)) {
                writeString(number.toString(), json);
            } else {
                json.append(number);
            }
        }

        private static void writeString(String text, StringBuilder json) {
            json.append('"');
            for (int index = 0; index < text.length(); index++) {
                char current = text.charAt(index);
                switch (current) {
                    case '"' -> json.append("\\\"");
                    case '\\' -> json.append("\\\\");
                    case '\n' -> json.append("\\n");
                    case '\r' -> json.append("\\r");
                    case '\t' -> json.append("\\t");
                    default -> {
                        if (current < 0x20) {
                            json.append(String.format("\\u%04x", (int) current));
                        } else {
                            json.append(current);
                        }
                    }
                }
            }
            json.append('"');
        }
    }
}
