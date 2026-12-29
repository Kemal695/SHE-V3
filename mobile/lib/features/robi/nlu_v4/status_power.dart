/// Resolves a device's `Power` state for the spoken status report.
///
/// Capture #25 / #26 — the customer's hardware rule: "to get my light status
/// must take the status from the feedback circuit, not from relay state like
/// socket devices."
///
/// The SHE-R24 firmware has two physically different kinds of `Power`:
///
/// * **Lights** (`Light 1`..`Light 16`, channels 0-7 and 16-23) have an AC
///   feedback circuit. `input_monitor.c` (`sync_light_param`) reads the sensed
///   load every second and publishes `params/local`; the backend's
///   `handleParamsLocal` records that as `reported_value` ("source of truth,
///   from the feedback circuit"). A command writes `last_value` (the desired
///   relay state) immediately, BEFORE the lamp has actually energised — so
///   preferring `last_value` for a light claims ON even when the feedback
///   circuit sees OFF (a blown bulb, a live wall switch, a relay fault).
///   Lights therefore read `reported_value` first, falling back to `last_value`
///   only when the board has not reported yet.
///
/// * **Sockets** (`Socket 1`..`Socket 8`, channels 8-15) have NO feedback line
///   (`input_monitor_ac_channel` returns false for them). Their `Power` is just
///   the relay commanded state, and `writeParamsInternal` writes ONLY
///   `last_value` on a command while the board's `params/local` echo can lag
///   ~30 s. Capture #17 fixed the status report by preferring `last_value` for
///   these — that relay-state contract is preserved here.
///
/// Classification uses the hardware `deviceName` (e.g. `Light 1`), never the
/// user's `displayName`, so a rename like `Light 1` -> `bedroom light` or
/// `Socket 1` -> `Tv soket` cannot change the source of truth.
library;

/// Returns the on/off state for a device's `Power` param, or null when neither
/// reading carries a value.
bool? statusPowerState({
  required String deviceName,
  Object? lastValue,
  Object? reportedValue,
}) {
  bool? stateOf(Object? v) {
    if (v is bool) return v;
    if (v is num) return v != 0;
    if (v is String) {
      final s = v.toLowerCase();
      return s == 'true' || s == '1';
    }
    return null;
  }

  final isLight = deviceName.trim().toLowerCase().startsWith('light');
  return isLight
      ? (stateOf(reportedValue) ?? stateOf(lastValue))
      : (stateOf(lastValue) ?? stateOf(reportedValue));
}
