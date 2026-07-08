// JDBC helper for java-tools.nvim.
//
// A long-lived process that speaks line-delimited JSON on stdin/stdout. Each request
// has an "id" and an "op"; each response carries the same "id". Queries run on one
// thread per connection, so a slow query never blocks metadata of another connection,
// and "cancel" reaches a running statement from the reader thread.
//
// It uses the JDBC drivers on its classpath, which java-tools takes from the project.
// No dependencies beyond the JDK.

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.sql.*;
import java.util.*;
import java.util.concurrent.*;

public class JavaToolsDb {
  static final PrintStream OUT = new PrintStream(new FileOutputStream(FileDescriptor.out), true, StandardCharsets.UTF_8);
  static final Map<String, Connection> conns = new ConcurrentHashMap<>();
  static final Map<String, ExecutorService> workers = new ConcurrentHashMap<>();
  static final Map<Long, Statement> running = new ConcurrentHashMap<>();
  static final Map<String, Cursor> cursors = new ConcurrentHashMap<>();
  static long cursorSeq = 0;

  static final class Cursor {
    final String conn;
    final Statement stmt;
    final ResultSet rs;
    final List<Map<String, Object>> columns;
    List<Object> peek;

    Cursor(String conn, Statement stmt, ResultSet rs, List<Map<String, Object>> columns) {
      this.conn = conn;
      this.stmt = stmt;
      this.rs = rs;
      this.columns = columns;
    }
  }

