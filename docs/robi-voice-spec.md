# Smart Home Ethiopia (S.H.E.) — Robi Voice Assistant

**Document type:** Locked implementation specification for the local coding agent  
**Status:** APPROVED PRODUCT DIRECTION — IMPLEMENTATION MUST BEGIN WITH AUDIT  
**Assistant name:** **Robi (ሮቢ)**  
**Product:** Smart Home Ethiopia (S.H.E.)  
**Primary target:** Android phone; Flutter mobile app  
**Languages:** Amharic (`am-ET`) and English (`en`)  
**Existing platform to preserve:** Flutter app → Spring Boot backend → EMQX MQTT → ESP32 devices  
**Document rule:** This is the single source of truth for the Robi voice-assistant work. Do not silently change locked decisions. If a requirement conflicts with current code or an Android platform restriction, document the conflict and propose the smallest safe adjustment before implementation.

---

## 1. Product vision

Robi is the voice assistant inside Smart Home Ethiopia. It should let an authorized user control their home naturally in Amharic or English without having to navigate into the S.H.E. app for every command.

Primary user scenario: the user is playing a game, reading a PDF, browsing, or watching a video. They say **“Hey Robi”** and then a command. S.H.E. identifies the intended action and device, sends the action through the existing authenticated S.H.E. backend, and reports the verified result without unnecessarily interrupting the current app.

Robi must be tolerant of natural wording, word-order differences, missing filler words, and small speech-to-text errors. It must not guess recklessly, control the wrong device, or treat a low-confidence transcript as authorization.

### Success criteria

1. Users can issue supported commands in Amharic and English.
2. Natural variations of the same command map to the same intent when the device is unambiguous.
3. Voice commands use the existing device-control and authorization pathways.
4. A supported external entry point can start voice input without navigating to the S.H.E. screen.
5. True wake-word activation is investigated and implemented only through a technically and legally supported Android architecture.
6. Security-sensitive actions receive stronger safeguards than ordinary light controls.
7. Failures, ambiguity, offline state, and device confirmation are communicated honestly.

## 2. Locked product decisions

- **Assistant name:** Robi.
- **Amharic display spelling:** ሮቢ.
- **Wake phrase to evaluate:** “Hey Robi”; also test “ሄይ ሮቢ” if the selected wake-word engine supports the relevant acoustic model.
- **Languages:** Amharic and English. Mixed Amharic-English commands are a required test case; support depends on the selected speech recognizer and command parser.
- **Client:** Preserve the existing Flutter application and its state-management/navigation choices unless the audit proves a change is necessary.
- **Backend:** Preserve the existing Spring Boot authentication, authorization, device-control APIs, and command flow.
- **Messaging:** Preserve EMQX/MQTT topics, payload contracts, and ESP32 behavior unless an independently reviewed change is required.
- **No replacement rewrite:** Do not replace the backend, database, MQTT broker, provisioning, device models, or authentication as part of this task.
- **Shared command brain:** App microphone, Quick Settings, notification, and any assistant integration must call the same command interpretation and validation layer.
- **No unsupported promises:** Do not claim always-listening, lock-screen operation, offline Amharic recognition, or cross-app operation works until it is tested on the actual target Android device and documented.

“Robi” is the selected product name. It is not being asserted here as a traditional Amharic word with a particular lexical meaning.

---

## 3. Required audit before coding

Inspect the real repository and report findings before changing files. Do not assume package names, plugin versions, Android SDK versions, backend routes, MQTT topics, or current speech-recognition behavior.

Audit and record:

- Flutter/Dart versions, application structure, routing, state management, localization, and dependency versions.
- Existing voice screen, microphone capture, speech-to-text plugin, command matching logic, and all related tests.
- Android `minSdk`, `targetSdk`, compile SDK, manifest permissions, activity configuration, service declarations, notification behavior, and current background restrictions.
- Actual target phone model and Android version where available. Ask the user to supply device details only if they cannot be discovered from the project or test environment.
- Current S.H.E. login/session/token handling and the established device command endpoint or service.
- Existing room/device naming model and supported actions, including lights, dimming, irrigation, garden lighting, and gate controls where implemented.
- Current device-state feedback mechanism and how command success/failure is confirmed.
- Existing English/Amharic localization and fonts; verify Ethiopic script rendering on relevant screens.
- Whether speech recognition runs on-device, uses Android's speech service, or sends audio to a remote provider; identify network, privacy, and language limitations.

Deliver an audit summary, a file-change plan, and a feature-preservation matrix before broad implementation. Keep unrelated UI redesign and other feature work out of scope.

---

## 4. Target architecture

```text
Voice entry point
  ├─ In-app microphone
  ├─ Quick Settings tile / notification action
  ├─ Optional floating control (only if permitted and user-enabled)
  └─ Wake-word listener (“Hey Robi”) if feasible on Android
            ↓
Audio capture and wake-word detection (separate from command recognition)
            ↓
Speech-to-text with language/locale handling
            ↓
Amharic + English text normalization
            ↓
Shared natural-language command engine
  ├─ Intent classification
  ├─ Room/device/action/parameter extraction
  ├─ Alias and synonym resolution
  ├─ Confidence and ambiguity checks
  └─ Safety policy
            ↓
Authenticated S.H.E. command service
            ↓
Existing Spring Boot API and authorization checks
            ↓
Existing EMQX MQTT flow → ESP32 controller
            ↓
Device feedback / authoritative state verification
            ↓
Short visual and/or spoken response
```

Keep these responsibilities separate:

1. **Wake-word detector:** detects the activation phrase only; it does not decide which device to control.
2. **Speech recognizer (ASR/STT):** converts spoken audio into text and provides language/confidence information where available.
3. **Language engine/NLU:** interprets text and resolves intent/entities.
4. **Safety and authorization:** validates whether the user may execute the action and whether confirmation is required.
5. **Command execution:** calls the existing authenticated backend path.
6. **Feedback:** reports verified state, pending state, ambiguity, or failure.

Do not couple command interpretation exclusively to a Flutter screen. Expose it through a reusable service/module so every supported entry point uses the same rules.

---

## 5. Amharic + English language engine

### 5.1 Language support goals

Amharic is a first-class supported language, not merely translated UI labels. The command engine must handle Amharic text in Ethiopic script and English text. Mixed-language utterances should be supported where possible, for example an Amharic sentence containing an English room alias or device label.

Do not assume every speech engine supports Amharic, offline recognition, continuous recognition, or code-switching. Audit actual provider/device support and verify it with real audio. If one engine does not meet requirements, evaluate a modular ASR interface that allows a different recognizer without rewriting the NLU or device-control layer.

### 5.2 Speech recognition selection

Evaluate candidates using a test matrix rather than selecting a library based only on popularity. Record:

- Amharic (`am-ET`) recognition support and actual availability on the target phone.
- English recognition support.
- Code-switching performance.
- Online/offline behavior and what happens with poor connectivity.
- Recognition latency and accuracy in quiet rooms, television/game audio, and ordinary conversation.
- Whether audio is sent off-device, provider retention terms where known, and user-visible consent requirements.
- Compatibility with the project’s Android target SDK and background microphone restrictions.
- Cost, licensing, maintenance status, and supported deployment path.

Keep ASR behind an interface such as `SpeechRecognizerService` so the app can change providers without changing command semantics. Do not hard-code an unverified claim that Amharic works offline.

### 5.3 Amharic text normalization

Implement a testable `AmharicTextNormalizer` plus shared language-neutral cleanup. It should:

- Normalize Unicode consistently (NFC where appropriate).
- Trim leading/trailing whitespace and collapse repeated spaces.
- Remove irrelevant punctuation without deleting meaningful Ethiopic characters or changing the words.
- Handle Ethiopic punctuation and Arabic/Western digits carefully.
- Normalize known spelling/transcription variants only through an explicit, tested alias table.
- Preserve the original transcript for diagnostics while using a normalized copy for matching.
- Avoid destructive transliteration from Ethiopic script to Latin. Transliteration can be an auxiliary matching strategy only if tested; the canonical user-visible text should remain intact.
- Never apply broad character substitutions that can turn one Amharic word into another.

Amharic has meaningful distinctions that generic fuzzy matching can damage. Do not use edit distance alone as the final execution decision.

### 5.4 Intent and entity model

Use a structured internal command representation. Adapt names to the existing codebase, but preserve these concepts:

```json
{
  "language": "am-ET | en | mixed | unknown",
  "intent": "device.turn_on",
  "deviceType": "light",
  "roomId": "resolved-room-id-or-null",
  "deviceId": "resolved-device-id-or-null",
  "parameters": { "brightness": null },
  "confidence": 0.0,
  "requiresConfirmation": false,
  "clarificationReason": null
}
```

This is an illustrative schema, not a mandate to change the backend API. Map the parsed result into the current domain model and existing endpoint. Do not send arbitrary model-generated text directly to MQTT.

The engine must distinguish:

- **Intent:** turn on, turn off, set brightness, open gate, close gate, stop gate, start irrigation, stop irrigation, status query, etc., but only for actions the current system actually supports.
- **Device type:** light, gate, irrigation valve, garden light, appliance, or existing supported type.
- **Location:** room, zone, floor, or group.
- **Target:** the specific authorized device or explicit group.
- **Parameter:** brightness percentage or other supported values, with bounds validation.

Resolve aliases using the user’s actual configured device names first, then built-in synonyms. Do not invent a device when no matching device exists.

### 5.5 Natural phrasing and error tolerance

The same intent should be recognized across normal variations, such as:

- “Turn on the bedroom light.”
- “Bedroom light on.”
- “Switch the bedroom light on.”
- “Can you turn on the bedroom light?”
- The equivalent supported Amharic commands using different natural word order or polite filler words.
- Common ASR omissions or small transcription errors, when the intended device/action remains unambiguous.

