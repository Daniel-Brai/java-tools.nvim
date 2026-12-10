import java.lang.reflect.InvocationHandler;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.lang.reflect.Proxy;
import java.sql.Connection;
import java.sql.Statement;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Recording stand-ins for a DataSource, a ConnectionProvider, a Connection and its statements.
 * They implement every public interface of what they wrap, delegate every call, and only note
 * what a statement binds and how long it runs. Result sets are never wrapped, so reading rows
 * costs nothing extra.
 */
final class CaptureJdbc {

    private static final AtomicInteger CONNECTIONS = new AtomicInteger();

    private static final ConcurrentHashMap<Class<?>, Class<?>[]> INTERFACES = new ConcurrentHashMap<>();

    private CaptureJdbc() {
    }

    static boolean isOurs(Object o) {
        return Proxy.isProxyClass(o.getClass()) && Proxy.getInvocationHandler(o) instanceof Wrapper;
    }

    static Object dataSource(Object real) {
        return proxy(real, new Wrapper(real) {
            @Override
            Object after(Method m, Object[] args, Object result) {
                return result instanceof Connection && m.getName().equals("getConnection")
                        ? connection((Connection) result)
                        : result;
            }
        });
    }

    static Object provider(Object real) {
        return proxy(real, new Wrapper(real) {
            @Override
            Object[] before(Method m, Object[] args) {
                if (m.getName().equals("closeConnection") && args != null && args.length == 1) {
                    args[0] = unwrap(args[0]);
                }

                return args;
            }

            @Override
            Object after(Method m, Object[] args, Object result) {
                return result instanceof Connection && m.getName().equals("getConnection")
                        ? connection((Connection) result)
                        : result;
            }
        });
    }

    static Connection connection(Connection real) {
        return (Connection) proxy(real, new ConnectionHandler(real, CONNECTIONS.incrementAndGet()));
    }

    private static Object unwrap(Object o) {
        return o != null && isOurs(o) ? ((Wrapper) Proxy.getInvocationHandler(o)).real : o;
    }

    private static Object proxy(Object real, Wrapper handler) {
        Class<?>[] interfaces = INTERFACES.computeIfAbsent(real.getClass(), CaptureJdbc::interfaces);
        return Proxy.newProxyInstance(real.getClass().getClassLoader(), interfaces, handler);
    }

    private static Class<?>[] interfaces(Class<?> type) {
        Set<Class<?>> all = new LinkedHashSet<>();

        for (Class<?> c = type; c != null; c = c.getSuperclass()) {
            collect(c.getInterfaces(), all);
        }

        all.removeIf(i -> !Modifier.isPublic(i.getModifiers()));

        return all.toArray(new Class<?>[0]);
    }

    private static void collect(Class<?>[] interfaces, Set<Class<?>> into) {
        for (Class<?> i : interfaces) {
            if (into.add(i)) {
                collect(i.getInterfaces(), into);
            }
        }
    }

    /** Delegates everything. Subclasses look at the arguments or the result of some calls. */
    private static class Wrapper implements InvocationHandler {

        final Object real;

        Wrapper(Object real) {
            this.real = real;
        }

        Object[] before(Method m, Object[] args) {
            return args;
        }

        Object after(Method m, Object[] args, Object result) {
            return result;
        }

        @Override
        public Object invoke(Object proxy, Method m, Object[] args) throws Throwable {
            if (m.getDeclaringClass() == Object.class) {
                return objectMethod(proxy, m, args);
            }

            if (JavaToolsCapture.sink == null) {
                return call(m, args);
            }

            args = before(m, args);

            return after(m, args, call(m, args));
        }

        Object call(Method m, Object[] args) throws Throwable {
            try {
                return m.invoke(real, args);
            } catch (InvocationTargetException e) {
                throw e.getCause();
            }
        }

        private Object objectMethod(Object proxy, Method m, Object[] args) throws Throwable {
            switch (m.getName()) {
                case "equals":
                    return proxy == args[0] || real.equals(unwrap(args[0]));
                case "hashCode":
                    return real.hashCode();
                default:
                    return call(m, args);
            }
        }
    }

    /** A connection: hands out recording statements and notes commits and rollbacks. */
    private static final class ConnectionHandler extends Wrapper {

        final int id;

        int tx = 1;

        ConnectionHandler(Connection real, int id) {
            super(real);
            this.id = id;
        }

