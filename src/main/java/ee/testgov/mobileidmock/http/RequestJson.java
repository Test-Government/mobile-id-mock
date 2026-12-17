package ee.testgov.mobileidmock.http;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.DeserializationFeature;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.cfg.CoercionAction;
import com.fasterxml.jackson.databind.cfg.CoercionInputShape;
import com.fasterxml.jackson.databind.type.LogicalType;
import io.javalin.json.JsonMapper;

import java.io.IOException;
import java.io.InputStream;
import java.io.UncheckedIOException;
import java.lang.reflect.Type;

/**
 * The application's JSON mapper: it reads request bodies and writes nothing. An answer is written with
 * {@link Answers}; a handler that hands an object to the framework to serialise fails instead of
 * putting a framework default on the wire.
 *
 * <p>A body is a JSON object whose known members are strings. Nothing is converted: a number or a
 * boolean where a string belongs is refused like an array or an object there. A body that is not such an
 * object (no content, {@code null}, an array, text that is not JSON) raises {@link BadRequestException}
 * with {@link #MALFORMED}.
 */
public final class RequestJson implements JsonMapper {

    /** The {@code error} of a request whose body cannot be read. The mock's own wording. */
    public static final String MALFORMED = "Malformed request body";

    private final ObjectMapper mapper = com.fasterxml.jackson.databind.json.JsonMapper.builder()
            .withCoercionConfig(LogicalType.Textual, coercion -> coercion
                    .setCoercion(CoercionInputShape.Integer, CoercionAction.Fail)
                    .setCoercion(CoercionInputShape.Float, CoercionAction.Fail)
                    .setCoercion(CoercionInputShape.Boolean, CoercionAction.Fail))
            .build();

    @Override
    public <T> T fromJsonString(String json, Type targetType) {
        try {
            return read(mapper.readValue(json, mapper.constructType(targetType)));
        } catch (JsonProcessingException e) {
            throw new BadRequestException(MALFORMED);
        }
    }

    @Override
    public <T> T fromJsonStream(InputStream json, Type targetType) {
        try {
            return read(mapper.readValue(json, mapper.constructType(targetType)));
        } catch (JsonProcessingException e) {
            throw new BadRequestException(MALFORMED);
        } catch (IOException e) {
            throw new UncheckedIOException(e);
        }
    }

    /**
     * A file that is one JSON object and nothing after it, read from its bytes, so that a byte order
     * mark in front of the text is passed over. A request body is not held to "nothing after it".
     *
     * @throws BadRequestException with {@link #MALFORMED} if the bytes are anything else
     */
    public <T> T fromJsonDocument(byte[] json, Class<T> type) {
        try {
            return read(mapper.readerFor(type).with(DeserializationFeature.FAIL_ON_TRAILING_TOKENS).<T>readValue(json));
        } catch (IOException e) {
            throw new BadRequestException(MALFORMED);
        }
    }

    /** The JSON text {@code null} is read as no object at all. */
    private static <T> T read(T value) {
        if (value == null) {
            throw new BadRequestException(MALFORMED);
        }
        return value;
    }
}
