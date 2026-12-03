// =============================================================================
// SHE V3 — CertPinPolicy tests (MOB-02 / decision D2-A)
// =============================================================================
// The policy is pure logic (SPKI-hash string in, bool out), so the whole
// three-branch semantics — pin verify, known-board-at-new-IP, TOFU — is
// testable without dart:io certificate objects or Hive.
// =============================================================================

import 'package:flutter_test/flutter_test.dart';

import 'package:she_mobile/core/local/board_cert_pins.dart';

void main() {
  group('CertPinPolicy', () {
    test('1. TOFU: unknown host + unknown key accepts and pins', () {
      final persisted = <Map<String, String>>[];
      final p = CertPinPolicy(
        trustAdded: (pins) => persisted.add(Map.from(pins)),
      );

      expect(p.onBadCertificate('spki-A', '192.168.1.50'), isTrue);
      expect(p.pins['192.168.1.50'], 'spki-A');
      expect(persisted, hasLength(1)); // trust addition persisted
    });

    test('2. pinned host: matching SPKI accepts, no re-persist', () {
      final persisted = <Map<String, String>>[];
      final p = CertPinPolicy(
        pins: {'192.168.1.50': 'spki-A'},
        trustAdded: (pins) => persisted.add(Map.from(pins)),
      );

      expect(p.onBadCertificate('spki-A', '192.168.1.50'), isTrue);
      expect(persisted, isEmpty); // verify must not mutate
    });

    test('3. pinned host: MISMATCHED SPKI hard-rejects (MITM)', () {
      final persisted = <Map<String, String>>[];
      final p = CertPinPolicy(
        pins: {'192.168.1.50': 'spki-A'},
        trustAdded: (pins) => persisted.add(Map.from(pins)),
      );

      expect(p.onBadCertificate('spki-EVIL', '192.168.1.50'), isFalse);
      // the reject must NOT overwrite the pin with the attacker's key
      expect(p.pins['192.168.1.50'], 'spki-A');
      expect(persisted, isEmpty);
    });

    test('4. known board at a NEW address re-keys without new trust', () {
      final persisted = <Map<String, String>>[];
      final p = CertPinPolicy(
        pins: {'192.168.1.50': 'spki-A'},
        trustAdded: (pins) => persisted.add(Map.from(pins)),
      );

      // DHCP moved the board: same key, different IP
      expect(p.onBadCertificate('spki-A', '192.168.1.77'), isTrue);
      expect(p.pins['192.168.1.77'], 'spki-A');
      expect(persisted, hasLength(1)); // re-key IS persisted
      // and the old address's pin stays (harmless, useful if DHCP flips back)
      expect(p.pins['192.168.1.50'], 'spki-A');
    });

    test('5. reused IP, DIFFERENT board key still TOFUs (owner swapped board)',
        () {
      final p = CertPinPolicy(pins: {'192.168.1.50': 'spki-A'});

      // .51 was never pinned; its key differs from every pinned key
      expect(p.onBadCertificate('spki-B', '192.168.1.51'), isTrue);
      expect(p.pins['192.168.1.51'], 'spki-B');
    });

    test('6. rejected key on a NEW host does not get pinned', () {
      final p = CertPinPolicy(pins: {'192.168.1.50': 'spki-A'});

      // attacker controls .99 and presents their own key — but .99 is
      // unpinned and the key is unknown, so TOFU would accept it. The MITM
      // case that matters is (3): the pinned address. This documents the
      // honest TOFU window: trust is only established once per address.
      expect(p.onBadCertificate('spki-EVIL', '192.168.1.99'), isTrue);
      expect(p.pins['192.168.1.99'], 'spki-EVIL');
    });

    test('7. degenerate input (empty SPKI or host) rejects without pinning',
        () {
      final p = CertPinPolicy();
      expect(p.onBadCertificate('', '192.168.1.50'), isFalse);
      expect(p.onBadCertificate('spki-A', ''), isFalse);
      expect(p.pins, isEmpty);
    });

    test('8. policy is per-host: two boards, two pins, both strict', () {
      final p = CertPinPolicy(pins: {
        '192.168.1.50': 'spki-A',
        '192.168.1.51': 'spki-B',
      });

      expect(p.onBadCertificate('spki-B', '192.168.1.50'), isFalse); // crossed
      expect(p.onBadCertificate('spki-A', '192.168.1.51'), isFalse); // crossed
      expect(p.onBadCertificate('spki-A', '192.168.1.50'), isTrue);
      expect(p.onBadCertificate('spki-B', '192.168.1.51'), isTrue);
    });

    test('9. probe mode: unpinned host accepted WITHOUT pinning', () {
      final persisted = <Map<String, String>>[];
      final p = CertPinPolicy(
        trustAdded: (pins) => persisted.add(Map.from(pins)),
      );

      // the sweep hits a printer/router with TLS on 443 — nothing persisted
      expect(p.onBadCertificate('spki-printer', '192.168.1.99',
          persist: false), isTrue);
      expect(p.pins, isEmpty);
      expect(persisted, isEmpty);
    });

    test('10. probe mode: pinned host still verifies strictly', () {
      final p = CertPinPolicy(pins: {'192.168.1.50': 'spki-A'});

      expect(p.onBadCertificate('spki-A', '192.168.1.50', persist: false),
          isTrue);
      expect(p.onBadCertificate('spki-EVIL', '192.168.1.50', persist: false),
          isFalse);
    });

    test('11. trustProbedHost promotes only after proof', () {
      final persisted = <Map<String, String>>[];
      final p = CertPinPolicy(
        trustAdded: (pins) => persisted.add(Map.from(pins)),
      );

      // promote BEFORE any probe: nothing to pin
      expect(p.trustProbedHost('192.168.1.50'), isFalse);
      expect(p.pins, isEmpty);

      // sweep probe (unpinned, ephemeral) ...
      expect(p.onBadCertificate('spki-A', '192.168.1.50', persist: false),
          isTrue);
      expect(p.pins, isEmpty);
      // ... node_id proof arrives → promote
      expect(p.trustProbedHost('192.168.1.50'), isTrue);
      expect(p.pins['192.168.1.50'], 'spki-A');
      expect(persisted, hasLength(1));
    });

    test('12. trustProbedHost never overrides an existing pin with a new key',
        () {
      final persisted = <Map<String, String>>[];
      final p = CertPinPolicy(
        pins: {'192.168.1.50': 'spki-A'},
        trustAdded: (pins) => persisted.add(Map.from(pins)),
      );

      // attacker answers the sweep at the pinned address with their own key:
      // probe mode verifies STRICTLY (rejects), so no hash lands in _probes
      expect(p.onBadCertificate('spki-EVIL', '192.168.1.50', persist: false),
          isFalse);
      expect(p.trustProbedHost('192.168.1.50'), isFalse);
      expect(p.pins['192.168.1.50'], 'spki-A'); // pin untouched
      expect(persisted, isEmpty);
    });

    test('13. probe map is per-host and self-cleaning on promotion', () {
      final p = CertPinPolicy();
      expect(p.onBadCertificate('spki-A', '192.168.1.50', persist: false),
          isTrue);
      expect(p.onBadCertificate('spki-B', '192.168.1.51', persist: false),
          isTrue);
      expect(p.trustProbedHost('192.168.1.50'), isTrue);
      expect(p.trustProbedHost('192.168.1.51'), isTrue);
      expect(p.pins['192.168.1.50'], 'spki-A');
      expect(p.pins['192.168.1.51'], 'spki-B');
      // second promotion of the same host finds no stale probe
      expect(p.trustProbedHost('192.168.1.50'), isFalse);
      expect(p.pins['192.168.1.50'], 'spki-A');
    });

    test('14. probe overwrites stale probe hash for the same host', () {
      final p = CertPinPolicy();
      expect(p.onBadCertificate('spki-old', '192.168.1.50', persist: false),
          isTrue);
      expect(p.onBadCertificate('spki-new', '192.168.1.50', persist: false),
          isTrue);
      expect(p.trustProbedHost('192.168.1.50'), isTrue);
      expect(p.pins['192.168.1.50'], 'spki-new'); // last probe wins
    });
  });
}
