package et.she.v3.mqtt;

import et.she.v3.config.SheProperties;
import jakarta.annotation.PostConstruct;
import jakarta.annotation.PreDestroy;
import org.eclipse.paho.client.mqttv3.*;
import org.eclipse.paho.client.mqttv3.persist.MemoryPersistence;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

import javax.net.ssl.KeyManagerFactory;
import javax.net.ssl.SSLContext;
import javax.net.ssl.TrustManagerFactory;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyStore;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;

/**
 * MQTT subscriber service — Spring Boot's link to the device fleet.
 *
 * V3-ARCHITECTURE §7.2 — shared subscription distributes messages across Spring Boot instances.
 * V3-MQTT-STANDARDS §7 — shared sub group `she-backend`.
 *
 * Subscribes to (shared), one subscription per device->cloud direction:
 *   $share/she-backend/she/+/+/+/+/telemetry
 *   $share/she-backend/she/+/+/+/+/status
 *   $share/she-backend/she/+/+/+/+/params/local
 *   $share/she-backend/she/+/+/+/+/energy
 *   $share/she-backend/she/+/+/+/+/ota/status
 *   $share/she-backend/she/+/+/+/+/ota/progress
 *
 * NOTE: MQTT topic filters support only `+` and `#` — there is NO regex alternation.
 * A combined filter such as `.../+/(telemetry|status|...)` is treated as a literal
 * 8-level topic, so it matches nothing AND is rejected by the broker ACL. That is why
 * each direction is subscribed separately (see DEVICE_PUBLISH_DIRECTIONS).
 *
 * V3-SECURITY-MODEL §4.4 — P1-10: backend uses client cert + explicit ACL, NO superuser.
 *
 * QUA-13 — this class is now the CONNECTION LIFECYCLE + DISPATCH layer only
 * (broker connect/mTLS/reconnect/subscribe, topic parsing, the RLS transaction
 * wrapper and the per-direction switch). The message handlers live in the
 * per-aggregate ingest services:
 *
 *   MqttCatalogIngestService      config, params/local   (nodes/node_devices/node_params)
 *   MqttMonitoringIngestService   telemetry, status, energy
 *   MqttOtaIngestService          ota/status, ota/progress
 *   MqttLocalMirrorIngestService  schedules/scenes/rules, local-status
 */
@Service
public class MqttSubscriberService implements MqttCallbackExtended {

    private static final Logger log = LoggerFactory.getLogger(MqttSubscriberService.class);

    /**
     * Directions a device publishes to the cloud (V3-MQTT-STANDARDS §3).
     * Subscribed individually because MQTT topic filters have no regex support —
     * a single `(a|b|c)` alternation filter matches nothing and is ACL-denied.
     */
    private static final List<String> DEVICE_PUBLISH_DIRECTIONS = List.of(
            "telemetry", "status", "params/local", "energy", "ota/status", "ota/progress",
            // Device-local store reports (local-first kit). The device is the source
            // of truth for its offline schedules/scenes/rules; these directions are
            // how the cloud mirror in device_local_store stays current — published
            // after every mutation (LAN or MQTT) and once on every reconnect.
            "schedules", "scenes", "rules",
            // P2-6 local status (kit P9/B7): board self-assessment — clock
            // source/drift, NVS capacity, store counts — upserted into
            // node_local_status by handleLocalStatus().
            "local-status");

    private final SheProperties props;

    /**
     * Opens a real transaction around MQTT ingest.
     *
     * <p>{@code processMessageWithRls} is called from {@code messageArrived} in this
     * same class, so a {@code @Transactional} annotation on it never takes effect —
     * Spring's proxy is bypassed on self-invocation. With no transaction, the
     * {@code SET LOCAL app.is_platform_admin} issued below is discarded by Postgres
     * ("SET LOCAL can only be used in transaction blocks"), the RLS GUCs are never
     * applied, and every ingest path fails to resolve its device: the log fills with
     * "telemetry from unknown MAC" and no telemetry/energy is ever stored.</p>
     *
     * <p>Driving the transaction programmatically keeps the GUC, the JdbcTemplate and
     * the JPA repositories bound to one connection for the whole dispatch. The ingest
     * services' repository calls join this same transaction.</p>
     */
    private final org.springframework.transaction.support.TransactionTemplate txTemplate;
    private final org.springframework.jdbc.core.JdbcTemplate jdbcTemplate;