  public static void main(String[] args) throws Exception {
    BufferedReader in = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8));
    send(Map.of("id", 0, "ok", true, "ready", true, "drivers", drivers()));
    String line;
    while ((line = in.readLine()) != null) {
      if (line.isBlank()) continue;
      Map<String, Object> req;
      try {
        req = Json.obj(Json.parse(line));
      } catch (Exception e) {
        send(Map.of("id", -1, "ok", false, "error", "bad request: " + e.getMessage()));
        continue;
      }
      dispatch(req);
    }
    // stdin closed: let queued work finish, then close every connection.
    for (ExecutorService w : workers.values()) w.shutdown();
    for (ExecutorService w : workers.values()) w.awaitTermination(30, TimeUnit.SECONDS);
    for (Connection c : conns.values()) {
      try { c.close(); } catch (Exception ignored) {}
    }
    System.exit(0);
  }

  static List<String> drivers() {
    List<String> names = new ArrayList<>();
    for (Enumeration<Driver> e = DriverManager.getDrivers(); e.hasMoreElements(); ) {
      names.add(e.nextElement().getClass().getName());
    }
    return names;
  }

  static synchronized void send(Map<String, Object> msg) {
    OUT.println(Json.write(msg));
  }

  static void reply(Object id, Map<String, Object> body) {
    Map<String, Object> msg = new LinkedHashMap<>(body);
    msg.put("id", id);
    msg.putIfAbsent("ok", true);
    send(msg);
  }

  static void fail(Object id, Throwable e) {
    Map<String, Object> msg = new LinkedHashMap<>();
    msg.put("id", id);
    msg.put("ok", false);
    String m = e.getMessage() == null ? e.toString() : e.getMessage();
    if (e instanceof SQLException se && se.getSQLState() != null) m = m + " [" + se.getSQLState() + "]";
    msg.put("error", m);
    send(msg);
  }

  static ExecutorService worker(String conn) {
    return workers.computeIfAbsent(conn, k -> Executors.newSingleThreadExecutor(r -> {
      Thread t = new Thread(r, "db-" + k);
      t.setDaemon(true);
      return t;
    }));
  }

  static void dispatch(Map<String, Object> req) {
    Object id = req.get("id");
    String op = String.valueOf(req.get("op"));
    String conn = req.get("conn") == null ? null : String.valueOf(req.get("conn"));

    switch (op) {
      case "ping" -> reply(id, Map.of("pong", true));
      case "cancel" -> {
        long target = ((Number) req.get("target")).longValue();
        Statement s = running.get(target);
        if (s != null) {
          try { s.cancel(); } catch (Exception ignored) {}
        }
        reply(id, Map.of("cancelled", s != null));
      }
      case "connect" -> worker(conn).submit(() -> {
        try {
          Connection old = conns.remove(conn);
          if (old != null) try { old.close(); } catch (Exception ignored) {}
          Properties p = new Properties();
          if (req.get("user") != null) p.setProperty("user", String.valueOf(req.get("user")));
          if (req.get("password") != null) p.setProperty("password", String.valueOf(req.get("password")));
          Object extra = req.get("props");
          if (extra instanceof Map<?, ?> m) m.forEach((k, v) -> p.setProperty(String.valueOf(k), String.valueOf(v)));
          if (req.get("driver") != null) {
            try { Class.forName(String.valueOf(req.get("driver"))); } catch (ClassNotFoundException ignored) {}
          }
          String url = String.valueOf(req.get("url"));
          // Oracle cancels through an out-of-band break that NAT and Docker ports drop. In-band always works.
          if (url.startsWith("jdbc:oracle:")) p.putIfAbsent("oracle.net.disableOob", "true");
          DriverManager.setLoginTimeout(10);
          Connection c = DriverManager.getConnection(url, p);
          conns.put(conn, c);
          DatabaseMetaData md = c.getMetaData();
          Map<String, Object> info = new LinkedHashMap<>();
          info.put("product", md.getDatabaseProductName());
          info.put("version", md.getDatabaseProductVersion());
          info.put("driver", md.getDriverName() + " " + md.getDriverVersion());
          info.put("catalog", nz(c.getCatalog()));
          info.put("schema", nz(safeSchema(c)));
          info.put("quote", nz(md.getIdentifierQuoteString()));
          reply(id, info);
        } catch (Throwable e) {
          fail(id, e);
        }
      });
      case "disconnect" -> worker(conn).submit(() -> {
        Connection c = conns.remove(conn);
        try { if (c != null) c.close(); } catch (Exception ignored) {}
        reply(id, Map.of());
      });
      case "query" -> worker(conn).submit(() -> query(id, conn, req));
      case "fetch" -> {
        Cursor cur = cursors.get(String.valueOf(req.get("cursor")));
        if (cur == null) {
          fail(id, new IllegalStateException("cursor is closed"));
          return;
        }
        worker(cur.conn).submit(() -> {
          try {
            Map<String, Object> r = new LinkedHashMap<>();
            r.put("columns", cur.columns);
            readRows(cur, num(req.get("max"), 500), r);
            if (!(Boolean) r.get("more")) closeCursor(String.valueOf(req.get("cursor")));
            else r.put("cursor", req.get("cursor"));
            reply(id, Map.of("results", List.of(r)));
          } catch (Throwable e) {
            fail(id, e);
          }
        });
      }
      case "close_cursor" -> {
        closeCursor(String.valueOf(req.get("cursor")));
        reply(id, Map.of());
      }
      case "meta" -> worker(conn).submit(() -> meta(id, conn, req));
      default -> fail(id, new IllegalArgumentException("unknown op " + op));
    }
  }

  static String nz(String s) {
    return s == null ? "" : s;
  }

  static String safeSchema(Connection c) {
    try {
      return c.getSchema();
    } catch (Throwable e) {
      return null;
    }
  }

  static int num(Object o, int def) {
    return o instanceof Number n ? n.intValue() : def;
  }

  static Connection conn(String name) throws SQLException {
    Connection c = conns.get(name);
    if (c == null) throw new SQLException("not connected: " + name);
    return c;
  }

  static void closeCursor(String key) {
    Cursor cur = cursors.remove(key);
    if (cur != null) {
      try { cur.rs.close(); } catch (Exception ignored) {}
      try { cur.stmt.close(); } catch (Exception ignored) {}
    }
  }

  static void query(Object id, String connName, Map<String, Object> req) {
    long reqId = ((Number) id).longValue();
    int max = num(req.get("max"), 500);
    long t0 = System.nanoTime();
    Statement st = null;
    boolean keepOpen = false;
    try {
      Connection c = conn(connName);
      st = c.createStatement();
      running.put(reqId, st);
      List<Object> results = new ArrayList<>();
      boolean isRs = st.execute(String.valueOf(req.get("sql")));
      // Some drivers keep reporting the same update count, so the loop is capped.
      for (int guard = 0; guard < 64; guard++) {
        if (isRs) {
          ResultSet rs = st.getResultSet();
          List<Map<String, Object>> cols = columns(rs.getMetaData());
          Map<String, Object> r = new LinkedHashMap<>();
          r.put("columns", cols);
          Cursor cur = new Cursor(connName, st, rs, cols);
          readRows(cur, max, r);
          if ((Boolean) r.get("more")) {
            // The last open result set stays open for "fetch more".
            String key = "c" + (++cursorSeq);
            cursors.put(key, cur);
            r.put("cursor", key);
            keepOpen = true;
            results.add(r);
            break;
          }
          rs.close();
          results.add(r);
        } else {
          int count = st.getUpdateCount();
          if (count == -1) break;
          results.add(Map.of("count", count));
        }
        isRs = st.getMoreResults();
      }
      Map<String, Object> body = new LinkedHashMap<>();
      body.put("results", results);
      body.put("ms", (System.nanoTime() - t0) / 1_000_000);
      SQLWarning w = st.getWarnings();
      if (w != null) body.put("warning", w.getMessage());
      body.put("autocommit", c.getAutoCommit());
      reply(id, body);
    } catch (Throwable e) {
      fail(id, e);
    } finally {
      running.remove(reqId);
      if (st != null && !keepOpen) try { st.close(); } catch (Exception ignored) {}
    }
  }

  static List<Map<String, Object>> columns(ResultSetMetaData md) throws SQLException {
    List<Map<String, Object>> cols = new ArrayList<>();
    for (int i = 1; i <= md.getColumnCount(); i++) {
      Map<String, Object> col = new LinkedHashMap<>();
      col.put("name", md.getColumnLabel(i));
      col.put("type", md.getColumnTypeName(i));
      String table = null;
      try { table = md.getTableName(i); } catch (Exception ignored) {}
      col.put("table", nz(table));
      String column = null;
      try { column = md.getColumnName(i); } catch (Exception ignored) {}
      col.put("column", nz(column));
      cols.add(col);
    }
    return cols;
  }

  // Reads up to max rows. One row past the page is read ahead and kept in the cursor,
  // since forward-only result sets cannot step back.
  static void readRows(Cursor cur, int max, Map<String, Object> into) throws SQLException {
    List<Object> rows = new ArrayList<>();
    int n = cur.columns.size();
    if (cur.peek != null) {
      rows.add(cur.peek);
      cur.peek = null;
    }
    boolean more = false;
    while (cur.rs.next()) {
      List<Object> row = new ArrayList<>(n);
      for (int i = 1; i <= n; i++) row.add(value(cur.rs, i));
      if (rows.size() >= max) {
        cur.peek = row;
        more = true;
        break;
      }
      rows.add(row);
    }
    into.put("rows", rows);
    into.put("more", more);
  }

  static Object value(ResultSet rs, int i) {
    try {
      Object o = rs.getObject(i);
      if (o == null) return null;
      if (o instanceof byte[] b) {
        StringBuilder sb = new StringBuilder("0x");
        for (int k = 0; k < Math.min(b.length, 64); k++) sb.append(String.format("%02x", b[k]));
        if (b.length > 64) sb.append("...(").append(b.length).append(" bytes)");
        return sb.toString();
      }
      // One look for date-times on every database: 2026-01-15 10:01:01, fractions only when there are some.
      if (o.getClass().getName().startsWith("oracle.sql.TIMESTAMP")) {
        Timestamp t = rs.getTimestamp(i);
        if (t != null) o = t;
      }
      if (o instanceof Timestamp t) return t.toLocalDateTime().toString().replace('T', ' ');
      if (o instanceof java.time.LocalDateTime t) return t.toString().replace('T', ' ');
      if (o instanceof java.time.OffsetDateTime t) return t.toString().replace('T', ' ');
      if (o instanceof Clob c) return c.getSubString(1, (int) Math.min(c.length(), 100_000));
      if (o instanceof Blob b) return "<blob " + b.length() + " bytes>";
      if (o instanceof Boolean || o instanceof Integer || o instanceof Long || o instanceof Short) return o;
      if (o instanceof Array a) return Arrays.deepToString((Object[]) a.getArray());
      return o.toString();
    } catch (Throwable e) {
      try {
        return rs.getString(i);
      } catch (Throwable e2) {
        return "<" + e.getClass().getSimpleName() + ">";
      }
    }
  }

  static List<Object> rows(ResultSet rs, String... names) throws SQLException {
    List<Object> out = new ArrayList<>();
    try (rs) {
      while (rs.next()) {
        Map<String, Object> row = new LinkedHashMap<>();
        for (String n : names) {
          Object v;
          try { v = rs.getObject(n); } catch (SQLException e) { v = null; }
          row.put(n.toLowerCase(Locale.ROOT), v == null ? null : (v instanceof Number || v instanceof Boolean) ? v : v.toString());
        }
        out.add(row);
      }
    }
    return out;
  }

  static String str(Object o) {
    return o == null || String.valueOf(o).isEmpty() ? null : String.valueOf(o);
  }

  static void meta(Object id, String connName, Map<String, Object> req) {
    try {
      Connection c = conn(connName);
      DatabaseMetaData md = c.getMetaData();
      String what = String.valueOf(req.get("what"));
      String catalog = str(req.get("catalog"));
      String schema = str(req.get("schema"));
      String table = str(req.get("table"));
      Map<String, Object> body = new LinkedHashMap<>();
      switch (what) {
        case "schemas" -> {
          body.put("schemas", rows(md.getSchemas(), "TABLE_SCHEM", "TABLE_CATALOG"));
          body.put("catalogs", rows(md.getCatalogs(), "TABLE_CAT"));
        }
        case "tables" -> body.put("tables", rows(md.getTables(catalog, schema, "%", new String[] { "TABLE", "VIEW", "BASE TABLE", "MATERIALIZED VIEW" }),
            "TABLE_CAT", "TABLE_SCHEM", "TABLE_NAME", "TABLE_TYPE", "REMARKS"));
        case "columns" -> body.put("columns", rows(md.getColumns(catalog, schema, table == null ? "%" : table, "%"),
            "TABLE_SCHEM", "TABLE_NAME", "COLUMN_NAME", "TYPE_NAME", "COLUMN_SIZE", "DECIMAL_DIGITS", "IS_NULLABLE", "COLUMN_DEF", "IS_AUTOINCREMENT", "REMARKS", "ORDINAL_POSITION"));
        case "indexes" -> body.put("indexes", rows(md.getIndexInfo(catalog, schema, table, false, true),
            "INDEX_NAME", "NON_UNIQUE", "COLUMN_NAME", "ORDINAL_POSITION"));
        case "keys" -> {
          body.put("primary", rows(md.getPrimaryKeys(catalog, schema, table), "COLUMN_NAME", "KEY_SEQ", "PK_NAME"));
          body.put("imported", rows(md.getImportedKeys(catalog, schema, table),
              "FKCOLUMN_NAME", "PKTABLE_SCHEM", "PKTABLE_NAME", "PKCOLUMN_NAME", "FK_NAME", "KEY_SEQ"));
        }
        default -> throw new IllegalArgumentException("unknown meta " + what);
      }
      reply(id, body);
    } catch (Throwable e) {
      fail(id, e);
    }
  }

  // A small JSON reader and writer, so the helper needs nothing beyond the JDK.
  static final class Json {
    final String s;
    int i;

    Json(String s) {
      this.s = s;
    }

    @SuppressWarnings("unchecked")
    static Map<String, Object> obj(Object o) {
      if (!(o instanceof Map)) throw new IllegalArgumentException("expected an object");
      return (Map<String, Object>) o;
    }

    static Object parse(String s) {
      Json j = new Json(s);
      Object v = j.value();
      j.ws();
      if (j.i != s.length()) throw new IllegalArgumentException("trailing data at " + j.i);
      return v;
    }

    void ws() {
      while (i < s.length() && Character.isWhitespace(s.charAt(i))) i++;
    }

    Object value() {
      ws();
      char c = s.charAt(i);
      switch (c) {
        case '{': {
          i++;
          Map<String, Object> m = new LinkedHashMap<>();
          ws();
          if (s.charAt(i) == '}') { i++; return m; }
          while (true) {
            ws();
            String k = string();
            ws();
            i++; // :
            m.put(k, value());
            ws();
            if (s.charAt(i++) == '}') return m;
          }
        }
        case '[': {
          i++;
          List<Object> l = new ArrayList<>();
          ws();
          if (s.charAt(i) == ']') { i++; return l; }
          while (true) {
            l.add(value());
            ws();
            if (s.charAt(i++) == ']') return l;
          }
        }
        case '"':
          return string();
        case 't': i += 4; return true;
        case 'f': i += 5; return false;
        case 'n': i += 4; return null;
        default: {
          int st = i;
          while (i < s.length() && "+-0123456789.eE".indexOf(s.charAt(i)) >= 0) i++;
          String n = s.substring(st, i);
          if (n.contains(".") || n.contains("e") || n.contains("E")) return Double.parseDouble(n);
          return Long.parseLong(n);
        }
      }
    }

    String string() {
      StringBuilder sb = new StringBuilder();
      i++; // opening quote
      while (true) {
        char c = s.charAt(i++);
        if (c == '"') return sb.toString();
        if (c != '\\') { sb.append(c); continue; }
        char e = s.charAt(i++);
        switch (e) {
          case 'n' -> sb.append('\n');
          case 't' -> sb.append('\t');
          case 'r' -> sb.append('\r');
          case 'b' -> sb.append('\b');
          case 'f' -> sb.append('\f');
          case 'u' -> { sb.append((char) Integer.parseInt(s.substring(i, i + 4), 16)); i += 4; }
          default -> sb.append(e);
        }
      }
    }

    static String write(Object o) {
      StringBuilder sb = new StringBuilder();
      write(o, sb);
      return sb.toString();
    }

    static void write(Object o, StringBuilder sb) {
      if (o == null) sb.append("null");
      else if (o instanceof Boolean || o instanceof Integer || o instanceof Long || o instanceof Short) sb.append(o);
      else if (o instanceof Map<?, ?> m) {
        sb.append('{');
        boolean first = true;
        for (Map.Entry<?, ?> e : m.entrySet()) {
          if (!first) sb.append(',');
          first = false;
          str(String.valueOf(e.getKey()), sb);
          sb.append(':');
          write(e.getValue(), sb);
        }
        sb.append('}');
      } else if (o instanceof Collection<?> l) {
        sb.append('[');
        boolean first = true;
        for (Object v : l) {
          if (!first) sb.append(',');
          first = false;
          write(v, sb);
        }
        sb.append(']');
      } else if (o instanceof Number n) {
        double d = n.doubleValue();
        if (Double.isNaN(d) || Double.isInfinite(d)) str(n.toString(), sb);
        else sb.append(n);
      } else str(o.toString(), sb);
    }

    static void str(String s, StringBuilder sb) {
      sb.append('"');
      for (int k = 0; k < s.length(); k++) {
        char c = s.charAt(k);
        switch (c) {
          case '"' -> sb.append("\\\"");
          case '\\' -> sb.append("\\\\");
          case '\n' -> sb.append("\\n");
          case '\r' -> sb.append("\\r");
          case '\t' -> sb.append("\\t");
          default -> {
            if (c < 0x20) sb.append(String.format("\\u%04x", (int) c));
            else sb.append(c);
          }
        }
      }
      sb.append('"');
    }
  }
}
