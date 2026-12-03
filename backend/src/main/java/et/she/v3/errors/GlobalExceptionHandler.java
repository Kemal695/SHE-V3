package et.she.v3.errors;

import com.fasterxml.jackson.databind.ObjectMapper;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.slf4j.MDC;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.AccessDeniedException;
import org.springframework.security.core.AuthenticationException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;
import org.springframework.web.context.request.WebRequest;
import org.springframework.web.servlet.mvc.method.annotation.ResponseEntityExceptionHandler;
import org.springframework.web.servlet.resource.NoResourceFoundException;

import java.io.IOException;
import java.util.HashMap;
import java.util.Map;
import java.util.UUID;

/**
 * Maps all exceptions to the canonical error envelope (V3-ERROR-CODES.md §1).
 *
 * Envelope:
 * <pre>
 * {
 *   "error": {
 *     "code": "USER_NOT_FOUND",
 *     "message": "User 8a3b... does not exist",
 *     "http_status": 404,
 *     "request_id": "req-uuid-...",
 *     "details": { ... }
 *   }
 * }
 * </pre>
 *
 * Codes are part of the public API contract (V3-ERROR-CODES.md §12.1) —
 * once shipped they cannot be renamed, only deprecated with a 12-month sunset.
 *
 * QUA-04 fix — extends ResponseEntityExceptionHandler so the framework's own
 * Spring-MVC error paths (405 method-not-supported, 415 media-type-not-
 * supported, binding errors) render the canonical SHE envelope instead of
 * Spring's ProblemDetail, and (previously) instead of falling through the
 * Exception catch-all as 500 INTERNAL_ERROR: a GET on a POST-only route used
 * to return 500.
 *
 * NOTE on method shape: since Spring 6.1 the parent's handlers are themselves
 * @ExceptionHandler-annotated, so the inherited exceptions (e.g.
 * MethodArgumentNotValidException, HttpMessageNotReadableException) must be
 * handled by OVERRIDING the parent's protected methods — declaring a second
 * @ExceptionHandler for the same type in this bean is an ambiguous-mapping
 * startup error. Overrides below keep the exact behaviour the old standalone
 * handlers had (VALIDATION_FAILED 400 with field details / readable-JSON 400).
 */
@RestControllerAdvice
public class GlobalExceptionHandler extends ResponseEntityExceptionHandler {

    private static final Logger log = LoggerFactory.getLogger(GlobalExceptionHandler.class);

    private final ObjectMapper objectMapper;

    public GlobalExceptionHandler(ObjectMapper objectMapper) {
        this.objectMapper = objectMapper;
        Holder.set(objectMapper);
    }

    // =========================================================================
    // SHE-domain exceptions
    // =========================================================================

    @ExceptionHandler(SheException.class)
    public void sheException(SheException ex, HttpServletRequest req, HttpServletResponse resp) throws IOException {
        writeError(resp, req, ex.getCode(), ex.getMessage(), ex.getHttpStatus(), ex.getDetails());
    }

    // =========================================================================
    // QUA-04 — Spring-MVC framework errors (ResponseEntityExceptionHandler)
    // =========================================================================

    /**
     * Bean-validation failure (@Valid request bodies). Overrides the parent so
     * the envelope matches V3-ERROR-CODES §4 (VALIDATION_FAILED) with per-field
     * details instead of ProblemDetail.
     */
    @Override
    protected ResponseEntity<Object> handleMethodArgumentNotValid(
            org.springframework.web.bind.MethodArgumentNotValidException ex,
            HttpHeaders headers, org.springframework.http.HttpStatusCode status,
            WebRequest request) {
        Map<String, Object> details = new HashMap<>();
        ex.getBindingResult().getFieldErrors().forEach(fe ->
            details.put(fe.getField(), fe.getDefaultMessage()));
        Map<String, Object> body = envelope("VALIDATION_FAILED", "Request validation failed", 400, details);
        return new ResponseEntity<>(body, headers, HttpStatus.BAD_REQUEST);
    }

