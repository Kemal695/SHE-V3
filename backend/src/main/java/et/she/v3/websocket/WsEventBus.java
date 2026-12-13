package et.she.v3.websocket;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import et.she.v3.security.AuthenticatedUser;
import et.she.v3.security.JwtService;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;
import org.springframework.web.socket.CloseStatus;
import org.springframework.web.socket.TextMessage;
import org.springframework.web.socket.WebSocketSession;
import org.springframework.web.socket.handler.ConcurrentWebSocketSessionDecorator;
import org.springframework.web.socket.handler.TextWebSocketHandler;

import java.time.Instant;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;

/**
 * WebSocket event bus — pushes real-time events to connected Flutter apps.
 *
 * V3-API-SPECIFICATION §14 — WSS /ws/v3.
 * P1-4: auth via Sec-WebSocket-Protocol: bearer.<jwt> subprotocol header.
 *
 * Event types (V3-API-SPECIFICATION §14.3):
 *   - node.state       — per-param update (from MQTT params/local)
 *   - node.telemetry   — diagnostics (RSSI, heap, uptime)
 *   - node.presence    — online/offline (from MQTT LWT)
 *   - energy.update    — real-time power + cost
 *   - ota.progress     — OTA download/flash progress
 *   - scene.activated  — scene execution
 *   - automation.triggered — automation fired
 *   - notification.received — push notification
 *
 * Session management: each session is keyed by user_id + tenant_id.
 * Subscriptions are tracked per session (home_id / node_id scope).
 *
 * <p>V3.4 review H2 — delivery is FAIL-CLOSED and home-scoped. Every session is
 * bounded to the homes its authenticated user may actually see (computed at
 * connect from home_members), an event is delivered only when its home is in
 * that set, and user-addressed events (notifications, subscription activation)
 * go to that user's sessions only. The previous behaviour delivered every
 * tenant event to every unscoped session — in the shared B2C tenant that was
 * every customer's device activity to every other customer.</p>
 */
@Component
public class WsEventBus extends TextWebSocketHandler {

    private static final Logger log = LoggerFactory.getLogger(WsEventBus.class);

    private final JwtService jwtService;
    private final ObjectMapper objectMapper;
    private final WsAccessService wsAccessService;

    /** All active sessions keyed by session ID. */
    private final Map<String, WsSession> sessions = new ConcurrentHashMap<>();

    /** Reverse index: tenant_id → set of session IDs (for fan-out). */
    private final Map<UUID, Set<String>> sessionsByTenant = new ConcurrentHashMap<>();

    public WsEventBus(JwtService jwtService, ObjectMapper objectMapper, WsAccessService wsAccessService) {
        this.jwtService = jwtService;
        this.objectMapper = objectMapper;
        this.wsAccessService = wsAccessService;
    }

    // =========================================================================
    // WebSocketHandler
    // =========================================================================

    @Override
    public void afterConnectionEstablished(WebSocketSession session) {
        AuthenticatedUser user = (AuthenticatedUser) session.getAttributes().get("user");
        if (user == null || user.tenantId() == null) {
            log.warn("WS connect rejected: no authenticated user or null tenant_id in session attributes");
            closeQuietly(session, CloseStatus.POLICY_VIOLATION);
            return;
        }
        WsSession ws = new WsSession(session, user);
        // V3.4 review H2 — the session's delivery scope is the user's own homes,
        // resolved once at connect. A subscribe frame can narrow it but never
        // widen it.
        Set<UUID> accessible = wsAccessService.accessibleHomeIds(user);
        ws.accessibleHomeIds.addAll(accessible);
        ws.subscribedHomeIds.addAll(accessible);
        sessions.put(session.getId(), ws);
        sessionsByTenant.computeIfAbsent(user.tenantId(), k -> ConcurrentHashMap.newKeySet())
                .add(session.getId());
        log.info("WS connected: user={} tenant={} sessionId={} homes={}",
                user.email(), user.tenantId(), session.getId(), accessible.size());
    }

