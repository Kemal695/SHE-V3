package et.she.v3.mqtt;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import et.she.v3.entity.Node;
import et.she.v3.entity.NodeDevice;
import et.she.v3.entity.NodeParam;
import et.she.v3.repository.NodeDeviceRepository;
import et.she.v3.repository.NodeParamRepository;
import et.she.v3.repository.NodeRepository;
import et.she.v3.service.AutomationService;
import et.she.v3.websocket.WsEventBus;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

import java.time.Instant;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * MQTT ingest for the node CATALOG aggregate: `config` (full device
 * self-description on connect) and `params/local` (live param values).
 *
 * <p>QUA-13 — split out of MqttSubscriberService (16 constructor deps) along
 * its natural seams; the handlers moved verbatim. Writes join the RLS
 * transaction opened by {@code MqttSubscriberService.processMessageWithRls},
 * so the platform-admin GUC is already set for this connection.</p>
 */
@Service
public class MqttCatalogIngestService {

    private static final Logger log = LoggerFactory.getLogger(MqttCatalogIngestService.class);

    private final ObjectMapper objectMapper;
    private final NodeRepository nodeRepository;
    private final NodeDeviceRepository nodeDeviceRepository;
    private final NodeParamRepository nodeParamRepository;
    private final AutomationService automationService;
    private final WsEventBus wsEventBus;

    public MqttCatalogIngestService(ObjectMapper objectMapper,
                                    NodeRepository nodeRepository,
                                    NodeDeviceRepository nodeDeviceRepository,
                                    NodeParamRepository nodeParamRepository,
                                    AutomationService automationService,
                                    WsEventBus wsEventBus) {
        this.objectMapper = objectMapper;
        this.nodeRepository = nodeRepository;
        this.nodeDeviceRepository = nodeDeviceRepository;
        this.nodeParamRepository = nodeParamRepository;
        this.automationService = automationService;
        this.wsEventBus = wsEventBus;
    }

    // Last value REPORTED BY THE DEVICE for a (nodeId|deviceId|paramName). Used to make NODE_STATE
    // automations edge-triggered.
    //
    // Why not node_params.last_value? Because writeParams() writes the same column. If a user turns
    // Relay 1 off from the app, last_value is set to false immediately; when the device echoes false
    // back there is no apparent transition and the automation never fires — which is wrong (the
    // relay genuinely changed state). Tracking what the DEVICE last told us avoids that: the previous
    // reported value is still true, the echo is false => transition => fire. It also stops the
    // re-fire storm (devices report state every ~20-60 s).
    //
    // In-memory: on restart the first report for a param seeds the map and does NOT fire (we don't
    // know the prior state, so firing would be a guess. Safer to skip one cycle.
    //
    // QUA-15 (pr62, carried over when this handler moved from
    // MqttSubscriberService) — BOUNDED: keys are (node|device|param) and
    // nothing ever removed them, so every deleted/re-provisioned node leaked
    // its entries for the life of the JVM. Hard cap: a fleet of ~10k nodes ×
    // ~10 params sits two orders of magnitude below it. On overflow the map is
    // cleared wholesale — exactly restart semantics (each param re-seeds, one
    // edge-trigger cycle is skipped), which is the documented cost, not a
    // corruption.
    private static final int MAX_REPORTED_VALUES = 100_000;

    private final Map<String, Object> lastReportedValues =
            new java.util.concurrent.ConcurrentHashMap<>();

