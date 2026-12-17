# Robi live capture post-mortem — 2026-12-17

Two capture sessions on the phone (`192.168.1.11:37377`, release APK built
16:18, local backend): 13 recogniser results, **2 executed correctly, 1
executed wrongly, 10 rejected**. This document maps every row to its root
cause in the code and to the fix and test that pin it. The phrase shapes were
added to the trial corpus as `en-041`..`en-046`.

The captures are the first measured data from §5 of the rebuild blueprint, and
they say the same thing the blueprint predicted: the dialogue layer from PR
#107 works (clarifications, undo, previews all behaved); the failures were in
the recogniser's vocabulary and the grammar's acceptance — the exact layers
this series fixes.

## Capture 1 (16:38)

| # | Said | Heard | Before | Root cause |
|---|---|---|---|---|
| 1 | turn on the bedroom light | bedroom light | reject | ASR dropped the verb; the recogniser never saw the name (bias bug, fix 1) and the grammar rejected a bare name (fix 2) |
| 2 | bedroom light on | bedroom light on | **execute** 0.82 | worked — the shape the grammar knows |
| 3 | socket three on | it's okay three on | reject | the word "socket" never reached the recogniser (fix 1) and the leftover confusion is rewritten (fix 4) |
| 4 | socket three on | so get three | reject | same, alias "so get" (fix 4) |

## Capture 2 (16:44)

Capture 2 records only the recogniser output (no expected column); its own
note attributes the confusion rows to repeated "socket three on" attempts.

| # | Heard | Before | Root cause |
|---|---|---|---|
| 1 | sockets to | **execute setBrightness 70%** | false positive: "to" read as a level marker with no level, default 70 applied (fix 3) |
| 2 | socket three | reject | heard perfectly; grammar demanded a verb (fix 2) |
| 3 | it's okay to | reject | confusion alias (fixes 1 + 4) |
| 4 | it's a good one | reject | confusion alias (fix 4) |
| 5 | (no match) | reject | recogniser produced nothing — nothing to fix below the engine |
| 6 | 81 | reject | out-of-range number; correctly refused, stays refused |
| 7 | turn on socket | **execute** 0.85 | worked — the only phrase shape the old bias list actually contained |
| 8 | okay five | reject | confusion alias (fixes 1 + 4) |
| 9 | it's okay at 5:00 | reject | confusion alias with "at" (fix 4) |

## The four root causes and their fixes

### 1. The bias list never contained the names (data layer)

`biasPhrases()` inserted 68 fixed-order sentences and called `.take(48)`.
Insertion order was verb-first only, so the cap silently kept the first 48
verb-first shapes and cut **everything else**: every personalised name added
by `addBiasPhrases()`, all `turn off light N`, all group sentences, and every
device-first shape. The recogniser literally never saw "socket three on" or
"bedroom light" — which is why row 7 ("turn on socket", a biased shape) was
heard perfectly while the same words in another order became "it's okay".

**Fix:** selection under the 48-entry cap is now a priority queue — bare home
names, then name + trailing polarity, then group sentences, then verb-first.
Tests: `test/bias_phrases_test.dart`.

### 2. A bare device name was a rejection (grammar + dialogue)

"socket three" and "bedroom light" were recognised perfectly and still
rejected: a bare name carries no verb, and the grammar required one.

**Fix:** the NLU surfaces a confident, unambiguous bare-device match; the
safety policy turns it into a clarification — "Socket 3 — on or off?" — and a
one-word answer ("on", "off", "open", "close", አብር, አጥፋ) fills the action
slot. A bare name is never executed directly. Tests:
`test/bare_device_clarification_test.dart`.

### 3. "sockets to" executed a brightness change nobody asked for (parser)

The recogniser wrote "sockets to" (capture 2, row 1 — the report records no
expected text for this row; the parse landed on Socket 2 via the
"to" = "two" homophone, so a socket was being named). Whatever was said, the
brightness branch treated "to" as an explicit-level marker, found no level,
and silently defaulted to 70 — executing "set Socket 2 to 70%" at 0.80
confidence. This was the only wrong EXECUTION in the captures, and worse than
a rejection.

**Fix:** the explicit-level branch requires a number that actually parses;
levels can also be spoken as words ("fifty", "seventy five"). Tests:
`test/brightness_gate_test.dart`.

### 4. The recogniser's "socket" confusions (normalisation)

The recogniser's language model replaced "socket" with ordinary English:
"it's okay", "so get", "okay", "a good", plus "at" between the confusion and
the number ("okay at 5:00"). The grammar had nothing to match. Capture 1
proves the pairing — expected "socket three on", heard "it's okay three on"
and "so get three".

**Fix:** `normalizeAsrConfusions()` rewrites the evidence-based confusion runs
to "socket" — only when a number follows and only in a command shape, so
ordinary speech ("it's okay I'll do it later", "a good movie") is never
touched. The rewrite targets the number the engine WROTE, the only signal
the parser has; when the engine changed the number too, the outcome is a
bare-name on/off question — one word to correct, never a direct execution.
Wired before verb/device/group detection, Latin path only. Tests:
`test/asr_confusion_alias_test.dart`.

## What is NOT claimed

- On-device recognition accuracy is still unmeasured. The bias and alias fixes
  are validated by unit tests on the exact captured strings; the corpus rows
  `en-041`..`en-046` exist to measure the real first-attempt rate with the
  trial kit (§5) before any external claim.
- The alias table is deliberately closed: new confusions get a new capture
  row and a new entry with a citation, not a broader guess.
- Capture row 2-6 ("81") and row 2-5 (no match) are unchanged behaviour: an
  out-of-range number and an empty recognition are correctly refused.
