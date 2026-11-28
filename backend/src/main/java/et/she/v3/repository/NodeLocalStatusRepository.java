package et.she.v3.repository;

import et.she.v3.entity.NodeLocalStatus;
import org.springframework.data.jpa.repository.JpaRepository;

import java.util.Optional;
import java.util.UUID;

/**
 * One row per node (UNIQUE node_id) — the latest device self-assessment
 * from the `local-status` MQTT direction (firmware kit P9). Written by the
 * ingestion handler (BACKEND-PATCHES B7), read by NodeLocalStatusController
 * and upserted via findByNodeId + save.
 */
public interface NodeLocalStatusRepository extends JpaRepository<NodeLocalStatus, UUID> {

    Optional<NodeLocalStatus> findByNodeId(UUID nodeId);
}