    /**
     * config — device publishes full self-description on connect.
     * Upsert nodes + node_devices + node_params from RainMaker hierarchy.
     */
    public void handleConfigMessage(String mac, String payload) throws Exception {
        JsonNode root = objectMapper.readTree(payload);
        String nodeId = root.path("node_id").asText();
        String sku = root.path("model").asText();
        String firmwareVersion = root.path("firmware").path("version").asText();
        String hwRev = root.path("hw_rev").asText();

        // Find node by normalized_mac
        var nodeOpt = nodeRepository.findByNormalizedMac(mac);
        if (nodeOpt.isEmpty()) {
            log.warn("Config from unknown MAC {} — ignoring (not registered in device_certs)", mac);
            return;
        }
        Node node = nodeOpt.get();

        // Update sku + firmware_version + hardware_revision
        //
        // sku was previously parsed and then discarded, so a node kept whatever the
        // claim wrote at provisioning time. When the relay driver fell back to direct
        // GPIO the device became a 4-relay SHE-R4 while the cloud still advertised
        // SHE-R8 — the app showed a model that did not match the hardware.
        if (!sku.isEmpty()) {
            node.setSku(sku);
        }
        node.setFirmwareVersion(firmwareVersion);
        node.setHardwareRevision(hwRev);
        node.setOnline(true);
        node.setLastSeenAt(Instant.now());
        nodeRepository.save(node);

        // Upsert node_devices + node_params from the "devices" array
        JsonNode devicesNode = root.path("devices");
        for (JsonNode devNode : devicesNode) {
            String deviceName = devNode.path("name").asText();
            String deviceType = devNode.path("type").asText();

            NodeDevice device = nodeDeviceRepository.findByNodeAndName(node.getId(), deviceName)
                    .orElseGet(() -> {
                        NodeDevice d = new NodeDevice();
                        d.setTenantId(node.getTenantId());
                        d.setNodeId(node.getId());
                        d.setDeviceName(deviceName);
                        return d;
                    });
            device.setDeviceType(deviceType);
            if (devNode.has("attributes")) {
                device.setAttributes(objectMapper.convertValue(devNode.path("attributes"), Map.class));
            }
            if (devNode.has("channel")) {
                device.setChannelIndex((short) devNode.path("channel").asInt());
            }
            nodeDeviceRepository.save(device);

            // Upsert params
            JsonNode paramsNode = devNode.path("params");
            for (JsonNode paramNode : paramsNode) {
                String paramName = paramNode.path("name").asText();
                String paramType = paramNode.path("type").asText();
                String dataType = paramNode.path("data_type").asText();

                NodeParam param = nodeParamRepository.findByDeviceAndName(device.getId(), paramName)
                        .orElseGet(() -> {
                            NodeParam p = new NodeParam();
                            p.setTenantId(node.getTenantId());
                            p.setNodeId(node.getId());
                            p.setNodeDeviceId(device.getId());
                            p.setParamName(paramName);
                            p.setParamType(paramType);
                            p.setDataType(dataType);
                            return p;
                        });
                if (paramNode.has("properties")) {
                    param.setProperties(objectMapper.convertValue(paramNode.path("properties"), List.class));
                }
                if (paramNode.has("value")) {
                    param.setLastValue(paramNode.path("value"));
                    // V38 — the config value is the DEVICE's own report too.
                    param.setReportedValue(paramNode.path("value"));
                    param.setLastReportedAt(Instant.now());
                }
                // Derive a UI hint when the device doesn't send one. The firmware's
                // config payload has NO ui_hint field, so without this every param is
                // stored NULL and the mobile app renders no control at all — a writable
                // bool shows as plain text instead of a switch, so relays could not be
                // operated from the app despite the backend and firmware both working.
                if (param.getUiHint() == null) {
                    param.setUiHint(defaultUiHint(dataType, param.getProperties()));
                }
                nodeParamRepository.save(param);
            }

            // Params the firmware no longer declares must not linger — see pruneStaleParams.
            pruneStaleParams(device, paramsNode);
        }

        // Upsert services (same table, is_service=true via trigger)
        JsonNode servicesNode = root.path("services");
        for (JsonNode svcNode : servicesNode) {
            String svcName = svcNode.path("name").asText();
            String svcType = svcNode.path("type").asText();

            NodeDevice svc = nodeDeviceRepository.findByNodeAndName(node.getId(), svcName)
                    .orElseGet(() -> {
                        NodeDevice d = new NodeDevice();
                        d.setTenantId(node.getTenantId());
                        d.setNodeId(node.getId());
                        d.setDeviceName(svcName);
                        return d;
                    });
            svc.setDeviceType(svcType);
            nodeDeviceRepository.save(svc);

            JsonNode svcParams = svcNode.path("params");
            for (JsonNode paramNode : svcParams) {
                String paramName = paramNode.path("name").asText();
                String paramType = paramNode.path("type").asText();
                String dataType = paramNode.path("data_type").asText();

                NodeParam param = nodeParamRepository.findByDeviceAndName(svc.getId(), paramName)
                        .orElseGet(() -> {
                            NodeParam p = new NodeParam();
                            p.setTenantId(node.getTenantId());
                            p.setNodeId(node.getId());
                            p.setNodeDeviceId(svc.getId());
                            p.setParamName(paramName);
                            p.setParamType(paramType);
                            p.setDataType(dataType);
                            return p;
                        });
                if (paramNode.has("properties")) {
                    param.setProperties(objectMapper.convertValue(paramNode.path("properties"), List.class));
                }
                nodeParamRepository.save(param);
            }

            pruneStaleParams(svc, svcParams);
        }

        // Converge: drop devices the node no longer reports.
        //
        // Everything above only ever inserts or updates, so a device that disappears from
        // the firmware config lingers forever. Concretely: when the relay driver falls back
        // to direct GPIO the profile shrinks from 8 relays to 4, but the cloud kept all 8
        // rows — so the app showed four switches wired to hardware that no longer existed.
        // Reconciling here means the cloud always mirrors the device's real capability.
        Set<String> reportedNames = new HashSet<>();
        devicesNode.forEach(d -> reportedNames.add(d.path("name").asText()));
        servicesNode.forEach(s -> reportedNames.add(s.path("name").asText()));

        for (NodeDevice existing : nodeDeviceRepository.findAllByNodeId(node.getId())) {
            if (reportedNames.contains(existing.getDeviceName())) {
                continue;
            }
            nodeParamRepository.deleteAll(nodeParamRepository.findAllByDeviceId(existing.getId()));
            nodeDeviceRepository.delete(existing);
            log.info("Config converge: removed stale device '{}' from node {}",
                    existing.getDeviceName(), node.getNodeId());
        }

        log.info("Config upserted for node {} (mac={}, {} devices, {} services)",
                node.getNodeId(), mac, devicesNode.size(), servicesNode.size());

        // Push WebSocket node.presence (online)
        wsEventBus.publishNodePresence(node.getTenantId(), node.getHomeId(), node.getId(), true, node.getLastSeenAt());
    }

