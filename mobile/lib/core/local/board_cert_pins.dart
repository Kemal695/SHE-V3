// =============================================================================
// SHE V3 — Board certificate pinning (MOB-02 / decision D2-A)
// =============================================================================
// V3-MOBILE-APP "Local control fallback". The board serves a per-device
// SELF-SIGNED cert, which is why this client cannot do CA validation. Before
// MOB-02 that meant TLS verification was disabled outright
// (`badCertificateCallback = (_, __, ___) => true`), so any host on the LAN
// could impersonate the board and phish the PoP header.
//
// Decision D2-A (docs/DECISIONS-2026-12-03.md): PIN the device cert, with a
// TOFU grandfather. Semantics, in verify order:
//
//   1. Host already pinned  -> accept ONLY if the presented cert hash equals
//      the pin. A mismatch is a hard reject (MITM or a different board behind
//      a reused IP) — the caller treats it like any other connection failure.
//   2. Host unpinned, but the presented cert is already pinned for ANOTHER
//      host -> the same physical board at a new IP (DHCP renew, router swap).
//      Accept and re-key the pin to the new address. This is NOT a new trust
//      decision: the board's key pair was already trusted.
//   3. Host unpinned, cert unknown -> trust-on-first-use: accept and pin.
//      This is the grandfather clause for every board the app already talks
//      to, and the honest TOFU window for a first-ever pairing.
//
// The pin is the SHA-256 over the presented cert's DER bytes (this SDK's
// dart:io X509Certificate exposes no spkiSha256 — see BoardCertPins for why
// the whole-cert hash is the right, safer substitute for a self-signed
// device cert). Pins are stored in the Hive settings box: a fingerprint is
// public metadata, not a credential.
//
// Residual risk (documented, accepted for D2-A scope): badCertificateCallback
// only fires for certs that FAIL chain validation. A chain-validating
// attacker would bypass the pin entirely — on a home LAN that requires a
// trusted CA in the phone's store, which is the FW-08/SEC threat model, not
// this patch's.
// =============================================================================

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

import '../storage/settings_store.dart';

/// Pure pin policy — no I/O, no dart:io certificate objects, fully unit
/// testable. [onBadCertificate] takes the presented cert's hash as a string;
/// [trustAdded] fires with the full pin map whenever a pin is added (for the
/// Hive-backed facade to persist).
class CertPinPolicy {
  CertPinPolicy({
    Map<String, String> pins = const {},
    void Function(Map<String, String> pins)? trustAdded,
  })  : _pins = Map<String, String>.from(pins),
        _trustAdded = trustAdded;

  /// host -> cert hash (the trust table, persisted).
  final Map<String, String> _pins;

  /// host -> cert hash seen in PROBE mode. NOT trust: the discovery sweep
  /// talks to every TLS-speaking host on the subnet (routers, NAS, printers),
  /// and pinning all of them would poison the table — a later DHCP collision
  /// with a pinned printer would hard-reject the real board. A probe hash is
  /// promoted to a pin only when the probe PROVES the host is a SHE board.
  final Map<String, String> _probes = {};

  final void Function(Map<String, String> pins)? _trustAdded;

  Map<String, String> get pins => Map.unmodifiable(_pins);

  /// Verify a presented cert for [host]. Returns true when the connection may
  /// proceed. See the file header for the three-branch semantics.
  ///
  /// [persist] false = discovery-probe mode: an unpinned host is accepted
  /// WITHOUT trusting it (the hash is kept only until [trustProbedHost] or
  /// the next probe overwrites it). Pinned hosts verify strictly either way.
  bool onBadCertificate(String hash, String host, {bool persist = true}) {
    if (hash.isEmpty || host.isEmpty) return false;

    final pinned = _pins[host];
    if (pinned != null) {
      // (1) strict verify — never mutate on verify, even on match.
      return pinned == hash;
    }

    if (!persist) {
      _probes[host] = hash;
      return true;
    }

    // (2) known board at a new address — re-key, no new trust.
    // (3) first-ever sight — TOFU grandfather.
    _pins[host] = hash;
    _trustAdded?.call(pins);
    return true;
  }

  /// Promote a probe-mode hash to a real pin. Call ONLY after the probe has
  /// proven the host is a SHE board (its /she/info returned a node_id).
  /// Returns false when there was nothing to promote (the host was already
  /// pinned — its handshake was a strict verify) or no probe hash is known.
  bool trustProbedHost(String host) {
    final hash = _probes.remove(host);
    if (hash == null) return false;
    if (_pins.containsKey(host)) return _pins[host] == hash;
    _pins[host] = hash;
    _trustAdded?.call(pins);
    return true;
  }

  /// Test/diagnostic hook: forget everything (factory-reset of trust).
  void clear() {
    _pins.clear();
    _probes.clear();
  }
}

/// Hive-backed singleton used by [LocalControlService]. Loads lazily on first
/// handshake (the settings box is opened at app start, before any network
/// client exists) and persists on every trust addition.
class BoardCertPins {
  BoardCertPins._();

  static const String _boxKey = 'board_cert_pins';

  static CertPinPolicy? _policy;

  /// The callback to hand to `HttpClient.badCertificateCallback` for the
  /// POOLED CLIENT (real commands): trust decisions here are persistent.
  ///
  /// Pin = SHA-256 over the presented cert's DER bytes. NOTE: dart:io's
  /// X509Certificate does NOT expose spkiSha256 on this SDK (only der/pem/
  /// sha1), so the pin is the whole-certificate hash — for a self-signed
  /// device cert the whole cert IS the identity, and reissuing a cert for
  /// the same key changes the pin, which is the safe direction (a reissued
  /// board cert re-TOFUs instead of silently trusting a new key).
  static bool onBadCertificate(X509Certificate cert, String host, int port) =>
      instance.onBadCertificate(sha256.convert(cert.der).toString(), host);

  /// Probe-mode callback for the DISCOVERY SWEEP: accepts unpinned hosts
  /// without trusting them (they may be any LAN device with TLS on 443).
  /// After the probe's /she/info proves a node_id, call [trustProbedHost].
  static bool probeOnly(X509Certificate cert, String host, int port) =>
      instance.onBadCertificate(sha256.convert(cert.der).toString(), host,
          persist: false);

  /// Promote the sweep's last probe for [host] to a persisted pin. See
  /// [CertPinPolicy.trustProbedHost].
  static void trustProbedHost(String host) => instance.trustProbedHost(host);

  /// Test seam: replace the live policy (the app never does this).
  @visibleForTesting
  static set policy(CertPinPolicy? p) => _policy = p;

  @visibleForTesting
  static CertPinPolicy get instance => _policy ??= _load();

  static CertPinPolicy _load() {
    final stored =
        (Hive.box(SettingsStore.boxName).get(_boxKey) as Map?)
            ?.cast<String, String>() ??
        <String, String>{};
    return CertPinPolicy(
      pins: stored,
      trustAdded: (pins) => Hive.box(SettingsStore.boxName).put(_boxKey, pins),
    );
  }
}