Build an explicit, version-controlled alias/synonym set for actions, room labels, device labels, and common Amharic/English variants. Use intent/entity matching plus confidence scoring. Do not require exact full-sentence equality. Do not let a loose fuzzy match execute if it changes the action, room, device, or safety meaning.

### 5.6 Amharic command corpus

Create a small, editable test corpus owned by the project. For every supported action, include:

- Canonical Amharic phrase reviewed by a fluent Amharic speaker.
- At least two natural paraphrases where appropriate.
- English equivalents.
- Mixed-language examples where relevant.
- Expected intent, room/device, parameters, confidence expectation, and safety category.
- Negative examples that should not execute.

Do not present machine-generated Amharic examples as linguistically approved without review. Keep user-configured room/device names configurable rather than relying on hard-coded Ethiopian room names.

### 5.7 Example commands

Use these as test intents; have a fluent Amharic speaker review exact Amharic phrasing before treating it as canonical:

| Intent | English example | Amharic test phrase (review required) |
|---|---|---|
| Turn on light | “Turn on the bedroom light.” | “የመኝታ ቤቱን መብራት አብራ።” |
| Turn off light | “Turn off the bedroom light.” | “የመኝታ ቤቱን መብራት አጥፋ።” |
| Set brightness | “Set the living room light to 40 percent.” | Have a fluent speaker create and approve the natural equivalent. |
| Gate action | “Open the main gate.” | Have a fluent speaker create and approve the natural equivalent; stricter confirmation is mandatory. |
| Status | “Is the bedroom light on?” | Have a fluent speaker create and approve the natural equivalent. |

Do not ship unreviewed example translations as the only language grammar.

---

## 6. Confidence, clarification, and execution rules

Confidence thresholds must be configurable and calibrated from the test corpus, not chosen arbitrarily and treated as proven. Use separate confidence signals where available: ASR confidence, intent confidence, entity/device match confidence, and safety policy.

Recommended initial behavior (tune after testing):

- **High confidence + one exact authorized target + low-risk action:** execute and verify.
- **Medium confidence or one missing entity:** ask a concise clarification, such as “Which room?” or “Did you mean the bedroom light?”
- **Multiple possible targets:** never choose silently; ask the user to select.
- **Low confidence, unknown command, or contradictory entities:** do not execute; explain that Robi did not understand.
- **High-risk action:** require the configured confirmation flow regardless of linguistic confidence.

Do not automatically convert “open” into “close,” “on” into “off,” or one room into another because a fuzzy score is close. If the device/action is uncertain, clarification is the correct result.

### 6.1 Cancellation, stop, correction, and undo commands (required)

Cancellation and correction are first-class intents. They must be processed before ordinary device-command interpretation whenever a voice session, pending clarification, confirmation, or cancellable command exists. A cancellation utterance must never accidentally be interpreted as a device action.

Implement at least these control intents:

- `assistant.cancel_current`: cancel the current voice capture, clarification, or confirmation prompt.
- `command.cancel_pending`: cancel a command that has not yet been submitted to the backend.
- `command.stop_action`: request a supported stop action for an actuator that is currently moving/running (for example, stop a gate or stop irrigation), using the existing device capability and safety rules. “Stop” must be resolved from context; it must not indiscriminately stop all devices.
- `command.correct_target`: revise a previously resolved room/device after a correction such as “No, the other room.” Re-resolve the target and confirm if still ambiguous; do not execute the earlier target after a correction invalidates it.
- `command.undo_last`: attempt a compensating action for the most recent eligible, successfully confirmed action, only if the current device state and action semantics make that safe. This is not a promise of universal undo.
- `command.reject_confirmation`: treat a negative answer to a confirmation as rejection/cancellation, not as permission to execute.

English phrases to recognize contextually include “stop,” “cancel,” “never mind,” “forget it,” “no,” “no, the other room,” “not that one,” “I meant the bedroom,” “change it to the living room,” “undo,” and “undo that.” Add appropriate Amharic equivalents to the reviewed language corpus. Candidate Amharic examples for fluent-speaker review include “ተወው” (leave it/stop it, context-dependent), “ሰርዝ” (cancel/delete, context-dependent), “አይ” (no), “አይ፣ ሌላው ክፍል” (no, the other room), and “መልስ” only if a fluent reviewer confirms it naturally expresses the intended undo command. Do not assume one Amharic phrase covers every cancellation/undo context; have a fluent Amharic speaker approve the canonical phrases and add common variants.

Rules:

1. **Stop/cancel during listening:** immediately stop the current capture/session where technically possible, discard the unfinished transcript, and do not submit a device action.
2. **Cancel during clarification or confirmation:** clear the pending target/action and end the current command transaction without execution.
3. **Correction before execution:** replace only the corrected field (for example, room) while preserving the intended action if it remains unambiguous. Re-run all target, confidence, authorization, and safety checks. Never execute the stale target.
4. **Correction after execution:** explain that the action already ran. Do not pretend it was cancelled. Offer a safe new command or an eligible compensating action.
5. **Stop an active actuator:** map “stop” to the device-specific stop intent only when a supported active operation is known or clearly identified. If more than one operation could be stopped, ask which one.
6. **Undo:** keep a bounded record of the last eligible action and its result, without storing audio. Undo must be state-aware, authorized, and idempotency-safe where supported. Never claim a physical action was undone until the resulting state is verified. Do not automatically reverse gate/security actions, irrigation schedules, or other actions where reversal could be unsafe; require a fresh explicit command/confirmation or decline undo.
7. **Control intents take precedence:** “no” during a confirmation means reject; “no, the other room” during target resolution means correction; “stop” during a running gate operation may mean stop the gate. Use conversation state and entity extraction to disambiguate. If the meaning is unclear, ask a short clarification rather than guessing.

### 6.2 Clarification and confirmation state machine (required)

Implement clarification as an explicit state machine, not an informal series of prompts. Persist state only for the duration necessary to resolve the current command and use a unique session/transaction identifier so stale replies cannot affect a newer command.

Required states:

- `idle`
- `listening_for_command`
- `interpreting`
- `awaiting_room_clarification`
- `awaiting_device_clarification`
- `awaiting_action_clarification`
- `awaiting_yes_no_confirmation`
- `submitting`
- `awaiting_device_result`
- `completed`
- `cancelled`
- `timed_out`
- `failed`

Recommended initial timeout policy (configurable and verified through user testing):

- After wake-word detection, allow up to **8 seconds of silence** for the command to begin; then end the session without executing anything.
- After the recognizer detects speech, use its supported end-of-utterance signal; impose a **12-second maximum utterance window** to avoid hanging indefinitely.
- Each clarification/yes-no prompt waits **10 seconds** for a response.
- If there is no usable response, repeat the prompt **once** and wait another **10 seconds**.
- Allow no more than **2 clarification attempts per unresolved field** (initial prompt plus at most one re-prompt). After the limit, cancel the pending command and say/display that the request was cancelled because the target was not resolved.
- Limit a command transaction to **3 clarification turns total**. If it still cannot be resolved, cancel rather than loop forever.
- On timeout, wake-word session end, app/service shutdown, or explicit cancel, clear pending state and ensure no deferred action is submitted later.
- Reset the timeout only when a valid response is received; background noise or an unrecognized partial transcript must not keep a clarification open indefinitely.
- A new wake phrase starts a new transaction. It must not inherit unresolved entities or confirmations from a stale transaction.

### 6.3 English and Amharic yes/no interpretation (required)

Use a locale-aware, context-aware answer classifier for `yes`, `no`, `cancel`, and corrections. Do not rely only on a generic substring check. Normalize punctuation/spacing, preserve the original utterance, and evaluate the entire short answer in the current dialogue state.

English affirmative examples: “yes,” “yes please,” “yeah,” “yep,” “correct,” “that’s right,” “okay,” and “OK.” These are valid only when the current prompt expects confirmation; “okay” in an unrelated sentence is not automatically confirmation.

English negative/cancel examples: “no,” “nope,” “not that,” “cancel,” “stop,” and “never mind.” Distinguish a plain rejection from a correction that supplies a new target, e.g. “No, the other room.”

Amharic candidate affirmative forms for fluent-speaker review include “አዎ” and “እሺ”; candidate negative forms include “አይ” and “አይደለም”. These can vary with context and natural phrasing, so have a fluent Amharic speaker approve the supported variants and test actual speech recognition. Add code-switched examples such as an Amharic yes/no response to an English prompt and vice versa. Do not treat the presence of “አይ” anywhere in a longer utterance as an automatic rejection if the utterance actually contains a correction or a different request.

Confirmation behavior:

- For a prompt such as “Do you mean the bedroom light?”, affirmative response confirms the proposed interpretation, subject to normal authorization and safety checks.
- A negative response cancels that proposed interpretation unless it also provides a replacement target/action. If it provides a correction, update the relevant field and resolve again.
- For high-risk actions, a valid affirmative response must be tied to the exact pending action, target, and transaction ID. A stale “yes” from a previous prompt must never authorize a new action.
- If the answer is unrecognized or ambiguous, re-prompt once with a simpler bilingual/localized question, then time out and cancel.
- Show the current interpretation in the UI/notification where supported so the user can correct it without needing to remember the entire previous utterance.

### 6.4 Required dialogue examples

The following are behavior examples, not claims that all Amharic phrases are already linguistically validated:

**English — target correction**

1. User: “Turn on the bedroom light.”
2. Robi: “I found two bedrooms. Which one?”
3. User: “No, the other room.”
4. Robi: resolve the alternative only if it maps uniquely; otherwise ask for the room name. Do not execute the first target.

**Amharic — yes/no confirmation**

1. Robi asks a localized confirmation question.
2. User answers “አዎ” or “እሺ”.
3. Robi confirms only the action tied to the current pending transaction, then applies the normal safety and authorization checks.

If the user answers “አይ” or “አይደለም”, reject the proposed interpretation. If the user names another room/device in the same utterance, treat it as a correction and re-resolve.

**Cancel and undo**

