package et.she.v3.tenant;

import et.she.v3.entity.FeatureFlag;
import et.she.v3.errors.SheException;
import et.she.v3.repository.FeatureFlagRepository;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import java.util.Map;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * QUA-12/QUA-13 — the flag upsert moved out of AdminFeatureFlagController into
 * FeatureFlagService; its rules (create-on-first-toggle, PATCH semantics,
 * 0-100 rollout validation, updated_by stamp) are pinned here.
 */
class FeatureFlagServiceTest {

    private FeatureFlagRepository repository;
    private FeatureFlagService service;

    private static final UUID TENANT_ID = UUID.fromString("44444444-4444-4444-4444-444444444444");
    private static final UUID ADMIN_ID  = UUID.fromString("33333333-3333-3333-3333-333333333333");

    @BeforeEach
    void setUp() {
        repository = mock(FeatureFlagRepository.class);
        service = new FeatureFlagService(repository);
    }

    @Test
    @DisplayName("First toggle of an unknown key CREATES the flag for the tenant")
    void unknownKeyIsCreated() {
        when(repository.findByTenantAndKey(TENANT_ID, "voice_enabled")).thenReturn(Optional.empty());
        when(repository.save(any(FeatureFlag.class))).thenAnswer(inv -> inv.getArgument(0));

        FeatureFlag saved = service.updateFlag(TENANT_ID, "voice_enabled",
                true, null, null, ADMIN_ID);

        assertEquals("voice_enabled", saved.getFlagKey());
        assertEquals(TENANT_ID, saved.getTenantId());
        assertEquals(true, saved.isEnabled());
        assertEquals(ADMIN_ID, saved.getUpdatedByUserId());
        verify(repository).save(any(FeatureFlag.class));
    }

    @Test
    @DisplayName("PATCH semantics: only the fields present in the request are applied")
    void partialUpdate() {
        FeatureFlag existing = new FeatureFlag();
        existing.setTenantId(TENANT_ID);
        existing.setFlagKey("voice_enabled");
        existing.setEnabled(true);
        existing.setRolloutPercent((short) 25);
        when(repository.findByTenantAndKey(TENANT_ID, "voice_enabled")).thenReturn(Optional.of(existing));
        when(repository.save(any(FeatureFlag.class))).thenAnswer(inv -> inv.getArgument(0));

        FeatureFlag saved = service.updateFlag(TENANT_ID, "voice_enabled",
                null, (short) 75, Map.of("locale", "am"), ADMIN_ID);

        assertEquals(true, saved.isEnabled());            // untouched
        assertEquals((short) 75, saved.getRolloutPercent());
        assertEquals(Map.of("locale", "am"), saved.getConfig());
        assertEquals(ADMIN_ID, saved.getUpdatedByUserId());
    }

    @Test
    @DisplayName("rollout_percent outside 0-100 → 422 VALIDATION_FAILED, nothing saved")
    void rolloutRangeValidated() {
        when(repository.findByTenantAndKey(TENANT_ID, "bad")).thenReturn(Optional.empty());

        SheException ex = assertThrows(SheException.class, () ->
                service.updateFlag(TENANT_ID, "bad", null, (short) 150, null, ADMIN_ID));

        assertEquals("VALIDATION_FAILED", ex.getCode());
        assertEquals(422, ex.getHttpStatus());
        verify(repository, org.mockito.Mockito.never()).save(any());
    }

    @Test
    @DisplayName("listForTenant delegates to the tenant-scoped query")
    void listDelegates() {
        when(repository.findAllByTenantId(TENANT_ID)).thenReturn(java.util.List.of());
        service.listForTenant(TENANT_ID);
        verify(repository).findAllByTenantId(eq(TENANT_ID));
    }
}