    @Override
    protected void handleTextMessage(WebSocketSession session, TextMessage message) {
        try {
            JsonNode root = objectMapper.readTree(message.getPayload());
            String action = root.path("action").asText();
            WsSession ws = sessions.get(session.getId());
            if (ws == null) return;

            switch (action) {
                case "subscribe" -> {
                    String scope = root.path("scope").asText();
                    String targetId = root.path("home_id").asText(root.path("node_id").asText());
                    if ("home".equals(scope)) {
                        UUID homeId = UUID.fromString(targetId);
                        // V3.4 review H2 — a subscription may only NARROW the
                        // connect-time scope. A home outside it is ignored (and
                        // logged), never granted.
                        if (ws.accessibleHomeIds.contains(homeId)) {
                            ws.subscribedHomeIds.add(homeId);
                        } else {
                            log.warn("WS subscribe denied: session={} home={} is outside the user's homes",
                                    session.getId(), homeId);
                        }
                    } else if ("node".equals(scope)) {
                        UUID nodeId = UUID.fromString(targetId);
                        UUID homeId = wsAccessService.homeIdOfNode(ws.user, nodeId);
                        if (homeId != null && ws.accessibleHomeIds.contains(homeId)) {
                            ws.subscribedNodeIds.add(nodeId);
                        } else {
                            log.warn("WS subscribe denied: session={} node={} is outside the user's homes",
                                    session.getId(), nodeId);
                        }
                    }
                    // Logged deliberately: subscription is a SCOPING mechanism (the
                    // delivery set is bounded at connect; see isSubscribed()), so
                    // "is this client scoped?" is otherwise invisible in the logs.
                    log.info("WS subscribe: session={} scope={} target={} -> homes={} nodes={}",
                            session.getId(), scope, targetId,
                            ws.subscribedHomeIds.size(), ws.subscribedNodeIds.size());
                }
                case "unsubscribe" -> {
                    String scope = root.path("scope").asText();
                    String targetId = root.path("home_id").asText(root.path("node_id").asText());
                    if ("home".equals(scope)) {
                        ws.subscribedHomeIds.remove(UUID.fromString(targetId));
                    } else if ("node".equals(scope)) {
                        ws.subscribedNodeIds.remove(UUID.fromString(targetId));
                    }
                    log.info("WS unsubscribe: session={} scope={} target={} -> homes={} nodes={}",
                            session.getId(), scope, targetId,
                            ws.subscribedHomeIds.size(), ws.subscribedNodeIds.size());
                }
                case "ping" -> session.sendMessage(new TextMessage("{\"event\":\"pong\"}"));
            }
        } catch (Exception e) {
            log.warn("WS message handling error: {}", e.getMessage());
        }
    }

    @Override
    public void afterConnectionClosed(WebSocketSession session, CloseStatus status) {
        WsSession ws = sessions.remove(session.getId());
        if (ws != null) {
            Set<String> tenantSessions = sessionsByTenant.get(ws.user.tenantId());
            if (tenantSessions != null) {
                tenantSessions.remove(session.getId());
                if (tenantSessions.isEmpty()) {
                    sessionsByTenant.remove(ws.user.tenantId());
                }
            }
        }
        log.info("WS closed: sessionId={} status={}", session.getId(), status);
    }

    // =========================================================================
    // Event publishers (called by MqttSubscriberService + services)
    // =========================================================================

    public void publishNodeState(UUID tenantId, UUID homeId, UUID nodeId, UUID deviceId,
                                 String deviceName, String paramName, JsonNode value) {
        broadcast(tenantId, Map.of(
                "event", "node.state",
                "data", Map.of(
                        "nodeId", nodeId,
                        "deviceId", deviceId,
                        "deviceName", deviceName,
                        "paramName", paramName,
                        "value", value,
                        "timestamp", Instant.now().toString()
                )
        ), homeId, nodeId);
    }

    public void publishNodeTelemetry(UUID tenantId, UUID homeId, UUID nodeId, JsonNode telemetry) {
        broadcast(tenantId, Map.of(
                "event", "node.telemetry",
                "data", Map.of(
                        "nodeId", nodeId,
                        "telemetry", telemetry,
                        "timestamp", Instant.now().toString()
                )
        ), homeId, nodeId);
    }