- User: “Cancel.” while Robi is asking which room → clear the pending command and do not execute.
- User: “Stop.” while an identified supported gate operation is in progress → invoke the existing safe stop capability, then report the verified result.
- User: “Undo that.” after a confirmed light-on action → if the action is still eligible and the current state is known, request the compensating light-off action and verify it. If not eligible or state is unknown, explain that undo cannot be safely completed and ask what the user wants to do next.

---

## 7. Wake phrase and activation experience

### Locked name

- Display name: **Robi**
- Amharic display: **ሮቢ**
- Primary wake phrase candidate: **“Hey Robi”**
- Optional Amharic-sounding wake phrase candidate: **“ሄይ ሮቢ”**, only if supported and validated by the chosen detector.

The wake-word engine is separate from speech-to-text. Do not implement always-listening by continuously streaming raw audio to a cloud speech recognizer. Prefer a suitable on-device wake-word detector where practical, with clear privacy disclosure and a deliberate user opt-in.

A wake-word model may need training or adaptation for the chosen pronunciation, accent, microphone, and noise conditions. Do not assume a generic keyword library supports a custom phrase out of the box. Record the selected engine, licensing, model source, device compatibility, and measured results.

### Activation UX

- User explicitly enables Robi hands-free listening in settings.
- Show a clear listening/active state and explain battery/privacy implications.
- Provide a reliable way to pause/disable listening.
- Do not record or retain continuous audio unnecessarily.
- After wake detection, capture one command, stop capture, and process it.
- Use a short timeout and cancel on silence or user cancellation.
- Prevent the assistant’s own spoken response from triggering another activation loop.
- Do not let ordinary game audio or speech commonly activate the assistant; measure false activations.

---

## 8. Using Robi while another app is open

The core cross-app requirement is to issue a voice command while a game, PDF reader, browser, or video app remains in the foreground.

Implement these options in priority order, based on the Android audit:

1. **Quick Settings tile or notification action:** user taps a system entry point to start a voice session without opening/navigating through the S.H.E. screen.
2. **Persistent user-enabled wake-word listening:** investigate an on-device wake-word detector and the correct foreground-service architecture for the actual Android version/target SDK.
3. **Optional floating control:** only if technically permitted, accessible, secure, and genuinely useful; request any overlay permission transparently. Do not make it the only solution.
4. **System assistant integration:** evaluate supported Android/Google Assistant integration if it is available and appropriate for the app’s distribution path. Do not assume App Actions or third-party assistant hooks are universally available.

A Quick Settings tile is a manual activation path, not hands-free wake-word detection. Make this distinction clear in the UI and documentation.

### Background and lock-screen constraints

Android versions and target SDKs impose restrictions on starting microphone foreground services from the background. The agent must inspect the actual Android version and official requirements before implementing a service.

- Declare only required permissions and service types.
- Start microphone capture from an allowed user-visible path where required.
- Show the required foreground notification and microphone privacy indicators.
- Handle permission denial, service termination, app force-stop, battery optimization, microphone conflicts, Do Not Disturb, and reboot.
- Do not promise listening after force-stop or reboot unless a supported design has been proven.
- Do not attempt to bypass Android privacy/security restrictions.
- Test screen-locked operation separately from cross-app operation.
- If reliable always-listening is not possible on the target phone, deliver the best supported Quick Settings/notification path and document the limitation honestly.

---

## 9. Backend, MQTT, and device safety

Robi is a new command input, not a new authorization system.

- All device actions must use the existing authenticated S.H.E. command pathway.
- Enforce user permissions on the backend; Flutter checks are not sufficient.
- Never embed backend secrets, MQTT credentials, or privileged tokens in the client.
- Never let a wake-word event or transcript publish arbitrary MQTT payloads.
- Validate the resolved device ID, supported action, parameters, ownership, and current device capability before execution.
- Use the existing request/idempotency mechanism if present; do not invent a new backend contract without review.
- Keep command state distinct: `recognized`, `interpreted`, `submitted`, `acknowledged`, `confirmed`, `failed`, or `unknown` as appropriate to existing models.
- Report “done” only when the system’s established feedback confirms the result. If command delivery succeeds but the device state is not verified, say that the command was sent but confirmation is unavailable.
- Respect offline, queued, timeout, and conflict behavior already supported by S.H.E.

### Risk categories

- **Low risk:** ordinary light on/off; may execute when the target is unambiguous and confidence is high.
- **Medium risk:** brightness, irrigation, or grouped actions; validate parameters and target scope.
- **High risk:** opening/closing a main gate, unlocking, or other security-sensitive actuator; require a deliberate confirmation step or existing approved safety mechanism. Never execute these solely because a noisy transcript approximately matched.

“Turn off all lights” must resolve only to the user’s authorized light devices, not all device types. Broad group commands must make their scope clear when necessary.

---

## 10. Spoken and visual feedback

Robi should keep responses brief so it does not interrupt games or reading.

Examples:

- Success after verified state: “Bedroom light is on.” / Amharic response approved by a fluent speaker.
- Ambiguous target: “Which room’s light?”
- Low confidence: “I didn’t understand. Please repeat the command.”
- Offline: “S.H.E. is offline. I couldn’t confirm the command.”
- High-risk action: ask for confirmation before submission.

Evaluate text-to-speech separately for Amharic and English. Verify that the selected TTS engine actually supports Amharic pronunciation on the target device. If it does not, provide localized on-screen text and an accessible fallback instead of promising Amharic speech output. Avoid reading long explanations aloud.

Provide an accessible visual result via a notification or lightweight overlay where supported. Do not steal focus from the active game/PDF unnecessarily. Respect the user’s sound/voice-feedback preferences.

---

## 11. Privacy and user controls

- Hands-free listening must be opt-in and easy to turn off.
- Explain whether wake detection is on-device and whether command audio leaves the phone.
- Minimize audio capture to the activation/command window.
- Do not retain raw audio by default.
- Logs may include normalized transcript, parsed intent, confidence, result, and timestamps only where necessary; avoid secrets and unnecessary personal content.
- Allow the user to disable voice history/logging where compatible with the product’s diagnostics policy.
- Handle Android microphone permission denial without breaking manual app controls.
- Use clear microphone/listening indicators and follow OS privacy indicators.

---

## 12. Suggested code boundaries

Adapt names to the repository conventions after audit. Do not create duplicate services if equivalent modules already exist.

- `WakeWordService`: wake detector lifecycle, start/stop, detection events.
- `SpeechRecognizerService`: ASR provider interface, locale selection, partial/final transcripts, error handling.
- `AmharicTextNormalizer`: safe Ethiopic Unicode and punctuation normalization.
- `CommandNormalizer`: language-neutral normalization.
- `CommandNluService`: intent/entity extraction and confidence result.
- `DeviceAliasRepository`: configured room/device names, aliases, supported actions.
- `CommandSafetyPolicy`: ambiguity, confidence thresholds, confirmation requirements.
- `VoiceCommandCoordinator`: orchestrates capture → transcript → interpretation → validation → existing command service.
- `VoiceFeedbackService`: notification, concise visual response, supported TTS.
- `AndroidVoiceEntryPoints`: Quick Settings/notification integration and any permitted foreground service.

Keep platform-specific Android code behind a small boundary such as a Flutter platform channel or plugin. Do not put Android service lifecycle logic inside the NLU engine.

---

## 13. Testing requirements

### Unit tests

- Unicode normalization of Ethiopic text and punctuation.
- Whitespace, punctuation, and harmless filler-word handling.
- Alias/synonym resolution for Amharic and English.
- Room/device resolution, including duplicate names.
- Intent extraction and parameter bounds.
- Common speech-to-text omissions and substitutions.
- Mixed-language utterances.
- Ambiguous or unknown device, action, and room.
- Low-confidence and contradictory transcripts.
- High-risk action confirmation.
- Authorization denial and unsupported device actions.
- Feedback states when the device is offline or state confirmation is missing.
- Cancel/stop intent precedence during listening, clarification, confirmation, and active supported actuator operation.
- Corrections such as “no, the other room” must invalidate the old target and never execute it.
- Undo behavior for eligible, ineligible, stale, and unverified prior actions.
- Clarification timeout, single re-prompt, retry limits, transaction expiry, and stale reply rejection.
- English affirmative/negative variants and Amharic yes/no variants reviewed by a fluent speaker.
- Code-switched yes/no answers, correction-with-negative answers, and unrecognized confirmation responses.

### Speech evaluation

Build a labeled set of real Amharic and English recordings with consent. Include different speakers, speaking speeds, accents, microphone distances, and quiet/noisy conditions. Evaluate ASR transcript accuracy separately from command-intent accuracy. A correct intent with a different transcript may still be acceptable; a wrong device/action is not.

Report:

- Command intent accuracy.
- Exact device/room resolution accuracy.
- False acceptance rate for unsafe/wrong commands.
- False rejection rate for valid commands.
- Wake-word false activations per test duration.
- Wake-word miss rate.
- End-to-end latency.
- Battery impact during enabled listening.

Do not invent performance percentages. Establish a baseline, then set release thresholds from observed results and product risk.

### Device and Android integration tests

Test on the actual target phone and Android version:

- S.H.E. foreground.
- Another app foreground: game, PDF reader, browser, video.
- Game/video audio playing.
- Screen locked after a supported voice session is started.
- Microphone permission denied/revoked.
- Quick Settings and notification activation.
- Battery saver and manufacturer battery optimization.
- Incoming call or another app using the microphone.
- Network lost/restored; backend unavailable; MQTT/device offline.
- App process killed, force-stopped, and device rebooted.
- Spoken feedback not causing a wake loop.

Document which scenarios are supported, unsupported by Android, or not yet verified.

---

## 14. Implementation phases and required outputs

### Phase 0 — Audit and feasibility

Output: current implementation map, device/Android details, speech engine support matrix, background-microphone feasibility note, and file-change plan. No broad code changes before this output.

### Phase 1 — Shared command engine