    private final MqttCatalogIngestService catalogIngest;
    private final MqttMonitoringIngestService monitoringIngest;
    private final MqttOtaIngestService otaIngest;
    private final MqttLocalMirrorIngestService localMirrorIngest;

    /**
     * QUA-07 fix — volatile: the watchdog executor thread (safeReconnect)
     * and the Paho callback threads (connectionLost) can both call connect()
     * concurrently; without volatile the reconnect thread could observe a
     * stale null reference and build a SECOND client while the first was
     * mid-handshake.
     */
    private volatile IMqttAsyncClient mqttClient;
    private final ScheduledExecutorService reconnectExecutor = Executors.newSingleThreadScheduledExecutor();

    public MqttSubscriberService(SheProperties props,
                                 org.springframework.jdbc.core.JdbcTemplate jdbcTemplate,
                                 org.springframework.transaction.PlatformTransactionManager txManager,
                                 MqttCatalogIngestService catalogIngest,
                                 MqttMonitoringIngestService monitoringIngest,
                                 MqttOtaIngestService otaIngest,
                                 MqttLocalMirrorIngestService localMirrorIngest) {
        this.props = props;
        this.jdbcTemplate = jdbcTemplate;
        this.txTemplate = new org.springframework.transaction.support.TransactionTemplate(txManager);
        this.catalogIngest = catalogIngest;
        this.monitoringIngest = monitoringIngest;
        this.otaIngest = otaIngest;
        this.localMirrorIngest = localMirrorIngest;
    }

    @PostConstruct
    public void start() {
        try {
            connect();
        } catch (Exception e) {
            log.error("MQTT initial connect failed — will retry every 10s", e);
        }
        // Always-on watchdog: a single one-shot retry is not enough — a broker
        // restart (or a failed retry while the broker is still starting) used
        // to leave the subscriber disconnected forever with zero clients.
        reconnectExecutor.scheduleWithFixedDelay(this::safeReconnect, 10, 10, TimeUnit.SECONDS);
    }

    @PreDestroy
    public void stop() {
        try {
            if (mqttClient != null && mqttClient.isConnected()) {
                mqttClient.disconnect().waitForCompletion(5000);
            }
            if (mqttClient != null) {
                mqttClient.close();
            }
            reconnectExecutor.shutdownNow();
        } catch (Exception e) {
            log.warn("MQTT shutdown error: {}", e.getMessage());
        }
    }

    // =========================================================================
    // CONNECT
    // =========================================================================

    private synchronized void connect() throws Exception {
        String brokerUrl = props.mqtt().brokerUrl();
        String clientId = props.mqtt().clientIdPrefix() + "-" + UUID.randomUUID().toString().substring(0, 8);

        log.info("MQTT connecting: broker={} clientId={}", brokerUrl, clientId);

        MqttConnectOptions opts = new MqttConnectOptions();
        opts.setCleanSession(true);             // stateless — shared sub rebalances on reconnect
        opts.setAutomaticReconnect(false);      // we handle reconnect ourselves
        opts.setConnectionTimeout(10);
        opts.setKeepAliveInterval(30);
        opts.setMaxInflight(1000);

        // mTLS — P1-10: client cert + explicit ACL, NO superuser
        SSLOptions sslOpts = buildSslOptions();
        opts.setSocketFactory(sslOpts.sslContext().getSocketFactory());

        // Release any previous client before replacing it. Every reconnect used to
        // build a new MqttAsyncClient and drop the old reference, leaking a client
        // plus its threads and socket on each cycle.
        if (mqttClient != null) {
            try {
                mqttClient.close();
            } catch (Exception e) {
                log.debug("closing previous MQTT client: {}", e.getMessage());
            }
            mqttClient = null;
        }

        mqttClient = new MqttAsyncClient(brokerUrl, clientId, new MemoryPersistence());
        mqttClient.setCallback(this);

        // Connect. Subscriptions are NOT set up here — connectComplete() does that,
        // so there is exactly one path and it runs on every (re)connection.
        IMqttToken token = mqttClient.connect(opts);
        token.waitForCompletion(15000);
        log.info("MQTT connect() returned");
    }

