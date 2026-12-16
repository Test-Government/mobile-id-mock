package ee.testgov.mobileidmock.http;

import io.javalin.http.Context;

import java.nio.charset.StandardCharsets;
import java.util.List;

/**
 * The JSON of an answer, written member by member. Every answer of the mock is built with this class
 * ({@link Answers}), so what is on the wire is decided where the answer is made and by nothing else: a member exists because
 * {@link #string}, {@link #bool}, {@link #object} or {@link #array} was called for it, in the order of
 * the calls, and there is no way to write {@code null}. The text has no whitespace; a string escapes the quotation mark, the reverse
 * solidus and the control characters below U+0020, and nothing else. The bytes are UTF-8.
 */
public final class JsonBody {

    /** The {@code Content-Type} of every JSON answer. */
    public static final String CONTENT_TYPE = "application/json";

    private static final String SENT = JsonBody.class.getName() + ".sent";

    private final StringBuilder members = new StringBuilder();

    private JsonBody() {
    }

    public static JsonBody object() {
        return new JsonBody();
    }

    public JsonBody string(String name, String value) {
        if (value == null) {
            throw new IllegalArgumentException("No value for " + name + ": an absent member is one that is not written");
        }
        return member(name, quoted(value));
    }

    public JsonBody bool(String name, boolean value) {
        return member(name, String.valueOf(value));
    }

    public JsonBody object(String name, JsonBody value) {
        return member(name, value.text());
    }

    /** An array of objects, in the order of the list; {@code []} for an empty one. */
    public JsonBody array(String name, List<JsonBody> values) {
        StringBuilder array = new StringBuilder("[");
        for (JsonBody value : values) {
            if (array.length() > 1) {
                array.append(',');
            }
            array.append(value.text());
        }
        return member(name, array.append(']').toString());
    }

    public String text() {
        return "{" + members + "}";
    }

    /** Writes the answer and marks the request as answered ({@link #sent}). */
    public void send(Context ctx) {
        ctx.attribute(SENT, Boolean.TRUE);
        ctx.contentType(CONTENT_TYPE).result(text().getBytes(StandardCharsets.UTF_8));
    }

    /** Whether an answer of this class was written for the request: a status alone does not say so. */
    public static boolean sent(Context ctx) {
        return ctx.attribute(SENT) != null;
    }

    private JsonBody member(String name, String json) {
        if (!members.isEmpty()) {
            members.append(',');
        }
        members.append(quoted(name)).append(':').append(json);
        return this;
    }

    private static String quoted(String value) {
        StringBuilder out = new StringBuilder(value.length() + 2).append('"');
        for (int i = 0; i < value.length(); i++) {
            char c = value.charAt(i);
            switch (c) {
                case '"' -> out.append("\\\"");
                case '\\' -> out.append("\\\\");
                case '\n' -> out.append("\\n");
                case '\r' -> out.append("\\r");
                case '\t' -> out.append("\\t");
                default -> {
                    if (c < 0x20) {
                        out.append(String.format("\\u%04x", (int) c));
                    } else {
                        out.append(c);
                    }
                }
            }
        }
        return out.append('"').toString();
    }
}
