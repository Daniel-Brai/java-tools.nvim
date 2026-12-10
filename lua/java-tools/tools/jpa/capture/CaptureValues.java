import java.io.InputStream;
import java.io.Reader;
import java.math.BigDecimal;
import java.math.BigInteger;
import java.time.temporal.TemporalAccessor;
import java.util.UUID;

/**
 * A bound value as the statement holds it, and its text with a type tag for Neovim, which
 * renders the literal of the database it talks to.
 *
 * Tags: s string, n number, b boolean, d date, t time, ts timestamp, tz timestamp with an
 * offset, u uuid, x bytes, o anything else, z null.
 */
final class CaptureValues {

    private static final int MAX_TEXT = 4000;

    private static final int MAX_BYTES = 64;

    private static final char[] HEX = "0123456789abcdef".toCharArray();

    /** Values that can change after binding, or that would be read, are copied right away. */
    private static final class Snapshot {

        final String tag;

        final String text;

        Snapshot(String tag, String text) {
            this.tag = tag;
            this.text = text;
        }
    }

    static final Snapshot NULL = new Snapshot("z", null);

    private CaptureValues() {
    }

    static Object of(String setter, Object value) {
        if (value == null || setter.equals("setNull")) {
            return NULL;
        }

        if (value instanceof byte[]) {
            return bytes((byte[]) value);
        }

        if (value instanceof java.sql.Timestamp) {
            return new Snapshot("ts", ((java.sql.Timestamp) value).toLocalDateTime().toString());
        }

        if (value instanceof java.sql.Date) {
            return new Snapshot("d", ((java.sql.Date) value).toLocalDate().toString());
        }

        if (value instanceof java.sql.Time) {
            return new Snapshot("t", ((java.sql.Time) value).toLocalTime().toString());
        }

        if (value instanceof java.util.Date) {
            return new Snapshot("tz", ((java.util.Date) value).toInstant().toString());
        }

        if (value instanceof InputStream || value instanceof Reader || value instanceof java.sql.Blob
                || value instanceof java.sql.Clob || value instanceof java.sql.Array) {
            return new Snapshot("o", "<" + value.getClass().getSimpleName() + ">");
        }

        return value;
    }

    static String tag(Object value) {
        if (value instanceof Snapshot) {
            return ((Snapshot) value).tag;
        }

        if (value instanceof CharSequence) {
            // A string cut short would write the cut value if run again, so it gets no literal.
            return ((CharSequence) value).length() > MAX_TEXT ? "o" : "s";
        }

        if (value instanceof Character || value instanceof Enum) {
            return "s";
        }

        if (value instanceof Boolean) {
            return "b";
        }

        if (value instanceof Number) {
            return value instanceof BigDecimal || value instanceof BigInteger || value instanceof Long
                    || value instanceof Integer || value instanceof Short || value instanceof Byte
                    || value instanceof Double || value instanceof Float ? "n" : "o";
        }

        if (value instanceof UUID) {
            return "u";
        }

        if (value instanceof TemporalAccessor && value.getClass().getName().startsWith("java.time.")) {
            return temporal(value.getClass().getSimpleName());
        }

        return "o";
    }

    static String text(Object value) {
        if (value instanceof Snapshot) {
            return ((Snapshot) value).text;
        }

        if (value instanceof Enum) {
            return ((Enum<?>) value).name();
        }

        if (value instanceof BigDecimal) {
            return ((BigDecimal) value).toPlainString();
        }

        String s = String.valueOf(value);

        return s.length() > MAX_TEXT ? s.substring(0, MAX_TEXT) : s;
    }

    private static String temporal(String type) {
        switch (type) {
            case "LocalDate":
                return "d";
            case "LocalTime":
                return "t";
            case "LocalDateTime":
                return "ts";
            case "OffsetDateTime":
            case "ZonedDateTime":
            case "Instant":
                return "tz";
            default:
                return "o";
        }
    }

    private static Snapshot bytes(byte[] b) {
        int n = Math.min(b.length, MAX_BYTES);
        char[] out = new char[n * 2];

        for (int i = 0; i < n; i++) {
            out[i * 2] = HEX[(b[i] >> 4) & 0xf];
            out[i * 2 + 1] = HEX[b[i] & 0xf];
        }

        return new Snapshot(b.length > MAX_BYTES ? "o" : "x", b.length > MAX_BYTES ? "<" + b.length + " bytes>"
                : new String(out));
    }
}
