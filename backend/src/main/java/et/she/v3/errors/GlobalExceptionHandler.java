package et.she.v3.errors;

import com.fasterxml.jackson.databind.ObjectMapper;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.slf4j.MDC;
import org.springframework.http.MediaType;
import org.springframework.security.access.AccessDeniedException;
import org.springframework.security.core.AuthenticationException;
import org.springframework.http.converter.HttpMessageNotReadableException;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;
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
 */
@RestControllerAdvice
public class GlobalExceptionHandler {

    private static final Logger log = LoggerFactory.getLogger(GlobalExceptionHandler.class);

    private final ObjectMapper objectMapper;

    public GlobalExceptionHandler(ObjectMapper objectMapper) {
        this.objectMapper = objectMapper;
    }

    // =========================================================================
    // SHE-domain exceptions
    // =========================================================================

    @ExceptionHandler(SheException.class)
    public void sheException(SheException ex, HttpServletRequest req, HttpServletResponse resp) throws IOException {
        writeError(resp, req, ex.getCode(), ex.getMessage(), ex.getHttpStatus(), ex.getDetails());
    }

    // =========================================================================
    // Validation
    // =========================================================================

    @ExceptionHandler(MethodArgumentNotValidException.class)
    public void validation(MethodArgumentNotValidException ex, HttpServletRequest req, HttpServletResponse resp) throws IOException {
        Map<String, Object> details = new HashMap<>();
        ex.getBindingResult().getFieldErrors().forEach(fe ->
            details.put(fe.getField(), fe.getDefaultMessage()));
        writeError(resp, req, "VALIDATION_FAILED", "Request validation failed", 400, details);
    }

    @ExceptionHandler(IllegalArgumentException.class)
    public void illegalArg(IllegalArgumentException ex, HttpServletRequest req, HttpServletResponse resp) throws IOException {
        // SEC-14 fix — the framework's own IAE messages can quote internal
        // class names and caller input back out; generic 400 detail, same code.
        writeError(resp, req, "VALIDATION_FAILED", "Request argument is not valid", 400, null);
    }

    /**
     * QUA-04 fix — malformed/unreadable JSON bodies (HttpMessageNotReadableException)
     * fell into the Exception catch-all and returned 500 INTERNAL_ERROR for what
     * is a plain client input error. Map to VALIDATION_FAILED 400.
     */
    @ExceptionHandler(HttpMessageNotReadableException.class)
    public void unreadable(HttpMessageNotReadableException ex, HttpServletRequest req, HttpServletResponse resp) throws IOException {
        writeError(resp, req, "VALIDATION_FAILED", "Request body is not readable JSON", 400, null);
    }

    /**
     * Unmatched paths — a typo'd route, or /actuator/** struck on the main port
     * when the management server runs on a separate port — resolve to a
     * NoResourceFoundException in Spring 6 rather than a plain 404. Treat it as
     * the 404 it is, NOT an INTERNAL_ERROR: otherwise the catch-all below masks
     * ordinary routing misses as server errors (this is why /actuator/health on
     * the main port used to return 500 instead of 404).
     */
    @ExceptionHandler(NoResourceFoundException.class)
    public void noResource(NoResourceFoundException ex, HttpServletRequest req, HttpServletResponse resp) throws IOException {
        writeError(resp, req, "RESOURCE_NOT_FOUND", ex.getMessage(), 404, null);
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

    @ExceptionHandler(AccessDeniedException.class)
    public void accessDenied(AccessDeniedException ex, HttpServletRequest req, HttpServletResponse resp) throws IOException {
        writeError(resp, req, "RBAC_FORBIDDEN", "Insufficient role for this action", 403, null);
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

        new com.fasterxml.jackson.databind.ObjectMapper().writeValue(resp.getWriter(), body);
    }
}