        @Override
        Object after(Method m, Object[] args, Object result) {
            switch (m.getName()) {
                case "prepareStatement":
                case "prepareCall":
                case "createStatement":
                    if (!(result instanceof Statement)) {
                        return result;
                    }

                    String sql = args != null && args.length > 0 && args[0] instanceof String ? (String) args[0] : null;

                    return proxy(result, new StatementHandler((Statement) result, this, sql));
                case "commit":
                case "rollback":
                    CaptureSink s = JavaToolsCapture.sink;

                    if (s != null && !s.paused) {
                        s.offer(CaptureRecord.tx(id, tx, m.getName()));
                    }

                    tx++;
                    return result;
                default:
                    return result;
            }
        }
    }

    /**
     * A statement: keeps the values bound since the last execution, the rows of a batch, and
     * times each execution.
     */
    private static final class StatementHandler extends Wrapper {

        private static final int MAX_BATCH_ROWS = 50;

    private static final int MAX_PARAMETERS = 65_535;

        private final ConnectionHandler connection;

        private String sql;

        private Object[] values = new Object[8];

        private int count;

        private List<Object[]> batch;

        private int batched;

        StatementHandler(Statement real, ConnectionHandler connection, String sql) {
            super(real);
            this.connection = connection;
            this.sql = sql;
        }

        @Override
        public Object invoke(Object proxy, Method m, Object[] args) throws Throwable {
            if (JavaToolsCapture.sink == null || m.getDeclaringClass() == Object.class) {
                return super.invoke(proxy, m, args);
            }

            String name = m.getName();

            if (name.startsWith("set") && args != null && args.length >= 2 && args[0] instanceof Integer) {
                bind((Integer) args[0], name, args[1]);
                return call(m, args);
            }

            switch (name) {
                case "clearParameters":
                    count = 0;
                    Arrays.fill(values, null);
                    return call(m, args);
                case "addBatch":
                    addBatch(args);
                    return call(m, args);
                case "clearBatch":
                    batch = null;
                    batched = 0;
                    return call(m, args);
                case "execute":
                case "executeQuery":
                case "executeUpdate":
                case "executeLargeUpdate":
                case "executeBatch":
                case "executeLargeBatch":
                    return execute(m, args, name);
                default:
                    return call(m, args);
            }
        }

        private void bind(int index, String setter, Object value) {
            // A bad index is the driver's to refuse, and a huge one must not allocate here.
            if (index < 1 || index > MAX_PARAMETERS) {
                return;
            }

            if (index > values.length) {
                values = Arrays.copyOf(values, Math.max(index, values.length * 2));
            }

            values[index - 1] = CaptureValues.of(setter, value);
            count = Math.max(count, index);
        }

        private void addBatch(Object[] args) {
            if (batch == null) {
                batch = new ArrayList<>();
            }

            batched++;

            if (batch.size() < MAX_BATCH_ROWS) {
                batch.add(args != null && args.length == 1 ? new Object[] {args[0]} : Arrays.copyOf(values, count));
            }
        }

        private Object execute(Method m, Object[] args, String name) throws Throwable {
            if (args != null && args.length > 0 && args[0] instanceof String) {
                sql = (String) args[0];
            }

            long start = System.nanoTime();
            Object result = null;
            Throwable error = null;

            try {
                result = call(m, args);
                return result;
            } catch (Throwable e) {
                error = e;
                throw e;
            } finally {
                emit(name, start, result, error);
            }
        }

        /** Records a statement that ran. Never throws: the application's result comes first. */
        private void emit(String name, long start, Object result, Throwable error) {
            try {
                record(name, start, result, error);
            } catch (Throwable ignored) {
                // A failure to record loses the record, never the statement.
            }
        }

        private void record(String name, long start, Object result, Throwable error) {
            long nanos = System.nanoTime() - start;
            CaptureSink s = JavaToolsCapture.sink;

            if (s == null || s.paused) {
                return;
            }

            CaptureRecord r = new CaptureRecord();
            r.kind = name;
            r.nanos = nanos;
            r.sql = sql != null ? sql : name.endsWith("Batch") ? "-- a batch of statements" : "";
            r.connection = connection.id;
            r.tx = connection.tx;
            r.thread = Thread.currentThread().getName();
            r.at = System.currentTimeMillis();
            r.error = error == null ? null : error.getClass().getSimpleName() + ": " + error.getMessage();

            if (name.endsWith("Batch")) {
                r.batch = batch;
                r.batched = batched;
                batch = null;
                batched = 0;
            } else {
                r.values = Arrays.copyOf(values, count);
            }

            r.rows = rows(result);
            s.offer(r);
        }

        private static long rows(Object result) {
            if (result instanceof Integer || result instanceof Long) {
                return ((Number) result).longValue();
            }

            if (result instanceof int[]) {
                long sum = 0;

                for (int n : (int[]) result) {
                    sum += Math.max(n, 0);
                }

                return sum;
            }

            return -1;
        }
    }
}