    public void publishNodePresence(UUID tenantId, UUID homeId, UUID nodeId, boolean isOnline, Instant lastSeenAt) {
        broadcast(tenantId, Map.of(
                "event", "node.presence",
                "data", Map.of(
                        "nodeId", nodeId,
                        "isOnline", isOnline,
                        "lastSeenAt", lastSeenAt != null ? lastSeenAt.toString() : null
                )
        ), homeId, nodeId);
    }

    public void publishEnergyUpdate(UUID tenantId, UUID homeId, UUID nodeId, double powerW, double energyWh) {
        broadcast(tenantId, Map.of(
                "event", "energy.update",
                "data", Map.of(
                        "nodeId", nodeId,
                        "powerW", powerW,
                        "energyWh", energyWh,
                        "timestamp", Instant.now().toString()
                )
        ), homeId, nodeId);
    }

    public void publishOtaProgress(UUID tenantId, UUID homeId, String normalizedMac, String status,
                                   Integer progress, String version) {
        // OTA events broadcast to sessions in the specific tenant (P0-5 / H4 fix)
        Map<String, Object> data = new java.util.LinkedHashMap<>();
        data.put("event", "ota.progress");
        Map<String, Object> payload = new java.util.LinkedHashMap<>();
        payload.put("mac", normalizedMac);
        payload.put("status", status);
        if (progress != null) payload.put("progress", progress);
        if (version != null) payload.put("version", version);
        payload.put("timestamp", Instant.now().toString());
        data.put("data", payload);
        // V3.4 review H2 — scoped to the node's HOME. An OTA event for a MAC that
        // resolves to no node (unknown, unclaimed, or freshly wiped) has no home
        // and is dropped: device data is never broadcast across customers.
        if (tenantId != null && homeId != null) {
            broadcast(tenantId, data, homeId, null);
        } else {
            log.warn("OTA progress for MAC {} dropped — no tenant/home scope", normalizedMac);
        }
    }

    /**
     * Push subscription_activated to the paying user's sessions after a payment
     * webhook activates or extends a subscription, so the client unlocks premium
     * features without a reconnect. V3-PAYMENTS §3.2.
     *
     * <p>V3.4 review H2 — addressed to the USER, never the tenant.</p>
     */
    public void publishSubscriptionActivated(UUID tenantId, UUID userId, String plan) {
        Map<String, Object> data = new java.util.LinkedHashMap<>();
        data.put("event", "subscription_activated");
        Map<String, Object> payload = new java.util.LinkedHashMap<>();
        payload.put("userId", userId != null ? userId.toString() : "");
        payload.put("plan", plan);
        payload.put("timestamp", Instant.now().toString());
        data.put("data", payload);
        deliverToUser(tenantId, userId, data);
    }

    /**
     * Push a {@code notification.received} event to the recipient's sessions.
     * V3-API-SPECIFICATION §14.3. Emitted by {@code NotificationService} when an
     * inbox row is created, so a live client sees it without a refetch.
     *
     * <p>V3.4 review H2 — addressed to the USER, never the tenant.</p>
     *
     * @param payload {kind, category, title, body, nodeId?, timestamp}
     */
    public void publishNotificationReceived(UUID tenantId, UUID userId, Map<String, Object> payload) {
        Map<String, Object> data = new java.util.LinkedHashMap<>();
        data.put("event", "notification.received");
        data.put("data", payload);
        deliverToUser(tenantId, userId, data);
    }

    // =========================================================================
    // Broadcast helpers
    // =========================================================================

    private void broadcast(UUID tenantId, Map<String, Object> event) {
        broadcast(tenantId, event, null, null);
    }

