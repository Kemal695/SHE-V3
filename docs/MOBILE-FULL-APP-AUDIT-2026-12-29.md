# SHE Mobile — Full-App Line-Level Audit (2026-12-29)

Extends the external `Mobile-App-Audit-v1` kit (which only had the Devices tab
architecture + 9 local-first modules) to the **whole app repository**, which the
kit's Section 8 listed as unavailable in its sandbox. Audited: auth flow, token
storage, session scoping, payments, provisioning, OTA, core network, offline
snapshots, routing, and the remaining screens.

**Method:** every line of the named files was read, cross-checked against the
backend contract (`PaymentService.java`, `PlanPublishService.java`,
`RegisterRequest.java`), and each candidate defect verified against its call
sites before being acted on. Findings below are split into **fixed** (real,
confirmed defects with a merged patch) and **recommendations** (lower-risk or
intentional-by-design, not changed).

## 1. Fixed defects (PR #143)

### Critical

| ID | File:line | Defect | Fix |
|---|---|---|---|
| A1 | `features/payments/payment_screen.dart:105` | `_checkPayment` read `res['status']`, but backend `VerifyPaymentResponse` (`PaymentService.java:873`) serialises `chapa_status` / `payment_status` — **no `status` key**. A successful payment activated the subscription server-side, but the app never invalidated `entitlementsProvider` / `currentSubscriptionProvider` / `quotaProvider` and never navigated; it showed an empty "Chapa says: " snackbar. | Read `chapa_status` (fallback `payment_status`), so the success branch actually fires. |

### High

| ID | File:line | Defect | Fix |
|---|---|---|---|
| A2 | `features/payments/payment_screen.dart:174`, `:395` | `initiatePayment` was called without `idempotencyKey` even though `PaymentService.initiatePayment` accepts one; the backend minted a fresh `UUID.randomUUID()` per request, so every Retry tap could create a **duplicate Chapa transaction / double charge**. `_initiatePayment` also had no `_isLoading` guard and no `mounted` check after `await`. | Stable `_idempotencyKey` per screen instance, single-flight `_isLoading` guard, `mounted` checks, Retry disabled while loading. |
| A3 | `core/network/dio_client.dart:129` | `response.data['data']` sat **outside** the `try/catch` in `refreshAccessTokenDetailed`; a 2xx with a non-Map body threw `TypeError` that escaped `JwtInterceptor.onError`, so `handler.next(err)` was never reached and the original request hung forever. Also `accessTokenProvider` was updated before `saveRefreshToken`, so a save failure consumed the single-use rotating refresh token without persisting it. | Safe `body is Map` cast; persist the rotating refresh token **before** publishing the new access token. |
| A4 | `core/network/ws_client.dart:237`, `:370` | `_channel!.stream.listen(...)` return value discarded → subscription never cancelled in `_reconnectWithNewToken` / `dispose` (leaked callbacks). `_onError` / `_onDone` set `_connected = false` with no generation check, so a stale socket closing after a reconnect marked the healthy new socket offline permanently. `_connected` setter wrote `wsConnectedProvider` after dispose. | Store and cancel `_subscription`; generation guards on `_onError` / `_onDone` and `_connected` setter; close only the superseded generation's channel. |

### Medium

| ID | File:line | Defect | Fix |
|---|---|---|---|
| A5 | `core/offline/device_snapshot.dart:34`, `:57`, `:94` | All three `Hive.box` calls lacked `isBoxOpen` (the same F7 defect already patched in `scene_snapshot.dart`); a read before `main()` opened `she_cache` threw `HiveError`. | Guard all three with `Hive.isBoxOpen`. |
| A6 | `features/auth/splash_screen.dart:70`, `:146` | No `_navigated` latch: a tap and the 2.1 s auto-advance timer could both call `_goNext()` → two `context.go` calls in one frame (router shell crash). | `_navigated` latch + cancel `_advance`. |
| A7 | `features/provisioning/provisioning_screen.dart:957`, `:1001` | `_startProvisioning` awaited `readEntitlementsOrNull` before any busy flag was set, so rapid double taps launched concurrent BLE provisioning flows (duplicate credential writes + claim); `_runProvisioning` called `setState` at entry without a `mounted` check. | `_startingProvisioning` single-flight latch, `mounted` checks, Provision/Back buttons gated. |
| A8 | `core/network/dio_client.dart:297` | On a revoked refresh token, `SecureStorage.clearAll()` wiped only the two token keys, leaving per-node control PoPs (`node_pop_*`) behind for the next account. | Also call `SecureStorage.clearSession()`. |

## 2. Verified clean / by design