Implement normalization, aliases, intent/entity resolution, confidence handling, clarification, and unit tests. Keep the existing in-app voice entry point working.

### Phase 2 — Amharic/English quality

Add the reviewed Amharic corpus, language/locale routing, code-switching tests, and actual speech evaluations. Verify Ethiopic UI rendering and supported TTS. Keep all translations reviewable.

### Phase 3 — Cross-app manual entry point

Implement a Quick Settings tile or notification action using the same voice coordinator. Demonstrate that the user can initiate a command without navigating into the S.H.E. screen.

### Phase 4 — Robi wake word

Evaluate and implement the selected wake-word detector only if it supports the target device and Android restrictions. Add explicit opt-in, privacy disclosure, service lifecycle, listening indicator, battery measurement, and false-activation tests. If not feasible, document the reason and retain Phase 3 as the supported alternative.

### Phase 5 — Lock-screen and safety verification

Test screen-locked behavior, security-sensitive confirmation, authorization, offline states, and actual device feedback. Do not mark the feature complete on simulator-only evidence.

### Final delivery package

- Audit and architecture summary.
- List of files changed and why.
- Implemented shared command engine and language corpus.
- Speech/wake-word provider and licensing/configuration notes.
- Android permissions/services/entry points added.
- Automated test results and actual device test matrix.
- Known limitations and reproduction steps.
- Build/test commands and results.
- No claim of completion for a feature that was not tested.

---

## 15. Definition of done

- [ ] Existing app voice feature has been audited and preserved until replacement behavior is proven.
- [ ] Robi / ሮቢ is the assistant name in relevant UI and documentation.
- [ ] English and Amharic are first-class command-engine inputs.
- [ ] Amharic text normalization is Unicode-safe and covered by tests.
- [ ] A reviewed Amharic command corpus exists for each supported action.
- [ ] Natural phrasing and small ASR mistakes are tolerated when intent and target remain unambiguous.
- [ ] Ambiguous/low-confidence commands are clarified rather than guessed.
- [ ] “Stop”, “cancel”, “no, the other room”, and “undo” are implemented as context-aware control intents.
- [ ] Corrections invalidate stale targets and re-run validation before any execution.
- [ ] Clarification/confirmation has explicit states, timeouts, retry limits, and transaction expiry.
- [ ] English and reviewed Amharic yes/no answers are handled in context, including code-switching.
- [ ] Stale affirmative responses cannot authorize a newer or different command.
- [ ] All entry points call one shared command coordinator.
- [ ] Existing Spring Boot authentication/authorization and MQTT/device contracts are preserved.
- [ ] Security-sensitive commands require stronger safeguards.
- [ ] Success is reported only according to actual backend/device feedback.
- [ ] A cross-app activation method is implemented and tested.
- [ ] Wake-word listening is either implemented with evidence or explicitly documented as not feasible on the target configuration.
- [ ] Lock-screen behavior is tested separately and its limits are documented.
- [ ] Privacy controls, microphone indicators, permission handling, and battery behavior are tested.
- [ ] Unit tests, speech evaluation results, and real-device integration results are included.
- [ ] Build and tests pass, or remaining failures are clearly reported with logs and causes.

## 16. Final instruction to the local coding agent

Treat this document as locked scope. Start with Phase 0. Do not skip the audit, do not rewrite unrelated parts of S.H.E., and do not invent APIs or Android capabilities. Preserve the current architecture and use the smallest safe changes that meet the requirements. If a requirement cannot be met on the target Android version, explain the exact platform limitation and deliver the best supported fallback. Mark each acceptance item as **PASS**, **FAIL**, or **NOT VERIFIED** with evidence.

---

## 17. Implementation addendum — first-attempt understanding (December 2026)

This section records the December 2026 changes to the understanding layer. It
does not change the locked decisions above; it implements the clarification
behaviour §6 already requires and adds a bounded semantic fallback behind the
existing entitlement model.

### 17.1 Clarification answers are slot fills (§6.1, §6.2)

A clarification answer is no longer parsed as a fresh command. While a value
question is open, the answer is resolved against the pending interpretation and
the offered candidates:

| Answer | Resolution |
|---|---|
| "the second one", "2", "ሁለተኛ" | Candidate #2 from the list Robi offered |
| "the other one" | The candidate that is not the pending device |
| "light 1", "socket 1" | The named device from the home catalogue |
| "the living room" | The user-defined group with that name |
| "good morning" | The scene with that name |
| "morning routine" | The automation with that name |
| "40 percent" | The brightness level of the pending action |
| "no, turn off light 2" | A restated command; the new action wins |

The pending action is preserved unless the user restates a whole command. An
answer that resolves nothing re-asks once, within the existing retry budget;
it never falls through to "I did not understand".

### 17.2 Hands-free continuation

After Robi asks a question, the recogniser is re-opened for the answer — on the
voice card, in the compact wake card, and in the headless background path. The
answer round is bounded at one, so a noisy room cannot loop. The wake detector
stays paused while the answer is expected.

### 17.3 Undo

`command.undo_last` is implemented for the last on/off action: a single-slot
record with a two-minute TTL, cleared after use. Brightness, scenes and
automations are not reversed because no previous state is stored; the assistant
says so rather than guessing. The spoken "undo" and the on-screen Undo chip run
the same control intent.

### 17.4 Semantic fallback (opt-in by plan)

When the built-in grammar returns `unknown` or a confidence below the clarify
floor, the app may call `POST /api/v3/assistant/interpret`. The request carries
the transcript, the alternative recogniser guesses and the home catalogue; the
reply must be one of the supported actions and may only reference ids from that
catalogue. The server validates every id and refuses a target-specific command
that resolved no target. The app maps the reply to its own `VoiceIntent` and
runs it through the unchanged safety policy and executor.

- Entitlement: `voice.advanced_interpretation` (403 `ENTITLEMENT_LOCKED`).
- No key, timeout or unusable reply: 503 `ASSISTANT_UNAVAILABLE`; the app keeps
  the grammar result and its normal fallback message.
- Configuration: `SHE_ASSISTANT_LLM_*` (see `application.yml`).
- Privacy: the backend logs model, latency and outcome, never the transcript.
- Offline: the fallback is not attempted; the grammar, snapshots and queue
  remain the primary path.

### 17.5 Recognition biasing and spoken language

The recogniser is biased toward full sentences built from the customer's own
device, group, scene, automation and custom-command names, capped at 48 phrases.
`BIAS_ENABLED` in `RobiSpeech.kt` is the one-line kill switch. Text-to-speech
follows the text: Ethiopic messages use the Amharic voice when the phone has
one and fall back to English rather than silence; other messages use the
customer's voice locale.

### 17.6 Live preview and latency budget

The partial transcript is parsed locally and shown as "Understanding: …" while
the customer is still speaking; nothing executes until the final result. The
end-to-end heard-to-outcome time is traced, and anything over 2.5 seconds is
logged as a budget violation.

### 17.7 Verification status

- PASS — 297 mobile tests, including 14 clarification-answer cases and 10
  semantic-mapping cases; `dart analyze` clean on the voice packages.
- PASS — backend assistant package compiles against the project classpath.
- NOT VERIFIED — on-device recognition accuracy, Amharic voice availability and
  end-to-end latency. These require the device matrix and corpus in the research
  blueprint (§5) and must not be claimed until measured.

### 17.8 Report freshness and recognizer-error recovery (PR #116)

- The v4 status report reads device states from the cached device snapshot.
  Voice executions (single device, all devices, group) now patch that
  snapshot's `isOn` rows through `patchDeviceSnapshotPower`, so the next
  report names the devices that were just switched. Capture #5 showed the
  gap: Socket 2 was turned on at 21:45:04 and the 21:46:03 report still said
  "None is on" because only the Devices tab ever wrote the snapshot.
- A recognizer error or the 12 s hard stop with no transcript is no longer a
  silent dead end: a wake capture is retried once, then the app speaks
  "I didn't hear you — please try again." and logs an `asr_error` event
  (`RobiVoice` logcat; trial JSONL `asr_error: true`).
