// OTA batch validation — the console must offer every SKU present in the fleet.
// The local board reports SHE-R24; the old validator accepted only R4/R8/R16,
// so an operator could never create a batch for the device in front of them.
import { describe, expect, it } from 'vitest';
import { validateBatchInput, type CreateBatchInput } from '@/lib/api/ota';

const base: CreateBatchInput = {
  firmware_version: '3.0.10',
  firmware_url: 'https://192.168.1.21:8443/she-firmware.bin',
  firmware_checksum: '65b7dcbf9f7559990422bc7855a0ce05f4547158f98dce9c61d6c8c0c434b5fb',
  signature_ed25519: 'c2lnbmF0dXJl',
  target_sku: 'SHE-R24',
  rollout_percent: 100,
  auto_approve: false,
};

describe('validateBatchInput target SKU', () => {
  it.each(['SHE-R4', 'SHE-R8', 'SHE-R16', 'SHE-R24'])('accepts %s', (sku) => {
    expect(validateBatchInput({ ...base, target_sku: sku })).toBeNull();
  });

  it('rejects an unrecognised SKU', () => {
    expect(validateBatchInput({ ...base, target_sku: 'SHE-R99' })).toMatch(/SHE-R4/);
  });
});
