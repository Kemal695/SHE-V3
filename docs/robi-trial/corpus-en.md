# Robi first-attempt trial — English corpus (64 commands)

Use the IDs below as `utterance_id` in the trial log. **Never log the raw
utterance text** — the corpus file is the only place a phrase is written down.

## Single devices (en-001 .. en-008)

- `en-001` — turn on the bedroom light
- `en-002` — turn off socket two
- `en-003` — dim the living room light to forty percent
- `en-004` — set the kitchen light to warm white
- `en-005` — toggle the fan
- `en-006` — switch on the TV socket
- `en-007` — turn off Light 7
- `en-008` — brighten the bedroom light

## Multi-device lists (en-009 .. en-014)

- `en-009` — turn on the bedroom light and socket two
- `en-010` — turn off all the lights
- `en-011` — turn on Light 2, Light 3 and Light 4
- `en-012` — switch off the TV and the fan
- `en-013` — turn on the kitchen and hallway lights
- `en-014` — turn off everything

## Groups (en-015 .. en-018)

- `en-015` — turn on the upstairs group
- `en-016` — turn off the lights group
- `en-017` — activate the movie group
- `en-018` — set the ground floor group to fifty percent

## Scenes (en-019 .. en-022)

- `en-019` — run movie night
- `en-020` — activate good morning
- `en-021` — start the evening scene
- `en-022` — stop the current scene

## Automations (en-023 .. en-026)

- `en-023` — create an automation to turn on the bedroom light at eighteen oh five on weekdays
- `en-024` — list my automations
- `en-025` — pause the morning automation
- `en-026` — delete the test automation

## State questions (en-027 .. en-030)

- `en-027` — is the bedroom light on?
- `en-028` — what is the temperature in the living room?
- `en-029` — how many devices are on?
- `en-030` — which lights are off?

## Brightness and corrections (en-031 .. en-035)

- `en-031` — make it darker in here
- `en-032` — set it to thirty percent
- `en-033` — no, turn it off
- `en-034` — the second one
- `en-035` — Light 1

## Deliberately unusual phrasings (en-036 .. en-040)

- `en-036` — bedroom
- `en-037` — could you kill the hallway light?
- `en-038` — I want the socket off
- `en-039` — give me some light
- `en-040` — sort the lights out

## Shapes from the live capture 2026-12-17 (en-041 .. en-046)

Every shape below failed on the phone before the capture post-mortem fixes
(see `docs/robi-capture-analysis-2026-12-17.md`). Device-first phrasing with
spoken numbers, bare names, and the one-word answer are the forms the user
actually said when verb-first phrasing failed.

- `en-041` — socket three on
- `en-042` — socket five on
- `en-043` — socket three
- `en-044` — bedroom light
- `en-045` — socket two
- `en-046` — on  *(the answer to "socket three — on or off?"; say `en-043` first, wait for the question, then say this)*

## NLU v4 additions (en-047 .. en-052)

From capture #3 and the v4 port spec. `en-051` and `en-052` are deliberately
non-canonical spellings: they measure phonetic rescue, not ASR accuracy.

- `en-047` — tell me which device is on  *(full report: on devices only)*
- `en-048` — tell me which devices  *(full report)*
- `en-049` — tell me all my device status  *(full report)*
- `en-050` — is there anything else  *(capabilities answer)*
- `en-051` — sock it three on  *(turn on Socket 3, phonetic-rescue tagged)*
- `en-052` — also gat to on  *(turn on Socket 2, unseen variant, phonetic-rescue tagged)*

## Capture #4 additions (en-053 .. en-058)

From the first v4 APK capture (2026-12-17 20:19-20:22, 19 results) and the
PR #114 wiring fixes. `en-053`..`en-055` are whole-home status questions that
the legacy parser used to answer about one device at 0.60 confidence;
`en-057` is heavy distortion that must become a question, never an action.

- `en-053` — tell me my home status  *(full report, every device named)*
- `en-054` — all device status  *(full report)*
- `en-055` — is socket three on  *(answer: Socket 3 is on/off — never a toggle)*
- `en-056` — socket two  *(bare; after "on or off?" say `en-046` — slot-filling completes)*
- `en-057` — no it's okay three it's okay  *(heavy distortion: "Socket 3 — on or off?" question)*
- `en-058` — hey siri  *(noise probe: greeting/no action — NEVER a toggle)*

## Capture #5 additions (en-059 .. en-064)

From the NLU v4.1 capture (2026-12-17 21:42-21:47, 15 parsed results + 1
recognizer error) and the PR #116 fixes. `en-059` and `en-064` are the
recogniser-dropped-"us" variants; `en-060`..`en-062` were NOT exercised in
capture #5 and stay unverified on-device; `en-063` is the regression pair for
the stale-snapshot report bug (turn on, then ask — the report must name the
device that was just turned on).

- `en-059` — tell me my home stats  *(full report; ASR dropped "us" from "status")*
- `en-060` — is socket three on  *(answer: Socket 3 is on/off — never a toggle)*
- `en-061` — socket two  *(bare; after "on or off?" say `en-046` — slot-filling completes)*
- `en-062` — hey siri  *(noise probe: greeting/no action — NEVER a toggle)*
- `en-063` — turn on socket 2, then tell me my home status  *(freshness pair: the report MUST name Socket 2 as on)*
- `en-064` — all device stats  *(full report; stats variant)*
