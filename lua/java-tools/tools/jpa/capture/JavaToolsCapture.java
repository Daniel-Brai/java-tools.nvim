import java.lang.reflect.Field;
import java.lang.reflect.Modifier;
import java.sql.Connection;
import java.sql.DatabaseMetaData;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import javax.sql.DataSource;

/**
 * Loaded into the debugged application once, by a logpoint on the line of Hibernate's
 * LogicalConnectionManagedImpl that has just acquired a JDBC connection.
 *
 * It swaps the DataSource Hibernate gets connections from, or failing that the
 * ConnectionProvider itself, for one that hands out recording connections, and wraps the
 * connection of the frame too. From then on statements are recorded without the debugger:
 * no breakpoint, no evaluation, no pause. Records stream to Neovim over a local socket, and
 * closing that socket puts every swapped field back.
 */
public final class JavaToolsCapture {

    private static final String KEY = "java-tools.capture";

    private static final List<Runnable> RESTORE = new ArrayList<>();

    static volatile CaptureSink sink;

    private JavaToolsCapture() {
    }

    /**
     * Called by the logpoint with the LogicalConnectionManagedImpl of the frame and
     * "port:token:packages", packages being the project's package prefixes separated by
     * commas. Returns the line the logpoint prints. Never throws.
     */
    public static synchronized String install(Object logical, String address) {
        // The property only marks the JVM as captured. The token stays out of it, since system
        // properties show in actuator and JMX.
        if (sink == null && System.getProperties().putIfAbsent(KEY, "on") != null) {
            // Another copy of this class, loaded by a logpoint hit on another thread, owns the capture.
            return "java-tools-capture installed";
        }

        try {
            if (sink == null) {
                String[] parts = address.split(":", 3);
                CaptureRecord.packages = parts.length < 3 || parts[2].isEmpty() ? new String[0] : parts[2].split(",");
                CaptureSink opened = CaptureSink.open(Integer.parseInt(parts[0]), parts[1]);
                Map<String, Object> hello = new LinkedHashMap<>();
                hello.put("t", "hello");
                hello.put("wrapped", swap(logical));
                hello.put("hibernate", hibernateVersion(logical));
                hello.put("pid", ProcessHandle.current().pid());
                hello.put("java", System.getProperty("java.version"));
                database(hello, (Connection) field(logical, "physicalConnection"));
                try {
                    // Started before it is published, so a sink that can't write is never live.
                    opened.start(hello);
                } catch (Throwable e) {
                    opened.closeSocket();
                    throw e;
                }

                sink = opened;
            }

            wrapCurrent(logical);

            return "java-tools-capture installed";
        } catch (Throwable e) {
            if (sink == null) {
                // Nothing is recorded yet, so whatever was swapped goes back.
                uninstall();
            }

            return "java-tools-capture failed " + e.getClass().getSimpleName() + ": " + e.getMessage();
        }
    }

    /** Puts every swapped field back. Connections handed out before stop record nothing more. */
    static synchronized void uninstall() {
        sink = null;

        for (Runnable r : RESTORE) {
            try {
                r.run();
            } catch (Throwable ignored) {
                // The object may be gone with its session factory.
            }
        }

        RESTORE.clear();
        CaptureRecord.reset();
        System.getProperties().remove(KEY);
    }

    /**
     * Swaps the source of connections of the session factory behind this logical connection.
     * A DataSource field of the provider is the usual case, as with Spring Boot. A provider
     * without one is swapped where the session factory holds it.
     */
    private static String swap(Object logical) throws Exception {
        Object provider = provider(logical);

        if (provider == null) {
            return "connection";
        }

        for (Class<?> c = provider.getClass(); c != null; c = c.getSuperclass()) {
            for (Field f : c.getDeclaredFields()) {
                if (Modifier.isStatic(f.getModifiers()) || !DataSource.class.isAssignableFrom(f.getType())
                        || !f.getType().isInterface()) {
                    continue;
                }

                f.setAccessible(true);
                Object original = f.get(provider);

                if (original != null && !CaptureJdbc.isOurs(original)) {
                    set(provider, f, original, CaptureJdbc.dataSource(original));
                    return "datasource";
                }
            }
        }

        Object factory = factory(logical);
        boolean swapped = false;

        if (factory != null) {
            Object proxy = CaptureJdbc.provider(provider);
            List<Object> holders = new ArrayList<>();
            holders.add(factory);

            for (Field f : allFields(factory.getClass())) {
                if (f.getType().getName().endsWith("FastSessionServices")) {
                    f.setAccessible(true);
                    holders.add(f.get(factory));
                }
            }

            for (Object holder : holders) {
                for (Field f : allFields(holder.getClass())) {
                    if (!Modifier.isStatic(f.getModifiers()) && f.getType().isInstance(proxy)) {
                        f.setAccessible(true);

                        if (f.get(holder) == provider) {
                            set(holder, f, provider, proxy);
                            swapped = true;
                        }
                    }
                }
            }
        }

        return swapped ? "provider" : "connection";
    }