    /**
     * Malformed/unreadable JSON bodies. QUA-04: previously fell into the
     * Exception catch-all and returned 500 INTERNAL_ERROR for what is a plain
     * client input error. Now VALIDATION_FAILED 400 via the parent override
     * (the parent sends 400 too; this keeps the SHE envelope).
     */
    @Override
    protected ResponseEntity<Object> handleHttpMessageNotReadable(
            org.springframework.http.converter.HttpMessageNotReadableException ex,
            HttpHeaders headers, org.springframework.http.HttpStatusCode status,
            WebRequest request) {
        Map<String, Object> body = envelope("VALIDATION_FAILED", "Request body is not readable JSON", 400, null);
        return new ResponseEntity<>(body, headers, HttpStatus.BAD_REQUEST);
    }

    /** 405 — e.g. GET on a POST-only route; was 500 via the catch-all. */
    @Override
    protected ResponseEntity<Object> handleHttpRequestMethodNotSupported(
            org.springframework.web.HttpRequestMethodNotSupportedException ex,
            HttpHeaders headers, org.springframework.http.HttpStatusCode status,
            WebRequest request) {
        Map<String, Object> body = envelope("METHOD_NOT_ALLOWED", ex.getMessage(), 405, null);
        return new ResponseEntity<>(body, headers, HttpStatus.METHOD_NOT_ALLOWED);
    }

    /** 415 — e.g. POST with a text/plain body to a JSON endpoint; was 500. */
    @Override
    protected ResponseEntity<Object> handleHttpMediaTypeNotSupported(
            org.springframework.web.HttpMediaTypeNotSupportedException ex,
            HttpHeaders headers, org.springframework.http.HttpStatusCode status,
            WebRequest request) {
        Map<String, Object> body = envelope("MEDIA_TYPE_NOT_SUPPORTED", ex.getMessage(), 415, null);
        return new ResponseEntity<>(body, headers, HttpStatus.UNSUPPORTED_MEDIA_TYPE);
    }

    /**
     * Type mismatch (e.g. "abc" where a UUID is expected). QUA-04: was 500 via
     * the catch-all; now VALIDATION_FAILED 400. Override of the parent's
     * handleTypeMismatch — a standalone @ExceptionHandler for the same type
     * would be an ambiguous mapping with the parent's root handleException.
     */
    @Override
    protected ResponseEntity<Object> handleTypeMismatch(
            org.springframework.beans.TypeMismatchException ex,
            HttpHeaders headers, org.springframework.http.HttpStatusCode status,
            WebRequest request) {
        Map<String, Object> body = envelope("VALIDATION_FAILED", "Request argument is not valid", 400, null);
        return new ResponseEntity<>(body, headers, HttpStatus.BAD_REQUEST);
    }

    /**
     * Unmatched paths — a typo'd route, or /actuator/** struck on the main port
     * when the management server runs on a separate port — resolve to a
     * NoResourceFoundException in Spring 6 rather than a plain 404. Treat it as
     * the 404 it is, NOT an INTERNAL_ERROR: otherwise the catch-all below masks
     * ordinary routing misses as server errors (this is why /actuator/health on
     * the main port used to return 500 instead of 404).
     *
     * Override of the parent's handler (standalone @ExceptionHandler for
     * NoResourceFoundException is ambiguous with the parent's root
     * handleException — an actual startup failure hit in verification).
     */
    @Override
    protected ResponseEntity<Object> handleNoResourceFoundException(
            NoResourceFoundException ex,
            HttpHeaders headers, org.springframework.http.HttpStatusCode status,
            WebRequest request) {
        Map<String, Object> body = envelope("RESOURCE_NOT_FOUND", ex.getMessage(), 404, null);
        return new ResponseEntity<>(body, headers, HttpStatus.NOT_FOUND);
    }

    // =========================================================================
    // Security
    // =========================================================================

    public static void unauthorized(HttpServletRequest req, HttpServletResponse resp,
                                    AuthenticationException ex) throws IOException {
        writeErrorStatic(resp, req, "AUTH_TOKEN_INVALID", ex.getMessage(), 401);
    }

    public static void forbidden(HttpServletRequest req, HttpServletResponse resp,
                                 AccessDeniedException ex) throws IOException {
        writeErrorStatic(resp, req, "RBAC_FORBIDDEN", "Insufficient role for this action", 403);
    }

    /**
     * QUA-12 — 403 envelope for a role guard that moved from a controller into
     * SecurityConfig: same canonical envelope, but with the exact code+message
     * the old in-controller SheException produced, so clients see byte-identical
     * denials after the move.
     */
    public static void forbiddenAs(HttpServletResponse resp, HttpServletRequest req,
                                   String code, String message) throws IOException {
        writeErrorStatic(resp, req, code, message, 403);
    }