    /**
     * Home-scoped fan-out with per-session subscription filtering.
     *
     * <p>V3.4 review H2 — FAIL CLOSED. An event is delivered only when it names
     * a home and that home is in the session's delivery set. Events with no
     * home are dropped here (they must use {@link #deliverToUser}); the old
     * behaviour delivered them to every session in the tenant.</p>
     */
    private void broadcast(UUID tenantId, Map<String, Object> event, UUID homeId, UUID nodeId) {
        if (homeId == null) {
            // No home scope = no customer boundary. Never fall back to the
            // tenant: in the shared B2C tenant that is every customer.
            log.warn("WS event without home scope dropped (event={})",
                    String.valueOf(event.get("event")));
            return;
        }
        Set<String> sessionIds = sessionsByTenant.get(tenantId);
        if (sessionIds == null || sessionIds.isEmpty()) return;

        String json;
        try {
            json = objectMapper.writeValueAsString(event);
        } catch (Exception e) {
            log.error("Failed to serialize WS event: {}", e.getMessage());
            return;
        }

        TextMessage msg = new TextMessage(json);
        for (String sessionId : sessionIds) {
            WsSession ws = sessions.get(sessionId);
            if (ws != null && ws.session.isOpen() && isSubscribed(ws, homeId, nodeId)) {
                try {
                    ws.session.sendMessage(msg);
                } catch (Exception e) {
                    // QUA-08 — a failing session is a WARN: silent DEBUG hides
                    // dead consumers while the UI shows a live connection.
                    log.warn("WS send failed for session {}: {}", sessionId, e.getMessage());
                }
            }
        }
    }

    /** User-addressed delivery: only that user's sessions, never the tenant. */
    private void deliverToUser(UUID tenantId, UUID userId, Map<String, Object> event) {
        if (tenantId == null || userId == null) {
            log.warn("WS user event without tenant/user scope dropped (event={})",
                    String.valueOf(event.get("event")));
            return;
        }
        Set<String> sessionIds = sessionsByTenant.get(tenantId);
        if (sessionIds == null || sessionIds.isEmpty()) return;

        String json;
        try {
            json = objectMapper.writeValueAsString(event);
        } catch (Exception e) {
            log.error("Failed to serialize WS event: {}", e.getMessage());
            return;
        }

        TextMessage msg = new TextMessage(json);
        for (String sessionId : sessionIds) {
            WsSession ws = sessions.get(sessionId);
            if (ws != null && ws.session.isOpen() && userId.equals(ws.user.userId())) {
                try {
                    ws.session.sendMessage(msg);
                } catch (Exception e) {
                    log.warn("WS send failed for session {}: {}", sessionId, e.getMessage());
                }
            }
        }
    }

    /** Fail-closed: an event reaches a session only for a home in its delivery set. */
    private boolean isSubscribed(WsSession ws, UUID homeId, UUID nodeId) {
        return homeId != null && ws.subscribedHomeIds.contains(homeId);
    }

    private void broadcastToAll(Map<String, Object> event) {
        // V3.4 review H2 — no event may cross a customer boundary. This method is
        // kept only as a loud guard against reintroducing tenant-wide fallbacks.
        log.warn("WS broadcastToAll refused (event={}) — user/home scope required",
                String.valueOf(event.get("event")));
    }

    private void closeQuietly(WebSocketSession session, CloseStatus status) {
        try {
            session.close(status);
        } catch (Exception ignored) {}
    }

    // =========================================================================
    // Session wrapper
    // =========================================================================

    /**
     * QUA-08 fix — WebSocketSession.sendMessage is NOT thread-safe, and the
     * broadcast loops call it from event threads (MQTT ingest, payment
     * webhooks, scheduled jobs) while the container thread runs ping/pong on
     * the same session. Concurrent send attempts on one standard session throw
     * TEXTMESSAGE_PARTIAL_WRITING / IllegalStateException and drop the event.
     * Wrapping each session in ConcurrentWebSocketSessionDecorator
     * serializes writes (buffer cap 512 KB / 5 s send-time limit, then the
     * slow consumer is disconnected rather than blocking the producer).
     */
    private static class WsSession {
        final WebSocketSession session;
        final AuthenticatedUser user;
        /** Homes the user may receive events for (resolved at connect). */
        final Set<UUID> accessibleHomeIds = ConcurrentHashMap.newKeySet();
        /** Homes the session currently receives events for (⊆ accessibleHomeIds). */
        final Set<UUID> subscribedHomeIds = ConcurrentHashMap.newKeySet();
        final Set<UUID> subscribedNodeIds = ConcurrentHashMap.newKeySet();

        WsSession(WebSocketSession session, AuthenticatedUser user) {
            this.session = new ConcurrentWebSocketSessionDecorator(session, 5000, 512 * 1024);
            this.user = user;
        }
    }
}