    private void safeReconnect() {
        try {
            if (mqttClient == null || !mqttClient.isConnected()) {
                log.info("MQTT reconnecting...");
                connect();
            }
        } catch (Exception e) {
            log.warn("MQTT reconnect failed: {} (cause: {})", e.getMessage(),
                    e.getCause() != null ? e.getCause().toString() : "none", e);
        }
    }

    private SSLOptions buildSslOptions() throws Exception {
        // Load CA bundle (root + intermediate) for server cert verification
        CertificateFactory cf = CertificateFactory.getInstance("X.509");
        KeyStore trustStore = KeyStore.getInstance(KeyStore.getDefaultType());
        trustStore.load(null, null);
        byte[] caBundleBytes = Files.readAllBytes(Path.of(props.mqtt().caBundlePath()));
        // Parse all certs in the bundle
        var certs = cf.generateCertificates(new java.io.ByteArrayInputStream(caBundleBytes));
        int i = 0;
        for (var cert : certs) {
            trustStore.setCertificateEntry("ca-" + i, (X509Certificate) cert);
            i++;
        }

        TrustManagerFactory tmf = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
        tmf.init(trustStore);

        // Load backend client cert + key into a KeyStore (PKCS12 from PEM)
        // For simplicity in dev, we load PEM files. In prod, use PKCS12/HSM.
        KeyStore keyStore = PemToKeyStore.convert(
                props.mqtt().backendCertPath(),
                props.mqtt().backendKeyPath()
        );

        KeyManagerFactory kmf = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
        kmf.init(keyStore, new char[0]);

        SSLContext sslContext = SSLContext.getInstance("TLSv1.3");
        sslContext.init(kmf.getKeyManagers(), tmf.getTrustManagers(), null);
        return new SSLOptions(sslContext);
    }

    private record SSLOptions(SSLContext sslContext) {}

    // =========================================================================
    // MqttCallbackExtended
    // =========================================================================

    /**
     * Subscribe to every topic we care about.
     *
     * Called from connectComplete() so subscriptions are always re-established
     * in lockstep with the connection lifecycle.
     *
     * NOTE: this used to live inline in connect() AND in connectComplete() behind
     * an `if (reconnect)` guard. That guard could never be true — the client is
     * configured with setAutomaticReconnect(false) and reconnects are driven
     * manually, so Paho always reports reconnect=false — meaning one of the two
     * copies was dead code. Keeping a single path here removes the whole class of
     * "connected but silently subscribed to nothing" bug: with cleanSession(true)
     * no subscription survives a reconnect on its own.
     */
    private void subscribeAll() throws MqttException {
        // Shared subscription — V3-ARCHITECTURE §7.2
        // One subscription per direction: MQTT has no regex topic filters, so the old
        // `.../+/(telemetry|status|...)` filter matched nothing and was ACL-denied.
        for (String direction : DEVICE_PUBLISH_DIRECTIONS) {
            String sharedTopic = "$share/" + props.mqtt().sharedSubscriptionGroup() +
                    "/she/+/+/+/+/" + direction;
            mqttClient.subscribe(sharedTopic, 1).waitForCompletion();
            log.info("MQTT subscribed to: {}", sharedTopic);
        }

        // Also subscribe to `config` NON-shared (full self-description on connect —
        // don't miss it during an instance restart).
        String configTopic = "she/+/+/+/+/config";
        mqttClient.subscribe(configTopic, 1).waitForCompletion();
        log.info("MQTT subscribed to: {}", configTopic);
    }