- **Recorder icon on onboarding/login/register/splash:** none of those screens contain a mic widget. The floating `VoiceDockHost` is gated by `VoiceEntryPolicy.recorderAllowed` (`features/robi/recorder/voice_entry_policy.dart:28`) via `appRouterProvider` (PR #138), so the mic icon is hidden on all pre-auth routes.
- **Auth session scoping:** `AuthService.logout` reads the refresh token before `sessionCleanup`, wipes Hive caches, invalidates `entitlementsProvider`, `quotaProvider`, `commandQueueProvider`, `wsClientProvider`, and bumps `sessionEpochProvider`. `_saveTokens` bumps the epoch before saving. No static cross-user cache remains (the kit's F4 defect does not exist here).
- **`app_router.dart` redirect guard:** no redirect loop; covers all non-public routes; `skipLoadingOnReload: true` in `devices_screen.dart` means no screen blanks during a refresh (the kit's F1 root cause is already mitigated).
- **`plan_card_v2.dart` / `subscription_provider.dart`:** server-driven pricing; backend emits `monthly`/`annual` as `BigDecimal` (JSON numbers), so the string-price edge is theoretical.
- **`ota_update_screen.dart`:** `_acting` guard + `SHEButton(loading:)` block double-submit; `_poll?.cancel()` in `dispose`.
- **`qr_scan_screen.dart`:** bounded retries, `_handled` latch, `mounted` checks, full disposal.

## 3. Recommendations

### Closed (PR #144)
- `features/auth/register_screen.dart:79` — error classification now uses `apiErrorCode(e) == 'CONFLICT_EMAIL_TAKEN'` + `DioExceptionType.connectionError` instead of `e.toString().contains('409')`, which misclassified every other 409 (MFA state, provider email) as "email taken".
- `features/auth/mfa_enroll_screen.dart:97` — `_confirm` now validates `^\d{6}$` (paste of non-numeric text was posted to the server).
- `features/payments/plan_picker_screen.dart:151` — removed the arithmetically wrong "twelve months for the price of ten" (~16.7%) clause; kept "30% cheaper than paying monthly", which matches the published plan prices (`plan_versions`: 3360 vs 400×12=4800, etc.).
- `features/ota/ota_update_screen.dart:181` — `_load` is now single-flight (`_loadingBatches`) so the 5 s poll cannot overlap a manual `_act()` load and race on `_batches`/`_approvals`.
- `routing/app_router.dart:80` — `ref.onDispose(router.dispose)` releases the router at each session epoch instead of leaking one per login.

### Left by design / backend-coupled
- `core/utils/validators.dart:41` — `[^A-Za-z0-9]` accepts whitespace as a "special" password character; **backend `RegisterRequest.java:23` uses the same regex**, so tightening only the client would reject passwords the server accepts. Change both together if desired.
- `core/storage/secure_storage.dart:65` — "remember me" password survives logout by design (documented: "Survives logout — that is the point of remember me"). If a shared-device threat model is required, clear `_savedEmailKey`/`_savedPasswordKey` on explicit logout.
- `core/network/active_home.dart:99` — returning the cached home on a probe error is the deliberate offline path (header lines 22–28): falling through would sequentially probe all 32 homes on a flaky network. Left unchanged.

## 4. Verification

- Analyzer clean on all changed files (`TOTAL_ERRORS=0`).
- 39 pure-Dart harness test files pass.
- CI full suite (9 checks) green.

## 5. Devices tab — residual blink / disappearing-page fixes (PR #145)

Customer report after capture #27: *"24 online · 0 offline blinking, the page
making up and down during controlling my device, sometimes the page disappears
completely during turning on/off faster."*

Root causes (all in `features/devices/devices_screen.dart`):

1. **Subtitle blink + page jump (up/down).** The header counts used
   `devicesAsync.maybeWhen(data: …, orElse: () => null)`. `maybeWhen` defaults
   `skipLoadingOnReload` to **false**, and every toggle invalidates
   `homeNodesProvider` — which `_homeDevicesFlatProvider` watches — so the flat
   provider enters `isReloading`, `data:` stops firing and `orElse` returns
   null. `SHEAppBar` omits the subtitle row when null, shrinking the app bar by
   one line and shifting the whole page up, then down again when data arrived.
   **Fix:** the subtitle is computed from `devicesAsync.valueOrNull` (keeps the
   last good counts through reload / refresh / error) and never returns null
   (`''` reserves the row height on first load).
2. **Whole page replaced on a failed reload.** `devicesAsync.when(...)` had
   `skipLoadingOnReload: true` but **`skipError` defaulted to false**, so a
   transient refetch failure (fast toggling fires several) replaced the entire
   list with the full-screen "Cannot reach SHE cloud" page even though the
   previous rows were still valid. **Fix:** `skipError: true` — the error
   branch is only reached when there is no previous data.
3. **Empty result on a failed device fetch.** In `_homeDevicesFlatProvider`,
   when `listDevices` threw for every node the provider returned `[]`, which
   replaced the grid with "No devices found" (and the snapshot write was
   skipped). **Fix:** track `anyNodeFailed`; fall back to the last good snapshot
   when the result is empty and a fetch failed (offline or not); don't overwrite
   the snapshot with a partial list.
4. **Double refetch per tap.** `_toggle` invalidated both
   `_homeDevicesFlatProvider` and `homeNodesProvider`; the flat provider already
   watches the node list, so each tap started two full refetches (→ rate-limiter
   pressure under fast toggling). **Fix:** invalidate `homeNodesProvider` only
   (the flat provider reloads via its watch) plus the per-device params
   provider.