- `stats` and `state` join `status` in the whole-home report grammar
  (capture #5 row 3: the recognizer dropped the "us"); the companion guard
  keeps `socket one stats` a single-device question.
- Capture #6 proved the snapshot patch alone was not enough: the snapshot is
  absent on a fresh install and its `isOn` is never populated from the
  params-less device list. A status report now refreshes device states from
  `nodeDeviceParamsProvider` (bounded 1.2 s, snapshot fallback) before it is
  spoken, so "turn on socket 2" then "tell me my home status" names Socket 2
  as on. Meta complaints (`... status is incorrect` / `wrong` / `you told
  me`) are vetoed by the status shape instead of being answered as a report.

### 17.9 Wake reliability and the male assistant voice (PR #118)

Capture #6 surfaced two problems outside the NLU: "Robi can't wake at once —
he wakes after 3 or 4 attempts sometimes", and a boy's name answering in a
woman's voice. Both are wired through `WakePolicy` / `WakeWordMatcher` /
`VoiceSelector` (ported from the `robi-wake-voice` reference package) and
`RobiWakeController`, one app-session owner shared by the headless path and
`VoiceScreen`.

- **Sensitivity ladder.** The native keyword spotter starts at sensitivity
  0.55 (threshold 0.25, the shipped value); every miss raises it by 0.10 to a
  0.85 ceiling (`RobiKws.thresholdFor` maps 0.85 to ~0.15), a success after a
  two-minute cooldown resets it, and a false wake lowers it. Dart pushes the
  value through `she/robi` `setSensitivity` before every detector start/resume;
  the service rebuilds the spotter when the threshold moved.
- **Dead session recovery.** A recogniser error (`client (5)`, `no-match (7)`,
  hard stop, headless watchdog) is classified `asrError` and restarts the
  audio session immediately (`RobiSpeech.reset` → destroy/recreate the shared
  recognizer); two consecutive misses also restart it. Follow-up answer rounds
  are not counted as wake attempts.
- **Audible failure.** After three consecutive misses the assistant says
  "I'm here. Say Robi again."; after two recogniser errors, "I heard you, but
  the audio dropped. Please say it again." — spoken in the assistant voice.
- **Transcript confirmation.** The headless path confirms the wake with
  `WakeWordMatcher` (alias family, one edit, same consonant frame, first
  content token only), so `Robie`, `Ruby`, `robby`, `rowbee` and
  `Robi, turn on the light` are accepted while `turn on robi`, `is robi on`,
  `hey siri` and `socket two` never wake. Speech that is neither the wake word
  nor a handled command is a `falseWake` and lowers the ladder.
- **Male voice.** `RobiTts` selects a voice once at init from
  `flutter_tts.getVoices` via `VoiceSelector` (male inferred from the voice
  name; installed/offline preferred; exact locale next). No male voice on the
  phone → best available at pitch 0.85, flagged as a stopgap, with a one-time
  install hint. Settings → More → **Assistant voice** shows the current
  profile, a **Play sample** button, the full voice list with locales, and
  persists the user's pick (`SettingsStore.robiVoiceId`); the tuned speech
  rate 0.55 is kept.
- **Capture #7 telemetry.** Each attempt logs one `wake` JSONL row on the
  `RobiVoice` tag (`outcome`, `sensitivity`, `episode_attempt`, `restart`,
  `prompt`, `reason`, matched alias — never the raw utterance), a
  `wake_stats` row (`first_attempt_wake_rate`, `attempts_per_wake`) after each
  detected wake and on leaving the voice screen, and one `voice` row at TTS
  init. Acceptance: first-attempt wake rate >= 0.90, attempts per wake <= 1.15,
  false wakes <= 1/hour, recogniser errors ending in a spoken line 100%, male
  voice confirmed by ear.

### 17.10 Capture #7 feedback — handled replies are not false wakes

Capture #7 (PR #118 build, 13:26–13:36) showed two faults in the new wake
telemetry and one in the v4 status shape:

- The first classification used `intent.isUnknown` to decide whether a wake
  had been handled, but `_v4QuickResponse` deliberately returns
  `intent: unknown` together with a real spoken status report. Three correct
  reports (`tell me my device status`, `tell me my home status`, `update my
  home status correctly`) were therefore logged as `falseWake` and lowered
  the ladder. `RobiWakeController.isHandledOutcome` now treats any answer that
  is not the honest fallback line as handled.
- The complaint veto missed `correctly`, so `update my home status correctly`
  was answered with the same report again. The veto now covers
  `incorrect|wrong|correctly` and the `you told/telling/said` family.

The detector itself fired on the first try for all 15 KWS events in this
capture (`HEY ROBY` / `HEY ROBBIE`); the remaining failures were recogniser
errors (`client (5)`/hard stop/`no-match (7)`), which the policy restarted and
answered with a spoken recovery line in all four error bursts.

### 17.11 Assistant v5 — one session, honest wake stats, voice tiers (PR #120)

- **One `RobiAssistant` per process** (`features/robi/assistant/robi_assistant.dart`)
  owns the clarification round, pronoun resolution, idempotent answers, short
  confirmations and report-repeat suppression. `HandleUtterance` syncs its home
  from the loaded context, then runs the assistant before the legacy parser;
  executed power actions are applied to the assistant's local copy so the next
  report is truthful. This fixes capture #7's `turn on light` ambiguity gate
  (15 lights → `Which light?`, while 7 sockets still execute) and the
  `soket 2` → `on` clarification chain.
- **Wake telemetry corrected.** `WakeClassifier` makes the false-wake rule
  narrow: only the honest fallback line is a false wake — a status report
  after detection is a detection. `WakeStatsLog` is process-scope, so a voice
  screen dispose no longer truncates the aggregate. `noteNativeMiss()` is the
  single entry point for a future native KWS miss event.
- **Voice tiers.** `VoiceSelector` now returns a `VoiceTier` and can rank a
  configured cloud neural voice above the device voice; `TtsRouter` tries the
  cloud with a 1.2 s deadline and falls back locally. `RobiTts` logs one `tts`
  row per utterance with the tier that actually spoke. The cloud path is
  ported and unit-tested but NOT enabled in the app yet: it needs the backend
  `POST /api/v3/assistant/tts` endpoint (provider key stays server-side) and
  an audio sink plugin. Until then the device tier is used and logged honestly.
- **Push-to-talk probe.** `MicSessionProbe` runs on every press-and-hold of the
  movable dock and writes one `mic_probe` JSONL row naming the failing step
  (entitlement, permission, recogniser ready, wake paused, recogniser started,
  first result).

### 17.12 Assistant v5.1 — clarification hardening and natural ordering (PR #122)

Ported from `robi-assistant-v5 (1)` after capture #8; NLU/clarification only
(no change to the assistant session, wake or voice code).

- **New-topic guard** (`nlu_v4/clarification.dart`): an utterance that opens
  with a question word (`what`, `what's`, `how`, `which`, `tell`, `show`,
  `give`, `is`, `are`) clears the pending round and is parsed as a new topic,
  so `what's on` can never be consumed as a bare `on` answer.
- **Frustrated / echoed bare actions**: any short utterance (≤ 6 tokens) with
  exactly one of `on`/`off` is that answer — `on on I said on`, `I said on`,
  `just off` now execute the pending device instead of being rejected.
- **Ordinals and device names search the whole home** (preferring the class the
  customer named), so `light three` while `Light 4 — on or off?` is pending
  retargets to Light 3 instead of re-asking about Light 4.
- **Missing instance names the gap**: `light one` when the home starts at
  Light 2 says `I don't have a Light 1. I have Light 2, Light 3, …` and
  re-opens the class question (`Which light? …`) instead of sticking on the
  rejected device.
- **Class + action in one breath**: `light five on` executes in one step.
- **Natural ordering** (`nlu_v4/model.dart`, used by `grammar.dart` and
  `status_report.dart`): `naturalCompare`, `sortedNatural`, `naturalPreview`.
  Spoken status lists read in number order (`Light 2 … Light 16`, not
  alphabetical `Light 10, Light 11 … Light 2`) and previews read
  `Light 2, Light 3, Light 4, Light 5, Light 6, and 10 more`.
- **Tests**: `mobile/test/features/robi/nlu_v4/capture8_captures_test.dart`
  replays capture #8 through `RobiNluV4`, `ClarificationSession` and
  `RobiAssistant`; the complaint-acknowledgement tests remain in
  `status_report_test.dart`.

### 17.13 Assistant v6 — the Siri layer (PORT-SPEC §7)

`features/robi/siri/` composes the v5.1 assistant; it does not replace the
recogniser, the TTS or the command pipeline. One process-scope `SiriSession`
(`siri_runtime.dart`) wraps the SAME `RobiAssistant` used by `HandleUtterance`
(`robiAssistantProvider`), so a clarification opened by the layer is answered
by the next utterance instead of a second, empty brain.

- **Six events, six cues.** `wake`, `utterance`, `silence`, `speechFinished`,
  `followUpTimeout`, `end` are forwarded by the voice screen, the draggable
  dock and the headless wake listener via `SiriRuntime.react()`. Every reaction
  writes one `siri` JSONL row and every cue one `siri_cue` row, so a capture can
  prove what the customer heard. `speechCancelled` is an ORDER: TTS is cut
  before the interrupting utterance is handled.
- **Platform sounds, no assets.** PORT-SPEC §7 allows platform sounds; the six
  cues map to `SystemSound` + haptics (`wakeChime`/`sessionEnd` → alert,
  `listenStart`/`listenEnd` → click, `error` → alert + heavy impact). No audio
  player dependency or `assets/sounds/` files were added.
- **Wake ladder, give-up ladder, enders, persona, follow-up queries.** Wake-only
  utterance prompts once then ends silently; two consecutive rejects end after
  the apology; `stop`/`never mind` end without toggling anything; `good night`
  never mass-toggles; greetings/jokes get varied persona lines. After a report,
  `and the lights?` is answered from the assistant's last report context.
- **The one timer.** `SiriRuntime` arms `windowExpiresAt` when a reaction enters
  `followUp`; the surface owning the mic re-opens it for one answer round
  (voice screen + headless). The pure-Dart `SiriSession` still owns no timer.
- **No double handling.** `VoiceService.handleSiri()` hands an assistant-layer
  reaction to `HandleUtterance` with the already-decided `AssistantTurn`;
  `handleUtterance(siriTurn:)` skips its own `assistant.handle()` call. Persona
  and ender turns stay in the Siri layer. Amharic input keeps the old pipeline.
- **Verification.** 339 reference tests in the source package, plus 96 repo
  tests (Siri state machine 54, persona 7, sound cues 3, wake strip 12,
  assistant 20, safety 16) pass in a pure-Dart harness; the repo's Flutter
  tests are validated by CI on this host (`flutter test` cannot start here:
  Windows `ERROR_PIPE_BUSY`). Sound quality and the follow-up mic window need
  a device capture — no audio was listened to on this host.

### 17.14 Assistant v7 — capture #13 fixes (PORT-SPEC §§8–9)

Ported from `robi-assistant-v7` after the first v6 device capture. The v6
interaction layer is unchanged; the changes are the customer's three asks and
the errors the capture itself recorded.

- **Bare class is a question, always.** `turn on socket` in a 7-socket home
  now asks `Which socket? …` instead of switching all 7. The old
  `maxImplicitGroupSize = 8` threshold is gone; `all`/`every` and a
  one-member class still execute. Whole-home toggles (`turn on all device`)
  ask `Turn on all 24 devices — are you sure?`; `yes` executes and `no`
  cancels (never read as `off`).
- **Voice-triggered refresh.** `update my home status` / `update my devices`
  produce `VoiceAction.refreshHome`. `CommandExecutor.loadContext(force: true)`
  and invalidated `nodeDeviceParamsProvider` reads give the LIVE state;
  `RobiAssistant.syncHome(fresh)` then speaks `statusReport()` — the fresh
  line, never the pre-refresh snapshot. Refreshes are exempt from the 30 s
  repeat window. The complaint veto still runs first.
- **Recogniser lifecycle guard.** `features/robi/asr/asr_session.dart` wraps
  every platform call: a stop after an error/natural end is a logged no-op,
  calls after `destroy()` are refused, and a restart inside the 400 ms settle
  window is deferred. All 14 Android error codes are classified; `client (5)`
  and `languageSwitching (13)` restart, `noMatch (7)` does not. One
  `asr_guard` JSONL row per decision (no-ops included).
- **One mic owner.** `SiriReaction.micOwner` is bound in `SiriRuntime.react()`:
  the wake spotter is paused in every active phase (including `speaking`, so
  barge-in works) and resumed only on idle. Every `siri` row now carries
  `"mic": "recognizer" | "wake"`, so the next capture can prove the MTK HAL
  contention (`createCaptureHandler NULL`, `AudioRecord -38`) is gone.
- **Two wiring bugs from the capture also fixed:** speak-only answers no
  longer carry `VoiceIntent.unknown` (the dock skipped TTS and showed the
  "didn't understand" snackbar over a correct status report, so the follow-up
  window never opened), and a state question no longer answers `Done.` — the
  executor's real answer is kept.
- **Verification.** 393 package tests plus repo-specific tests: 434 tests in
  27 pure-Dart files pass; one repo-only wiring test needs Flutter and is left
  to CI. The mic-contention fix and the fresh refresh need a device capture.

### 17.15 Assistant v8 + v9 — capture #16/#17 fixes and the app-side wiring

Ported from `robi-assistant-v9`, which composes the v8 layer (capture #16)
and the v9 layer (capture #17, no new wiring). The pure-Dart files were
overlaid as-is; this section records what was wired in the app.

**Capture ownership (`CaptureArbiter`, PORT-SPEC §10).** `VoiceService`
owns one arbiter. Every `startListening` call passes its role —
`RobiWakeListener._runHeadless` uses `wake` / `answer`, `VoiceScreen` uses
`wake` (KWS / tap), `answer` (clarification round), `followUp` (Siri window)
or `screen` (push-to-talk), the dock uses `screen`. `startListening` now
returns the `CaptureGrant`: `attached` / `suppressed` make NO platform call,
end nothing, and the caller must not run its teardown or count a miss.
`stopListening` / `cancel` take the caller's owner so a junior partner's
end is refused and the live capture survives (capture #16's 12:13:26
killer). `VoiceService.lastCaptureEndedByApp` feeds `WakeOutcome.killed`
in both the screen and the headless listener.

**The guard's natural end.** Capture #16's `start refused: already
listening` at 12:20:10 and 12:21:23 was the guard never hearing that the
recogniser had ended the session by itself after a final result. The
`onDone` wrapper now releases the guard (`asr_guard` row with `call: none`,
no platform stop) before the arbiter end, so the next start is granted or
deferred by the 400 ms settle window instead of refused.

**Headless session lifetime.** `_runHeadless` used to clear `_headlessBusy`
as soon as `startListening` returned (the platform start call), which let a
second round start mid-session and ended every `forAnswer` Siri session ~30
ms in. It now stays busy until the recogniser's callbacks (result handler,
onDone, or watchdog) complete the session; the clarification answer round
and the Siri follow-up window start from the `finally` once the mic is
free, bounded at one answer round per wake.

**KWS feed safety (`RobiWakeService.kt`, PORT-SPEC §11).** Every JNI call on
the sherpa `OnlineStream` (`acceptWaveform`/`decode`/`getResult`/`reset`)
runs under `feedLock` after re-checking `listening` and that the worker's
stream is still the live one; `stopDetector()` sets `listening = false`,
joins the worker (500 ms), then releases the stream under the same lock.
The release-under-live-loop ordering that crashed capture #16 has no path.

**Notification budget (`RobiWakeService.kt`, PORT-SPEC §12).**
`updateNotification` coalesces: the first post of a burst goes out at
once, updates within 400 ms collapse into one trailing post carrying the
last text, and an identical text is not re-posted. `startForeground`
resets the budget; pending flushes are cancelled with `main`'s callbacks.
`SiriRuntime.react()` also calls `robiWake.pause()/resume()` only on a
change of `micOwner`, removing the per-cue notification churn.

**Exec evidence (PORT-SPEC §13).** Every mutating branch of
`CommandExecutor` now logs an `exec:` row (turn on/off, all, group, scene,
automation run/enable/disable, brightness), not just turn on/off — a
spoken confirmation without one is a lie the capture can see.

**Verification.** 508 tests in 29 pure-Dart repo files pass in the harness
(including 31 capture #17 tests, 29 capture #16 tests, the arbiter and
feed-guard suites); analyzer reports no errors on the changed files. The
device behaviour — soft-c `circuit N`, `its ok two` answers, short report,
answer rounds outliving 30 ms, no SIGSEGV, notification coalescing — needs
a rebuild and capture #17 on the phone.

### 17.16 Assistant v10 — capture #17 chains, bias phrases and status freshness (PR #131)

The customer read the capture #17 report and corrected it: *"both 2 and 3 is
not working properly"* — the asks fired, the CONVERSATIONS did not finish.
v10 makes the rounds complete, and the app wiring fixes the status report
that lied right after a command.

**Classification and round lifetime (PORT-SPEC §15 / README-APPLY-AND-PR).**
- `nlu_v4/grammar.dart`: the whole `its/hes/his/is + ok(ay)/nice/that/like/
  life/light` family rewrites to the `is`-question shape (verb or no verb),
  so `it's okay too on` and `he's like three on` ANSWER state instead of
  executing a turn-on on the wrong device class. `isnt` → `is not`; a
  leading `no/wait/but/well` before a question starter is a correction
  marker. Question-first grammar accepts only unambiguous starters
  (`questionFirstWords`), leaving `he's so cute 6 off` as a rescued command;
  the wide `questionStarters` set is used by the answer-round guard.
- `nlu_v4/grammar.dart` `_clarifyGroup` carries the on/off action into the
  pending round, so `turn on socket` → `socket 5` executes `Socket 5 on.`
  instead of re-asking on/off; the customer's last on/off word overrides
  (`socket five off` turns off).
- `nlu_v4/clarification.dart`: a question-shaped utterance during an open
  round is an interjection (`misses++`, round stays open), a second spends
  the last miss; the carried action survives gap answers.
- `assistant/robi_assistant.dart`: only a command that ACTED (or was
  idempotently answered as already-in-state) retires an open round; the
  reject hint is one short example (`" Try 'turn on socket two'."`).

**Bias phrases (PORT-SPEC §15).** Capture #17 produced a clean
`is socket N on` zero times in 38 sessions while commands transcribed
perfectly — the app's 48 bias phrases covered imperative shapes only.
`asr/bias_phrases.dart` (`robiBiasPhrases`) generates the question-first
list (questions → round answers → status → device-named answers → commands,
capped at 48), and `data/bias_phrases.dart` delegates to it, rebuilt from
`addBiasPhrases`'s home vocabulary on every context load. `native_speech_provider.dart`
passes the same 48-entry list to `EXTRA_BIASING_STRINGS` with no other change.

**Status freshness (capture #17 defect).** `_liveV4Home` in
`application/handle_utterance.dart` preferred `reportedValue` over
`lastValue`. The backend's `handleParamsLocal` writes BOTH on every device
report, while `writeParamsInternal` writes ONLY `lastValue` on a command —
so after a command the board's next `params/local` can lag ~30 s and the
older `reportedValue` made `update my home status` answer "All 24 devices
are off." seconds after Socket 5/6 were switched on (audit_log
16:16:48.489/.688 vs 16:16:54.258 and 16:17:09.233). `_liveV4Home` now
reads `stateOf(p.lastValue) ?? stateOf(p.reportedValue)` — the freshest
value first, reported as fallback.

**Verification.** 525 package tests / 31 pure-Dart repo test files (30 new
capture #17 chain tests); analyzer clean on changed files; `test/bias_phrases_test.dart`
re-pinned to the v10 priority order. Capture #18 must count clean
`^is (socket|light) \w+ (on|off)$` transcripts (target ≥ 80%, was 0%),
circles-completed chains, and truthful status immediately after a command.

### 17.17 Assistant v8 (capture #18) — the answer round, conversational bias, recorder gate (PR #132)

The customer tested the v10 build and asked for two conversations to
COMPLETE: *"when I say 'socket 4' I want it to ask me turn on/off or do
you want know the status — then must execute my command, either turn
on/off or update the real time status. And if I say 'turn off
light/socket' I want it to ask me which device. Both are crucial for
easy control instead of remembering long commands and also reduce
accent errors due to long commands."* Plus: *"apply the above feature
when I use voice recorder inside the mobile app, not only in Robi
(hands-free mode), and I want also remove the voice recorder from login
page and onboarding pages."*

This package (`robi-assistant-v8`, capture #18) was authored on the v8
base, so it reverts v9/v10 wins that capture #18 itself proved working
(short status report, soft-c `circuit`, range-spoken lists, question
never executes). Those wins are preserved here; only the capture #18
contract is ported onto the v10 master.

**Answer round (PORT-SPEC §14).**
- `nlu_v4/grammar.dart`: `onOffStatusQuestion(device)` =
  `"$device — on, off, or status?"` — the third option the customer
  asked for, used by grammar, phonetic near-miss and clarification. Bare
  `turn on`/`turn off` asks `"Turn on what? Say 'lights' or 'sockets', or
  a device like socket two."` (was a dead-end reject). `_clarifyGroup`
  carries the requested action so `seven` executes the turn-on.
- `nlu_v4/clarification.dart`: rewritten round-in-context resolution.
  Raw tokens are scanned first (accent-alias-proof), then normalised:
  `on`/`off`/`turn on`/`own` execute; `status`/`is it on`/an accent
  question about the pending device answers the live state and closes
  the round; a question about another device is a new topic; a garble
  re-asks once, then gives up WITH the three ways to say it — a
  `Decision.respond`, never a reject (`84` in capture #18 got an error
  tone). A class round resolves a number/name/`all lights`; a repeated
  PLURAL (`turn on lights`) means the whole class (ends the 18:26
  ask-ask loop).
- v10 wins retained in the rewrite: `spokenList` range lists, digit-tail
  recovery in `_ordinalTarget`, last-spoken-word-wins on/off override,
  carried action through gap answers, and the question-never-executes
  guard for accent questions about another device/class.
- `assistant/robi_assistant.dart`: `_ask` moves `lastDevices` to the
  pending device (pronoun answers), and `deviceStateLine(names)` is the
  live-refresh contract for status answers (syncHome → speak).

**Conversational bias list (PORT-SPEC §15).** `asr/bias_phrases.dart`
gains `biasPhrasesFor(home)` (~200 phrases for a 24-device home: short
answers, class rounds, group answers, status requests, plus every
command/question/bare-name form of every device); `robiBiasPhrases` is
kept for the v10 parity tests. `data/bias_phrases.dart` delegates to the
conversational generator, rebuilt from `setBiasDeviceNames` on every
context load; `native_speech_provider.dart` logs
`{"event":"asr_bias","phrases":N}`. `test/bias_phrases_test.dart`
re-pinned to the c18 contract.

**Recorder entry policy (PORT-SPEC §16).** `recorder/voice_entry_policy.dart`
(`VoiceEntryPolicy.recorderAllowed(route)`) is a pure route gate: no mic
button, no recogniser, no permission prompt on login/signup/onboarding/
splash/verify routes (prefix match, any depth). Wired into
`voice_dock_button.dart` and `robi_wake_listener.dart`'s `open_voice`
handling (with `voice_entry` blocked log row). The recorder and hands-free
Robi already share the one process-scope `robiAssistantProvider`, so a
round opened by one entry point is finished by the other.

**Verification.** 34 pure-Dart repo test files pass (30 new capture #18
behaviour rows + 7 c18 bias-phrase checks + 30 recorder-policy checks;
13 legacy "on or off?" wording pins and 3 give-up/interjection pins
re-pinned with the capture #18 reason); analyzer clean on changed files.
Capture #19 must show completed answer rounds (`socket four` → `on` /
`status`; `turn on light` → `seven`), `asr_bias` ~200 phrases, and no
mic on pre-auth routes.

### 17.18 Assistant v11 — capture #20: the dead mic and two devices at once (PR #133)

The customer tested the c18/v10 build and reported three failures: *"still
no change with conversational command (socket two — turn on, off or status
— turn on) never work, you didn't remove the audio recorder icon from
onboarding pages and login page, i cant turn on and off two devices at
once"*. Capture #20 (13:06–13:13, 67 sessions) proved the conversational
flow broke on a **dead mic**, not on the parse: after ten clarify prompts,
nine opened no microphone for the spoken answer (13:07:49.692 → 7.6 s of
silence). The v10 contract muted the `listenStart` cue while an answer was
awaited, removing the one signal the app uses to re-open the mic.

This package (`robi-assistant-v11`) was authored on the v10 base, so its
NLU reverts c18's answer-round rewrite and v9/v10 wins. Only the capture
#20 contract is ported onto the c18 master; c18's status-closes-round,
give-up-with-help, `spokenList` ranges, soft-c `circuit`, short report and
question-never-executes wins are preserved.

**Dead-mic fix (PORT-SPEC §§7, 10).**
- `siri/sound_cues.dart`: NEW `SiriCue.awaitAnswer` — a distinct rising
  cue announcing the answer round.
- `siri/siri_session.dart`: `onSpeechFinished` after a clarify emits
  `[awaitAnswer]` (was `[]`); every NEW clarify question re-arms the
  follow-up window extension (`_answerExtensions = 0`).
- `siri/siri_runtime.dart` + `voice_screen.dart`: `react()` fires
  `onAwaitAnswer` on that cue → the surface calls
  `_startListening(keepQuestion: true)` (`CaptureOwner.answer`) immediately;
  the clarify line is spoken through `siriRuntime.speak` so `finishSpeech`
  emits the cue. The double-start race is the arbiter's job (a suppressed
  junior request never kills the live capture), so the cue is never muted.

**Two devices at once (PORT-SPEC §14).**
- `nlu_v4/grammar.dart`: `resolveDeviceList` — `turn on socket two and
  light three`, `turn off light two and four`, `socket two light three`
  (separator optional after filler stripping), elided `light two and four`,
  and question lists (`is socket two and light three on`, answered, never
  executed). Gated on plain number words so the capture-#16 trailing-digit
  correction (`socket to 7` → Socket 7 only) is untouched.
- `nlu_v4/clarification.dart`: list answers resolve a which-one round
  (`socket two and three` with a carried action), a bare action resolves
  the whole pending list, bare `turn on` passes the new-topic guard, a
  power verb + a DIFFERENT class is a mind change (`turn on socket` during
  a Light round → "Which socket?"), and a question about another device is
  an interjection (costs a miss, round survives).
- `assistant/robi_assistant.dart`: list confirmations in mention order —
  `Socket 2 and Light 3 on.` (≤3), sorted natural preview beyond.

**Bias phrases.** `robiBiasPhrases` default budget 512 (the deployed app
already runs 518); same-class pair forms (`socket two and three`,
`light two and four`) plus a cross-class exemplar.

**Recorder icon (complaint 2).** `VoiceEntryPolicy` (§17.17) already gates
the dock and wake `open_voice` on pre-auth routes; the native login /
onboarding screens carry no mic button in this repo.

**Verification.** 36 pure-Dart repo test files pass (15 capture #20 chain
rows + 15 multi-device rows; 4 legacy cue/wording/interjection pins
re-pinned with the capture #20 reason); analyzer clean on changed files.
Capture #21 must show an `awaitAnswer` cue after every clarify line, a
capture opening within ~1 s, and completed two-device chains.

### 17.19 Assistant v11.1 — capture #21: the answer round finally completes

The customer recorded capture #21 on the v11 build (16:26–16:35, 37
utterances, 23 execute / 15 clarify / 10 respond, 0 crashes, 518 bias
phrases). The v11 dead-mic fix verified in **headless** mode: background
wake detected (`wake: native says background — running headless`), clarify
reply spoke, `SiriCue.awaitAnswer` fired and `CaptureOwner.answer` opened
the mic by itself (16:32:10). Multi-device lists executed (`Light 3 + Light
4`, `Light 15 + Light 7`). Three chain breaks remained:

- 16:28:41 — `light 15` asked `Light 15 — on, off, or status?`; the answer
  `on light 15` came back GLUED as `online 15` and the round re-asked.
- 16:29:31 — `turn off light 15 in the light 7` (`and the` heard as
  `in the`) executed `[Light 7]` only; Light 15 was silently dropped.
- 16:34:12 — `turn on light` → `Which light?` → `Nightfall` (`light four`
  in one word) re-asked and the customer gave up.

Ported from the updated `robi-assistant-v11` package onto the c18/v11
master (only the capture #21 deltas; package-lineage reverts ignored):

**Glued answers (answer-round only).**
- `nlu_v4/clarification.dart`: closed `_answerSquishes` table expands
  inside an open round — `online` → `on`, `offline` → `off`, `nightfall`
  → `night + four` — applied to both the raw and normalised tokens before
  any round branch. `online 15` → `Light 15 on.`; `Nightfall` in a
  Which-light round → `Light 4 on.`. Outside a round the table never runs,
  so no command surface changes. `nightfall` became a real answer, so the
  two legacy noise-word tests now use `banana`.

**Glued list connector.**
- `nlu_v4/grammar.dart`: `in` joins the list separators (`and`, `also`,
  `plus`, `with`) and a following `the` is skipped — `light 15 in the
  light 7` → `Light 15 and Light 7 off.` A continuation still requires a
  real device (`in the kitchen` ends the list at the light).

**Wrong-class interjection in a which-one round.**
- `nlu_v4/clarification.dart`: a question naming a device outside the
  pending candidates (`he's like three on` during `Which socket?`) is an
  interjection (costs a miss, round survives) instead of clearing the
  round. The c18 contract stays: a state question about the PENDING device
  in an `on, off, or status?` round answers the state and closes the round;
  bare `status` closes the round.

**Screen-mode `awaitAnswer` (capture #21 16:28:34).**
- `siri/siri_runtime.dart` + `voice_screen.dart`: the screen path answers
  through `handleSiri`, so the `SiriSession` never saw a clarify turn and
  `onSpeechFinished` carried no cue (the whole capture had one `awaitAnswer`
  row, from headless). `speak(text, awaiting: true)` now announces the
  answer round itself when the session reaction has no `awaitAnswer` —
  `react()` logs the cue and fires `onAwaitAnswer` → `_startListening(
  keepQuestion: true)` (`CaptureOwner.answer`) at speech finish, in screen
  mode too.

**Verification.** 37 pure-Dart repo test files pass (20 new capture #21
chain rows in `test/features/robi/capture21/capture21_chains_test.dart`;
the same-device guard-rail row re-pinned to the c18 close-round contract);
analyzer clean on changed files.

**Capture #22 — what to measure on the phone.** An `awaitAnswer` cue row
after every clarify line in SCREEN mode too (capture #21 16:28:34 had only
`listenEnd`), `online 15` → `Light 15 on.`, `Nightfall` → `Light 4 on.`,
`turn off light 15 in the light 7` → both off, and a capture opening within
~1 s of the clarify TTS in both modes.

### 17.20 Capture #22 — the "audio dropped" prompt and the dock's silent question

The customer recorded capture #22 on the v11.1 build (18:53–19:02, 15
utterances, 0 crashes). Two defects, both in the app layer, neither in
the v11.1 NLU:

**1. A silent window was counted as a recogniser fault (19:01:55 → 19:02:00).**
The wake session got `client (5)` (a real client-side fault, asrError #1,
restart + re-listen), then the re-listened window ended with `no-match (7)`
— nothing was said. `onDone` classified any non-null `onError` as
`WakeOutcome.asrError`, so the empty window became "recogniser error #2"
and the policy spoke *"I heard you, but the audio dropped. Please say it
again."* to a customer who had simply paused.
- `asr/asr_session.dart`: `isSilentAsrError(code)` — `noMatch` (7) and
  `speechTimeout` (6) are silence, not audio faults.
- `core/voice/robi_wake_listener.dart` (headless) and
  `features/voice/voice_screen.dart` (screen wake session): a silent error
  classifies as `WakeOutcome.miss` — sensitivity ladder only, no audio
  session restart, no "audio dropped" line.

**2. The dock never spoke a clarification question (all 15 rows).**
Every clarify outcome (`socket for` → "Socket 4 — on, off, or status?",
`turn on socket 586` → "I don't have a Socket 586…", `all socket` →
"Which one — Socket 2 to Socket 8?") arrived at `voice_dock_button._run`
with `intent.isUnknown == true` (a clarify carries `VoiceAction.unknown`)
and `awaitingAnswer == true`. The dock treated `intent.isUnknown` as a
parse failure: it showed the fallback line in a snackbar, spoke nothing,
and never called `speak()` — so no `tts` row, no `awaitAnswer` cue, no
answer round, and the customer re-held the mic every time.
- `features/voice/voice_dock_button.dart`: `awaitingAnswer` makes the
  message speakable; the question is spoken and
  `siriRuntime.speak(line, awaiting: true)` emits `awaitAnswer` at speech
  finish (the same contract `voice_screen._applyOutcome` has).
  Rejections (unknown, not awaiting) keep the fallback snackbar and stay
  silent.

**Verification.** `isSilentAsrError` + wake-policy pin in
`asr/asr_session_test.dart` (a silent window after a `client (5)` fault
never speaks the audio-dropped line and does not restart the session).

**3. The headless watchdog counted as a recogniser fault (capture #23,
19:49:53 → 19:51:55, four times).** After the #136 fix, capture #23 still
spoke "I heard you, but the audio dropped. Please say it again." — from a
different path: a background wake where the customer said nothing after
"Hey Robi" produced NO recogniser callback at all for 18 s, so the
headless watchdog fired, and the watchdog recorded every timeout as
`WakeOutcome.asrError` unconditionally ("a timeout is a recogniser fault").
Timeouts #2 and #4 hit `asrErrorPromptAfter` and spoke the line.
- `core/voice/robi_wake_listener.dart` watchdog: a timeout with NO
  recogniser error (`asrError == null`) or a silent error code is a
  `WakeOutcome.miss` — sensitivity ladder only, no "audio dropped" line;
  a timeout that follows a real error code keeps the fault classification.

### 17.21 Capture #23 follow-ups — "all lights/sockets" never switched, dock visible pre-auth

**1. Whole-class group commands said "On: N devices." and switched nothing.**
Capture #23 19:52:03 `turn on all light` → "On: 15 devices.", 19:52:11
`turn on all socket` → "On: 7 devices." — both `stage: execute 0ms`, no
`exec:` row. The v4 assistant returns `VoiceAction.turnOnGroup` with the
resolved members in `devices` and NO named `deviceGroup`; the executor's
group branch required `deviceGroup` and rejected with "I didn't catch which
group.", and `handle_utterance` replaced the rejection with the
assistant's spoken count — so the customer heard the count and nothing
switched.
- `application/command_executor.dart`: `turnOnGroup` / `turnOffGroup`
  with `deviceGroup == null` act on `intent.devices` through the same
  offline-tolerant `sendOrQueue` loop as a single target (Power param per
  device, snapshot patched, params invalidated when WS is up, `exec:` row
  `class target(s) sent=… queued=…`). Named user groups keep the group
  path.

**2. The mic dock was never hidden on login / onboarding.**
`VoiceDockHost` read the current route with `GoRouter.maybeOf(context)` —
but the dock sits in `MaterialApp.router`'s `builder`, ABOVE the Router's
`InheritedGoRouter`, so `maybeOf` was always null, `_path` stayed `'/'`,
and the `_hiddenRoutes` / `VoiceEntryPolicy` gate never matched: the mic
icon showed on `/login`, `/onboarding` and `/splash` too.
- `features/voice/voice_dock_button.dart`: read the router from
  `appRouterProvider` (the same instance the app routes with), attach the
  delegate listener, and derive the path from
  `currentConfiguration.uri.path` (`''` → `'/'`). The dock now hides on
  `/login`, `/register`, `/onboarding`, `/splash`, `/provisioning`,
  `/voice*` and any pre-auth prefix.

### 17.22 Capture #24 — the socket class includes `Tv soket`

Capture #24 (20:20–20:30, 25 utterances, 0 crashes, 0 "audio dropped"
prompts, 11 `awaitAnswer` cues) confirmed whole-class execution works
(`exec: On class target(s) sent=7` on `turn on all socket`). One class
membership defect remained — the customer: *"when I say turn on/off all
socket the assistant skips Tv soket"*. Class membership matched only the
FIRST word of a device name, so `Tv soket` (`soket`, class word second)
never belonged to `socket` and `bedroom light` never belonged to `light`.
And at 20:25:20, with `Which light?` open, the customer's
`turn on all socket` switched **15 lights** (`sent=15`): an `all` answer in
a round ignored the class named in the answer and used the round's class.

- `nlu_v4/grammar.dart`: `classGroupMembers(home, cls)` — a device belongs
  to a group class when a non-number name token is the class word OR its
  phonetic key matches (`soket` = `skt` = `socket`). Both group-execute
  branches use it: `turn on/off all socket` → **8 sockets** (Socket 2–8 +
  `Tv soket`), `turn on/off all light(s)` → **16 lights** (Light 2–16 +
  `bedroom light`). The "Which one?" option list keeps the numbered range
  (`Socket 2 to Socket 8`).
- `nlu_v4/clarification.dart`: `_allTarget` returns `classGroupMembers` for
  the round's class (or the class named in the answer). In a which-one
  round, `all <otherClass>` (named in the RAW tokens — `okay 7` normalises
  to `socket 7` and must NOT read as a mind change) is handled as a class
  change: an explicit on/off word switches THAT class's members; no on/off
  word returns the utterance as a new topic instead of guessing.
- Tests: new `capture24/capture24_class_test.dart` (6 rows); legacy size
  pins for executed groups re-pinned with the capture #24 reason
  (`turn on all sockets` 7→8, `all lights` 15→16 in capture7/capture13/
  capture18/clarification tests, `turn off all sockets` list in
  safety_test).

### 17.23 Capture #25 — a light's status comes from the feedback circuit, not the relay

The customer recorded capture #25 on master `606983a` (12:56–13:05, 22
utterances, 0 crashes, 0 "audio dropped", 8 `awaitAnswer` cues). It confirmed
the `Tv soket` class fix (`turn on/off all socket` → `sent=8` including
`Tv soket`; `all socket` in a `Which socket?` round → `sent=8`; whole-home
`sent=24`), and the dock/headless `awaitAnswer` contract. One defect remained,
which the customer stated as a hardware rule: *"to get my light status must
take the status from the feedback circuit, not from relay state like socket
devices"* — *"when I ask him tell me my home/ device status, I got wrong
answer"*.

**Root cause (firmware / backend split).** `_liveV4Home` in
`application/handle_utterance.dart` read `stateOf(p.lastValue) ??
stateOf(p.reportedValue)` — the desired/commanded relay state first — for every
device. That is right for **sockets** (`Socket 1`..`Socket 8`, channels 8-15):
`input_monitor_ac_channel` returns false for them (no AC sense line), so
`Power` is just the relay state, `writeParamsInternal` writes ONLY `last_value`
on a command, and the board's `params/local` echo can lag ~30 s (capture #17
fixed status freshness by preferring `lastValue`). It is WRONG for **lights**
(`Light 1`..`Light 16`, channels 0-7 and 16-23): `input_monitor.c`
`sync_light_param` reads the AC feedback circuit every second and publishes
`params/local`, which `handleParamsLocal` records as `reported_value` ("source
of truth, from the feedback circuit"). Immediately after a command,
`last_value` claims the commanded relay state while `reported_value` is the
actual sensed lamp state — so a lamp that never energised (blown bulb, live
wall switch, relay fault) was reported ON.

**Fix.**
- New pure-Dart `nlu_v4/status_power.dart` `statusPowerState({deviceName,
  lastValue, reportedValue})`: lights (`deviceName` starts with `light`, case
  insensitive) read `stateOf(reportedValue) ?? stateOf(lastValue)` — feedback
  circuit first, falling back to `lastValue` only when the board has not
  reported yet; sockets and all other devices keep capture #17's
  `stateOf(lastValue) ?? stateOf(reportedValue)`. Classification uses the
  hardware `deviceName` (`Light N` / `Socket N`), never the user's
  `displayName`, so a rename cannot change the source of truth.
- `_liveV4Home` now calls `statusPowerState` with `d.deviceName`, `p.lastValue`,
  `p.reportedValue`.
- Tests: `nlu_v4/status_power_test.dart` (10 rows covering commanded-vs-feedback
  divergence both ways, display-name independence, capture #17 socket relay
  contract, JSONB value coercion, null fallback).

**Capture #26 — what to measure.** Command a light ON whose circuit is open
(or flip a wall switch), then `tell me my device status`: the light must be
reported from the feedback circuit (OFF / actual sensed state), not the
commanded relay state. Sockets (`turn on socket 5` → immediate status) must
still report ON from `last_value` before the board's ~30 s `params/local` echo.