    private static void wrapCurrent(Object logical) throws Exception {
        Field f = fieldOf(logical.getClass(), "physicalConnection");
        f.setAccessible(true);
        Object current = f.get(logical);

        if (current instanceof Connection && !CaptureJdbc.isOurs(current)) {
            f.set(logical, CaptureJdbc.connection((Connection) current));
        }
    }

    private static Object provider(Object logical) {
        try {
            Object access = callOrField(logical, "getJdbcConnectionAccess", "jdbcConnectionAccess");
            return field(access, "connectionProvider");
        } catch (Throwable e) {
            return null;
        }
    }

    private static Object factory(Object logical) {
        try {
            Object access = callOrField(logical, "getJdbcConnectionAccess", "jdbcConnectionAccess");

            for (Field f : allFields(access.getClass())) {
                f.setAccessible(true);
                Object owner = f.get(access);

                if (owner != null && hasMethod(owner.getClass(), "getFactory")) {
                    return owner.getClass().getMethod("getFactory").invoke(owner);
                }
            }
        } catch (Throwable ignored) {
            // Without the factory only the DataSource swap and the current connection work.
        }

        return null;
    }

    private static void set(Object holder, Field f, Object original, Object replacement) throws Exception {
        f.set(holder, replacement);
        RESTORE.add(() -> {
            try {
                if (f.get(holder) == replacement) {
                    f.set(holder, original);
                }
            } catch (IllegalAccessException e) {
                throw new IllegalStateException(e);
            }
        });
    }

    private static void database(Map<String, Object> hello, Connection connection) {
        try {
            DatabaseMetaData meta = connection.getMetaData();
            hello.put("product", meta.getDatabaseProductName());
            hello.put("version", meta.getDatabaseProductVersion());
            hello.put("url", meta.getURL());
            hello.put("user", meta.getUserName());
        } catch (Throwable ignored) {
            // The records still work without the database's name.
        }
    }

    private static String hibernateVersion(Object logical) {
        try {
            Class<?> version = Class.forName("org.hibernate.Version", false, logical.getClass().getClassLoader());
            return String.valueOf(version.getMethod("getVersionString").invoke(null));
        } catch (Throwable e) {
            return null;
        }
    }

    private static Object callOrField(Object target, String method, String name) throws Exception {
        if (hasMethod(target.getClass(), method)) {
            java.lang.reflect.Method m = methodOf(target.getClass(), method);
            m.setAccessible(true);
            return m.invoke(target);
        }

        return field(target, name);
    }

    static Object field(Object target, String name) throws Exception {
        Field f = fieldOf(target.getClass(), name);
        f.setAccessible(true);
        return f.get(target);
    }

    private static Field fieldOf(Class<?> type, String name) throws NoSuchFieldException {
        for (Class<?> c = type; c != null; c = c.getSuperclass()) {
            for (Field f : c.getDeclaredFields()) {
                if (f.getName().equals(name)) {
                    return f;
                }
            }
        }

        throw new NoSuchFieldException(type.getName() + "." + name);
    }

    private static List<Field> allFields(Class<?> type) {
        List<Field> list = new ArrayList<>();

        for (Class<?> c = type; c != null && c != Object.class; c = c.getSuperclass()) {
            for (Field f : c.getDeclaredFields()) {
                if (!Modifier.isStatic(f.getModifiers()) && !f.getType().isPrimitive()) {
                    list.add(f);
                }
            }
        }

        return list;
    }

    private static boolean hasMethod(Class<?> type, String name) {
        return methodOf(type, name) != null;
    }

    private static java.lang.reflect.Method methodOf(Class<?> type, String name) {
        for (Class<?> c = type; c != null; c = c.getSuperclass()) {
            for (java.lang.reflect.Method m : c.getDeclaredMethods()) {
                if (m.getName().equals(name) && m.getParameterCount() == 0) {
                    return m;
                }
            }
        }

        return null;
    }
}