    @ExceptionHandler(AccessDeniedException.class)
    public void accessDenied(AccessDeniedException ex, HttpServletRequest req, HttpServletResponse resp) throws IOException {
        writeError(resp, req, "RBAC_FORBIDDEN", "Insufficient role for this action", 403, null);
    }

    // =========================================================================
    // Remaining client errors
    // =========================================================================

    @ExceptionHandler(IllegalArgumentException.class)
    public void illegalArg(IllegalArgumentException ex, HttpServletRequest req, HttpServletResponse resp) throws IOException {
        // SEC-14 fix — the framework's own IAE messages can quote internal
        // class names and caller input back out; generic 400 detail, same code.
        writeError(resp, req, "VALIDATION_FAILED", "Request argument is not valid", 400, null);
    }

    // =========================================================================
    // Catch-all
    // =========================================================================

    @ExceptionHandler(Exception.class)
    public void unhandled(Exception ex, HttpServletRequest req, HttpServletResponse resp) throws IOException {
        log.error("Unhandled exception — request_id={}", MDC.get("reqId"), ex);
        writeError(resp, req, "INTERNAL_ERROR", "An internal error occurred", 500, null);
    }

    // =========================================================================
    // Helpers
    // =========================================================================

    /**
     * Builds the canonical error body for the RVEH overrides (framework errors
     * return ResponseEntity, so they need the body as a Map rather than a
     * servlet write).
     */
    private static Map<String, Object> envelope(String code, String message, int status,
                                                Map<String, Object> details) {
        Map<String, Object> error = new HashMap<>();
        error.put("code", code);
        error.put("message", message != null ? message : "");
        error.put("http_status", status);
        String reqId = MDC.get("reqId");
        if (reqId == null) reqId = "req-" + UUID.randomUUID();
        error.put("request_id", reqId);
        if (details != null && !details.isEmpty()) {
            error.put("details", details);
        }
        Map<String, Object> body = new HashMap<>();
        body.put("error", error);
        return body;
    }

    private void writeError(HttpServletResponse resp, HttpServletRequest req,
                            String code, String message, int status,
                            Map<String, Object> details) throws IOException {
        resp.setStatus(status);
        resp.setContentType(MediaType.APPLICATION_JSON_VALUE);
        resp.setCharacterEncoding("UTF-8");

        Map<String, Object> error = new HashMap<>();
        error.put("code", code);
        error.put("message", message);
        error.put("http_status", status);
        String reqId = MDC.get("reqId");
        if (reqId == null) reqId = "req-" + UUID.randomUUID();
        error.put("request_id", reqId);
        if (details != null && !details.isEmpty()) {
            error.put("details", details);
        }

        Map<String, Object> body = new HashMap<>();
        body.put("error", error);

        objectMapper.writeValue(resp.getWriter(), body);
    }

    private static void writeErrorStatic(HttpServletResponse resp, HttpServletRequest req,
                                           String code, String message, int status) throws IOException {
        // QUA-04: reuse the configured ObjectMapper via a static holder so the
        // security-entrypoint envelope serialises identically to every other
        // error (JavaTimeModule, snake_case etc.), instead of a bare new mapper.
        ObjectMapper mapper = Holder.mapper != null ? Holder.mapper : new ObjectMapper();
        resp.setStatus(status);
        resp.setContentType(MediaType.APPLICATION_JSON_VALUE);
        resp.setCharacterEncoding("UTF-8");
        String reqId = MDC.get("reqId");
        if (reqId == null) reqId = "req-" + UUID.randomUUID();

        Map<String, Object> error = new HashMap<>();
        error.put("code", code);
        error.put("message", message != null ? message : "");
        error.put("http_status", status);
        error.put("request_id", reqId);

        Map<String, Object> body = new HashMap<>();
        body.put("error", error);

        mapper.writeValue(resp.getWriter(), body);
    }

    /** Spring injects the configured ObjectMapper into the advice instance; the
     * static entry points (security filter entrypoints) reach for it here. */
    private static class Holder {
        static volatile ObjectMapper mapper;

        static void set(ObjectMapper m) { mapper = m; }
    }
}