    @Override
    public void connectComplete(boolean reconnect, String serverURI) {
        log.info("MQTT connected to {} (reconnect={})", serverURI, reconnect);
        try {
            subscribeAll();
        } catch (Exception e) {
            // Do NOT swallow this: a failure here means the backend looks healthy
            // but receives nothing, which is indistinguishable from a dead device.
            log.error("MQTT subscribe failed — backend will receive NOTHING until " +
                      "reconnected. Verify with: emqx ctl clients list | grep she-backend", e);
        }
    }

    @Override
    public void connectionLost(Throwable cause) {
        log.warn("MQTT connection lost: {}", cause.getMessage());
        reconnectExecutor.schedule(this::safeReconnect, 5, TimeUnit.SECONDS);
    }

    @Override
    public void messageArrived(String topic, MqttMessage message) {
        try {
            String payload = new String(message.getPayload());
            log.debug("MQTT msg: topic={} payloadLen={}", topic, payload.length());

            // Parse topic: she/{tenant}/{home}/{room}/{mac}/{direction}[/{sub}]
            String[] parts = topic.split("/");
            if (parts.length < 6 || !"she".equals(parts[0])) {
                log.warn("Ignoring malformed topic: {}", topic);
                return;
            }
            String mac = parts[4];
            // Reconstruct full direction (handles multi-segment like "params/local", "ota/status")
            String direction = parts[5];
            if (parts.length > 6) direction += "/" + parts[6];

            processMessageWithRls(direction, mac, payload, topic);
        } catch (Exception e) {
            log.error("Error processing MQTT message on topic {}: {}", topic, e.getMessage(), e);
        }
    }

    /**
     * Dispatch one device message inside a transaction whose RLS context is
     * "platform admin" — device traffic is not tied to a tenant, and resolving
     * the device already requires reading across tenants.
     *
     * <p>Note: deliberately NOT annotated {@code @Transactional}. This method is
     * called from {@code messageArrived} in the same class, so the annotation would
     * be silently ignored (self-invocation bypasses the Spring proxy) and the
     * {@code SET LOCAL} would be discarded. {@link #txTemplate} opens the
     * transaction explicitly instead.</p>
     */
    public void processMessageWithRls(String direction, String mac, String payload, String topic) throws Exception {
        txTemplate.execute(status -> {
            if (jdbcTemplate != null) {
                jdbcTemplate.execute("SET LOCAL app.is_platform_admin = 'true'");
            }
            // Dispatch by direction
            try {
                switch (direction) {
                    case "config"           -> catalogIngest.handleConfigMessage(mac, payload);
                    case "params/local"     -> catalogIngest.handleParamsLocal(mac, payload);
                    case "telemetry"        -> monitoringIngest.handleTelemetry(mac, payload);
                    case "status"           -> monitoringIngest.handleStatus(mac, payload);
                    // Device-local store reports → device_local_store mirror.
                    // R5 (cloud sync on reconnect): anything created/changed on the
                    // LAN while offline converges here the moment the link returns.
                    case "schedules"        -> localMirrorIngest.handleLocalStore(mac, "schedules", payload);
                    case "scenes"           -> localMirrorIngest.handleLocalStore(mac, "scenes", payload);
                    case "rules"            -> localMirrorIngest.handleLocalStore(mac, "rules", payload);
                    // P2-6 local status: board self-assessment → node_local_status.
                    case "local-status"      -> localMirrorIngest.handleLocalStatus(mac, payload);
                    case "energy"           -> monitoringIngest.handleEnergy(mac, payload);
                    case "ota/status"       -> otaIngest.handleOtaStatus(mac, payload);
                    case "ota/progress"     -> otaIngest.handleOtaProgress(mac, payload);
                    default -> log.warn("Unknown direction '{}' on topic {}", direction, topic);
                }
            } catch (Exception e) {
                // Roll the transaction back and surface the cause to the caller's
                // existing catch block.
                throw new IllegalStateException(e);
            }
            return null;
        });
    }

    @Override
    public void deliveryComplete(IMqttDeliveryToken token) {
        // No-op — we're a subscriber, not a publisher (MqttPublishService handles publishes)
    }
}
