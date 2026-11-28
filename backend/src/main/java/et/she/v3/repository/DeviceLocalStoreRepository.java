package et.she.v3.repository;

import et.she.v3.entity.DeviceLocalStore;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.repository.query.Param;

import java.util.List;
import java.util.Optional;
import java.util.UUID;

public interface DeviceLocalStoreRepository extends JpaRepository<DeviceLocalStore, UUID> {

    /** All mirrored stores for one node (schedules + scenes + rules). */
    List<DeviceLocalStore> findAllByNodeId(@Param("nodeId") UUID nodeId);

    /** Upsert lookup: one row per (node, kind). */
    Optional<DeviceLocalStore> findByNodeIdAndKind(@Param("nodeId") UUID nodeId,
                                                   @Param("kind") String kind);
}
