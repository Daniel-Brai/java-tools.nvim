import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * One executed statement, or a commit or rollback. Filled on the application's thread with
 * references only, written as JSON on the writer thread.
 */
final class CaptureRecord {

    private static final int MAX_FRAMES = 24;

    /** Keeps class references, without which newer JDKs refuse a frame's descriptor. */
    private static final StackWalker WALKER = StackWalker.getInstance(StackWalker.Option.RETAIN_CLASS_REFERENCE);

    /**
     * Walks a second, at most. A walk of a debugged application's stack costs about a tenth of
     * a millisecond, so statements past this reuse the frames of the last walk of the same
     * SQL, marked as sampled, and capturing a load test costs at most a tenth of a core.
     */
    private static final int WALKS_PER_SECOND = 1000;

    private static final AtomicInteger WALKS = new AtomicInteger();

    private static volatile long window;

    /** Frames and cause of the last walk of each SQL, for statements over the budget. */
    private static final Map<String, Object[]> LAST_WALK = new ConcurrentHashMap<>();

    /** Frame text by method and bytecode index, as reading a line number is costly. Writer thread only. */
    private static final Map<String, String> FRAME_TEXT = new HashMap<>();

    private static final int MAX_CACHED = 4096;

    /**
     * Where a request enters the application. Frames from there out are the server's, never
     * the project's, so the walk stops at the first one.
     */
    private static final String[] BOUNDARIES = {
        "org.apache.catalina.",
        "org.apache.coyote.",
        "org.eclipse.jetty.",
        "io.undertow.",
        "io.netty.",
        "reactor.netty.",
        "jakarta.servlet.",
        "javax.servlet.",
        "org.springframework.web.servlet.FrameworkServlet",
        "org.springframework.web.filter.",
        "org.springframework.scheduling.",
        "org.junit.",
        "java.util.concurrent.ThreadPoolExecutor",
    };

    /** Package prefixes of the project, whose frames are kept. Empty keeps all but the JDK's. */
    static volatile String[] packages = new String[0];

    boolean transaction;

    String kind;

    String sql;

    String thread;

    String error;

    private static final String FLUSH = "flush";

    String via;

    long nanos;

    long at;

    long rows;

    int connection;

    int tx;

    int batched;

    Object[] values;

    List<Object[]> batch;

    StackWalker.StackFrame[] frames;

    boolean sampled;

    static CaptureRecord tx(int connection, int tx, String what) {
        CaptureRecord r = new CaptureRecord();
        r.transaction = true;
        r.kind = what;
        r.connection = connection;
        r.tx = tx;
        r.at = System.currentTimeMillis();
        return r;
    }

    /**
     * The frames of the project and of repository proxies, nearest first, and what got
     * Hibernate here: a load of an entity or an association, a flush, or a query.
     */
    void walk() {
        if (overBudget()) {
            Object[] earlier = LAST_WALK.get(sql);

            if (earlier != null) {
                frames = (StackWalker.StackFrame[]) earlier[0];
                via = (String) earlier[1];
                sampled = true;
                return;
            }
        }

        frames = WALKER.walk(stream -> stream
                .takeWhile(CaptureRecord::inside)
                .filter(this::keep)
                .limit(MAX_FRAMES)
                .toArray(StackWalker.StackFrame[]::new));

        if (via == null) {
            via = "query";
        }

        if (LAST_WALK.size() >= MAX_CACHED) {
            LAST_WALK.clear();
        }

        LAST_WALK.put(sql, new Object[] {frames, via});
    }

    /** Lets go of cached frames, and the classes they hold, when the capture stops. */
    static void reset() {
        LAST_WALK.clear();
    }

    private static boolean overBudget() {
        long now = System.nanoTime();

        if (now - window > 1_000_000_000L) {
            window = now;
            WALKS.set(0);
        }

        return WALKS.incrementAndGet() > WALKS_PER_SECOND;
    }