    /**
     * Delete params a device no longer declares in its config payload.
     *
     * <p>The upsert above only ever inserts or updates, so a param that disappears from
     * the firmware profile stays in the cloud forever. Real case: an earlier dimmer
     * profile declared {@code Brightness} on {@code Relay 1}; the switch profile dropped
     * it, but the stale row survived and the app rendered a slider on a plain relay.
     * Devices are already reconciled by the converge pass below — params need the same.
     */
    private void pruneStaleParams(NodeDevice device, JsonNode reportedParams) {
        Set<String> reported = new HashSet<>();
        reportedParams.forEach(p -> reported.add(p.path("name").asText()));

        for (NodeParam existing : nodeParamRepository.findAllByDeviceId(device.getId())) {
            if (reported.contains(existing.getParamName())) {
                continue;
            }
            nodeParamRepository.delete(existing);
            log.info("Config converge: removed stale param '{}.{}' from node {}",
                    device.getDeviceName(), existing.getParamName(), device.getNodeId());
        }
    }

    /**
     * params/local — device reports current param values (every 5s).
     * Update node_params.last_value + push WebSocket node.state.
     */
    public void handleParamsLocal(String mac, String payload) throws Exception {
        JsonNode root = objectMapper.readTree(payload);
        var nodeOpt = nodeRepository.findByNormalizedMac(mac);
        if (nodeOpt.isEmpty()) {
            log.warn("params/local from unknown MAC {}", mac);
            return;
        }
        Node node = nodeOpt.get();

        // Mark online + last_seen
        nodeRepository.updatePresence(node.getId(), true, Instant.now());

        // Iterate devices in payload
        root.properties().forEach(entry -> {
            String deviceName = entry.getKey();
            JsonNode deviceParams = entry.getValue();
            nodeDeviceRepository.findByNodeAndName(node.getId(), deviceName).ifPresent(device -> {
                deviceParams.properties().forEach(paramEntry -> {
                    String paramName = paramEntry.getKey();
                    JsonNode valueNode = paramEntry.getValue();
                      nodeParamRepository.findByDeviceAndName(device.getId(), paramName).ifPresent(param -> {
                          // Update last_value (JSONB cache)
                          Object value = objectMapper.convertValue(valueNode, Object.class);
                          nodeParamRepository.updateLastValue(param.getId(), value, Instant.now());
                          // V38 — also record what the DEVICE reported. last_value is
                          // also written by our own commands, so the mobile switch reads
                          // reported_value as the source of truth (ON only when the
                          // board says so).
                          nodeParamRepository.updateReportedValue(param.getId(), value, Instant.now());

                          // Transition baseline from what the DEVICE previously reported (not from
                          // last_value, which our own writes also set.

                          String stateKey = node.getId() + "|" + device.getId() + "|" + paramName;
                          boolean seenBefore = lastReportedValues.containsKey(stateKey);
                          Object previousValue = lastReportedValues.get(stateKey);
                          if (lastReportedValues.size() >= MAX_REPORTED_VALUES) {
                              // QUA-15 — wholesale reset at the cap; see field comment.
                              lastReportedValues.clear();
                          }
                          lastReportedValues.put(stateKey, value);

                          // Push WebSocket node.state
                          wsEventBus.publishNodeState(node.getTenantId(), node.getHomeId(), node.getId(),
                                  device.getId(), deviceName, paramName, valueNode);

                          // NODE_STATE automations — a change on THIS device may trigger an action on
                          // another device (e.g. Relay 1 ON -> Relay 3 ON).
                          //
                          // Runs inside the RLS transaction opened by processMessageWithRls(), so the
                          // platform-admin GUC is already set for this connection.
                          //
                          // Wrapped defensively: device ingestion must never fail or roll back because
                          // an automation misbehaved. evaluateNodeState() already catches per-action
                          // errors; this guards the evaluation itself (DB reads, comparator bugs).
                          try {
                              // Skip the very first report for a param: with no known previous
                              // value, "changed" would be a guess. Seed on first sight, fire after.
                              if (seenBefore && !java.util.Objects.equals(previousValue, value)) {
                                  automationService.evaluateNodeState(node.getId(), device.getId(),
                                          paramName, previousValue, value);
                              }
                          } catch (Exception e) {
                              log.warn("NODE_STATE evaluation failed for node {} param {} ({}): {}",
                                      node.getNodeId(), paramName, deviceName, e.getMessage());
                          }
                      });
                });
            });
        });
    }

    /**
     * Fallback UI hint for params whose device config carries none.
     *
     * The firmware's config payload has no ui_hint field, so every param used to be
     * stored NULL. The mobile app only renders a control when the hint is known
     * (`bool` + `toggle` → Switch), so writable params appeared as inert text and
     * relays could not be operated from the app — even though the whole backend and
     * firmware chain worked.
     */
    private static String defaultUiHint(String dataType, List<String> properties) {
        final boolean writable = properties != null && properties.contains("write");
        if ("bool".equals(dataType)) {
            return writable ? "toggle" : "read_only";
        }
        if (("int".equals(dataType) || "float".equals(dataType)) && writable) {
            return "slider";
        }
        return "read_only";
    }
}
