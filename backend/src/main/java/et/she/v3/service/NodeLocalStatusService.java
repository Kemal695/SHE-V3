package et.she.v3.service;

import et.she.v3.dto.LocalStatusDtos;
import et.she.v3.entity.DeviceLocalStore;
import et.she.v3.errors.SheException;
import et.she.v3.repository.DeviceCertRepository;
import et.she.v3.repository.DeviceLocalStoreRepository;
import et.she.v3.repository.NodeLocalStatusRepository;
import et.she.v3.repository.NodeRepository;
import et.she.v3.service.NodeService;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.UUID;

/**
 * P2-6 "local status page" read model — one endpoint that answers, for ONE
 * board: is its clock trustworthy, how old is its certificate, when did its
 * offline config last reach the cloud ("backup age"), and how healthy is its
 * storage.
 *
 * <p>The response is a JOIN of three real sources — never an inference
 * (report from node_local_status, cert age from device_certs, mirror/backup
 * age from device_local_store).</p>
 *
 * <p>QUA-13/QUA-12 — this join used to be assembled in
 * {@code NodeLocalStatusController} against four repositories injected into
 * the controller; it moved here so the controller only touches services.</p>
 */
@Service
public class NodeLocalStatusService {

    private final NodeLocalStatusRepository statusRepo;
    private final DeviceLocalStoreRepository storeRepo;
    private final DeviceCertRepository certRepo;
    private final NodeRepository nodeRepo;
    private final NodeService nodeService;

    public NodeLocalStatusService(NodeLocalStatusRepository statusRepo,
                                  DeviceLocalStoreRepository storeRepo,
                                  DeviceCertRepository certRepo,
                                  NodeRepository nodeRepo,
                                  NodeService nodeService) {
        this.statusRepo = statusRepo;
        this.storeRepo = storeRepo;
        this.certRepo = certRepo;
        this.nodeRepo = nodeRepo;
        this.nodeService = nodeService;
    }

    /**
     * Build the full local-status response for one node.
     *
     * <p>V3.4 review H1 — the caller must be a member of the node's home (or a
     * tenant/platform admin); tenant RLS alone gives no customer isolation in
     * the shared B2C tenant.</p>
     *
     * <p>Null report/cert are EXPLICIT nulls (pre-kit firmware / no cert), never
     * fabricated zeros — the console shows "no report yet" instead.</p>
     */
    @Transactional
    public LocalStatusDtos.LocalStatusReport buildReport(UUID nodeId) {
        nodeService.requireNodeAccess(nodeId, "GUEST");   // V3.4 review H1
        var node = nodeRepo.findById(nodeId)
                .orElseThrow(() -> new SheException("NOT_FOUND", "Unknown node", 404));

        // ---- node presence ------------------------------------------------
        var nodeInfo = new LocalStatusDtos.NodeInfo(
                node.isOnline(),
                node.getLastSeenAt() != null ? node.getLastSeenAt().toString() : null,
                node.getFirmwareVersion(),
                node.getSku());

        // ---- device report (board self-assessment) ------------------------
        // Absent row = pre-kit firmware (or never connected since): explicit
        // null, so the console shows "no report yet" instead of fake zeros.
        var report = statusRepo.findByNodeId(nodeId).map(row -> new LocalStatusDtos.ReportEntry(
                row.getPayload(),
                row.getReportedAt().toString()))
                .orElse(null);

        // ---- certificate age ----------------------------------------------
        // Latest row for this node's fingerprint, regardless of status — an
        // EXPIRED or REVOKED cert is exactly what this page must surface, so
        // the "active only" lookup the auth path uses would be wrong here.
        // Null fingerprint (never issued / pre-provisioning) → cert: null.
        LocalStatusDtos.CertInfo certInfo = null;
        if (node.getCertFingerprint() != null) {
            var certOpt = certRepo.findFirstByFingerprintOrderByIssuedAtDesc(node.getCertFingerprint());
            if (certOpt.isPresent()) {
                var c = certOpt.get();
                Instant now = Instant.now();
                certInfo = new LocalStatusDtos.CertInfo(
                        c.getCn(),
                        c.getCertSerial(),
                        c.getStatus(),
                        c.getIssuedAt() != null ? c.getIssuedAt().toString() : null,
                        c.getExpiresAt() != null ? c.getExpiresAt().toString() : null,
                        c.getIssuedAt() != null
                                ? Duration.between(c.getIssuedAt(), now).toDays() : null,
                        c.getExpiresAt() != null
                                ? Duration.between(now, c.getExpiresAt()).toDays() : null);
            }
        }

        // ---- mirror ("backup") ages ---------------------------------------
        // When did each device-local store last reach the cloud? That is the
        // honest "backup age" for a board whose real store lives in NVS.
        List<LocalStatusDtos.MirrorEntry> mirror = new ArrayList<>();
        storeRepo.findAllByNodeId(nodeId).stream()
                .sorted(Comparator.comparing(DeviceLocalStore::getKind))
                .forEach(row -> mirror.add(new LocalStatusDtos.MirrorEntry(
                        row.getKind(),
                        row.getReportedAt().toString(),
                        Math.max(0, Duration.between(row.getReportedAt(), Instant.now()).toSeconds()))));

        return new LocalStatusDtos.LocalStatusReport(nodeInfo, report, certInfo, mirror);
    }
}
