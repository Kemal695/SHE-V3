package et.she.v3.dto;

import com.fasterxml.jackson.databind.JsonNode;

/**
 * DTOs for the device-local store mirror endpoints (local-first kit R4/R5).
 * QUA-13 — these replace the hand-assembled Map.of(...) response shapes;
 * wire format unchanged.
 */
public class LocalStoreDtos {

    /** One mirrored store (schedules/scenes/rules) for one node. */
    public record StoreEntry(
            String kind,
            JsonNode payload,
            String reported_at
    ) {}

    /** PUT /api/v3/nodes/{nodeId}/local-store/{kind} acknowledgement. */
    public record StoreAck(
            String kind,
            boolean stored
    ) {}
}
