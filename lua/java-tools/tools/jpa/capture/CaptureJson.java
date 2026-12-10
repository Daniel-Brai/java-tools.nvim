import java.util.Map;

/** Writes JSON straight into a StringBuilder, without intermediate objects. */
final class CaptureJson {

    private static final char[] HEX = "0123456789abcdef".toCharArray();

    private CaptureJson() {
    }

    static void field(StringBuilder out, String name, Object value) {
        out.append(",\"").append(name).append("\":");
        value(out, value);
    }

    static void object(StringBuilder out, Map<String, Object> map) {
        out.append('{');
        boolean first = true;

        for (Map.Entry<String, Object> e : map.entrySet()) {
            if (!first) {
                out.append(',');
            }

            first = false;
            string(out, e.getKey());
            out.append(':');
            value(out, e.getValue());
        }

        out.append('}');
    }

    private static void value(StringBuilder out, Object value) {
        if (value == null) {
            out.append("null");
        } else if (value instanceof Number || value instanceof Boolean) {
            out.append(value);
        } else {
            string(out, value.toString());
        }
    }

    static void string(StringBuilder out, String s) {
        if (s == null) {
            out.append("null");
            return;
        }

        out.append('"');

        for (int i = 0, n = s.length(); i < n; i++) {
            char c = s.charAt(i);

            if (c == '"' || c == '\\') {
                out.append('\\').append(c);
            } else if (c == '\n') {
                out.append("\\n");
            } else if (c == '\r') {
                out.append("\\r");
            } else if (c == '\t') {
                out.append("\\t");
            } else if (c < 0x20) {
                out.append("\\u00").append(HEX[c >> 4]).append(HEX[c & 0xf]);
            } else {
                out.append(c);
            }
        }

        out.append('"');
    }
}