    private static boolean inside(StackWalker.StackFrame f) {
        String cls = f.getClassName();

        for (String b : BOUNDARIES) {
            if (cls.startsWith(b)) {
                return false;
            }
        }

        return true;
    }

    private boolean keep(StackWalker.StackFrame f) {
        String cls = f.getClassName();

        if (cls.startsWith("org.hibernate.")) {
            // Frames come nearest first, and a flush runs persisters too, so a flush frame
            // further out outranks a load seen first.
            if (via != FLUSH) {
                if (cls.startsWith("org.hibernate.event.internal.AbstractFlushing")
                        || cls.startsWith("org.hibernate.engine.spi.ActionQueue")) {
                    via = FLUSH;
                } else if (via == null && (cls.startsWith("org.hibernate.loader.") || cls.startsWith("org.hibernate.persister.")
                        || cls.startsWith("org.hibernate.event.internal.DefaultLoad")
                        || cls.startsWith("org.hibernate.collection."))) {
                    via = "load";
                }
            }

            return false;
        }

        if (cls.contains("$Proxy")) {
            return !f.getMethodName().startsWith("execute") && !f.getMethodName().startsWith("prepare");
        }

        String[] own = packages;

        if (own.length == 0) {
            return !cls.startsWith("java.") && !cls.startsWith("jdk.") && !cls.startsWith("sun.")
                    && !cls.startsWith("Capture") && !cls.startsWith("JavaToolsCapture");
        }

        for (String p : own) {
            if (cls.startsWith(p)) {
                return true;
            }
        }

        return false;
    }

    void write(StringBuilder out) {
        out.append("{\"t\":\"").append(transaction ? "tx" : "stmt").append('"');
        CaptureJson.field(out, "kind", kind);
        CaptureJson.field(out, "conn", connection);
        CaptureJson.field(out, "tx", tx);
        CaptureJson.field(out, "at", at);

        if (!transaction) {
            CaptureJson.field(out, "sql", sql);
            CaptureJson.field(out, "thread", thread);
            CaptureJson.field(out, "via", via);
            out.append(",\"ms\":").append(nanos / 1_000_000.0);

            if (rows >= 0) {
                CaptureJson.field(out, "rows", rows);
            }

            if (error != null) {
                CaptureJson.field(out, "error", error);
            }

            if (values != null) {
                out.append(",\"values\":");
                values(out, values);
            }

            if (batch != null) {
                CaptureJson.field(out, "batched", batched);
                out.append(",\"batch\":[");

                for (int i = 0; i < batch.size(); i++) {
                    out.append(i == 0 ? "" : ",");
                    values(out, batch.get(i));
                }

                out.append(']');
            }

            if (sampled) {
                out.append(",\"sampled\":true");
            }

            out.append(",\"frames\":[");

            for (int i = 0; frames != null && i < frames.length; i++) {
                out.append(i == 0 ? "" : ",");
                CaptureJson.string(out, text(frames[i]));
            }

            out.append(']');
        }

        out.append('}');
    }

    private static String text(StackWalker.StackFrame f) {
        String key = f.getClassName() + '#' + f.getMethodName() + f.getDescriptor() + '@' + f.getByteCodeIndex();
        String text = FRAME_TEXT.get(key);

        if (text == null) {
            if (FRAME_TEXT.size() >= MAX_CACHED) {
                FRAME_TEXT.clear();
            }

            text = f.getClassName() + '|' + f.getMethodName() + '|' + f.getLineNumber();
            FRAME_TEXT.put(key, text);
        }

        return text;
    }

    private static void values(StringBuilder out, Object[] values) {
        out.append('[');

        for (int i = 0; i < values.length; i++) {
            Object v = values[i] == null ? CaptureValues.NULL : values[i];
            out.append(i == 0 ? "[" : ",[");
            CaptureJson.string(out, CaptureValues.tag(v));
            out.append(',');
            CaptureJson.string(out, CaptureValues.text(v));
            out.append(']');
        }

        out.append(']');
    }
}
