# Robi first-attempt trial — runbook

This is the measurement plan from `Robi-Voice-Research-and-Rebuild-Blueprint.pdf`
§5. It is a **human trial**, not a unit test: the code cannot produce these
numbers on its own. Nothing here should be reported as a result until the trial
has actually been run.

## Targets (proposed, not results)

| Metric | Definition | Target |
|---|---|---|
| First-attempt understanding | Share of corpus commands resolved and executed without a clarification or a repeat | >= 85% |
| Clarification completion | Share of clarification prompts the speaker answered successfully | record baseline |
| Latency | End-to-end from mic release to completed action, p50 / p95 | record baseline |

## What you need before starting

1. **Three phones** with the app installed, and **five speakers** — at least two
   who are not on the product team. Android re-randomises the wireless-debugging
   port between sessions: run `docs/robi-trial/adb-trial-connect.sh <phone-ip>`
   (or with no argument to discover paired phones via mDNS) before each session;
   see the script header for one-time `adb tcpip 5555` / pairing setup.
2. **A fluent Amharic speaker** to review `corpus-am.md`. Until they sign it off,
   the Amharic corpus is provisional and no Amharic number may be published.
3. **Four builds** for a clean comparison, all using the same API/WS endpoints:
   - `baseline`: commit `c53f29e` (the merge of PR #106 — the exact parent
     the #107 series applied onto), built **as-is**: `BIAS_ENABLED` ships
     `false` there, and that off state is the honest "before" the audit
     recorded. Do not flip the flag on the baseline build;
   - `new-bias-on`: current master, `BIAS_ENABLED = true`;
   - `new-bias-off`: current master, `BIAS_ENABLED = false` (edit
     `mobile/android/app/src/main/kotlin/et/she/v3/she_mobile/RobiSpeech.kt`
     and rebuild);
   - optional `new-semantic`: same as `new-bias-on` with
     `SHE_ASSISTANT_LLM_API_KEY` set on the backend, to measure the fallback.
     The trial account must hold the `voice.advanced_interpretation`
     entitlement — the client and the server both gate the fallback on it,
     so without the plan this leg measures nothing.
   Build with the same `--dart-define` values you use for the release APK. Keep
   the exact APK hashes in the log header.
4. A home whose names match the corpus: Bedroom light, Socket 2, Light 1-7 —
   two of them on different boards with overlapping names, to force a
   two-candidate clarification — the fan, the TV socket, a working temperature
   reading in the living room, the upstairs / lights / movie / ground-floor
   groups, the movie-night, good-morning and evening scenes, and the morning
   and test automations. Renames made for the trial are fine.

## Running a trial

1. Use a fixed, rotated assignment so no speaker always goes first and every
   build lands on every phone. Do not let a speaker see another speaker's
   results.

   | Speaker | Build order | Phone per build, in order |
   |---|---|---|
   | S1 | baseline, new-bias-on, new-bias-off, new-semantic | P1, P2, P3, P1 |
   | S2 | new-bias-on, new-bias-off, new-semantic, baseline | P2, P3, P2, P3 |
   | S3 | new-bias-off, new-semantic, baseline, new-bias-on | P3, P1, P2, P1 |
   | S4 | new-semantic, baseline, new-bias-on, new-bias-off | P1, P2, P3, P2 |
   | S5 | new-bias-on, new-bias-off, new-semantic, baseline | P2, P1, P3, P1 |

   All four builds over the 80 phrases is ~320 utterances per speaker — plan
   about an hour per speaker, or split it into two sittings.
2. Read each corpus phrase **once**. If Robi asks a clarification, answer it
   naturally and record `clarification_requested` and `clarification_completed`.
   If it fails and the speaker repeats the phrase, record `repeat_needed`.
3. The correction phrases en-032..en-035 / am-032..am-035 are follow-ups, not
   openers. Say them only as an answer to a question Robi actually asked, with
   the same trigger on every build: follow en-031 with en-032 on the same room;
   answer a "Did you mean …?" confirmation with en-033; answer a two-candidate
   list (ask for a light whose name matches on two boards) with en-034 or
   en-035. If Robi asks nothing, log `executed: false`, `repeat_needed: false`
   and a "no context" note — never substitute a different phrase. On the
   baseline build these are expected to fail; that gap is the before/after
   signal, not a broken trial.
4. For every phrase, append one JSON line to the run log with the fields in
   `log-schema.json`. Use `utterance_id` — **never write the raw utterance text,
   the recogniser's full hypothesis strings, or any transcript** into the log.
   Store only `hypothesis_count`, `chosen_hypothesis_index`, parse result,
   decision, latency, and the fallback flag.
5. Reset the home to its known starting state between speakers (all devices
   back to the state recorded in the log header).

## Analysing

```bash
python docs/robi-trial/analyze_trial.py trial.jsonl --out trial-report.md
```

The script prints first-attempt rate, clarification completion, p50/p95 latency,
and breakdowns by build, bias setting, language, phone and speaker. Compare
`baseline` against `new-bias-on` first; the bias A/B comparison is secondary.
Do not average across different phones before checking per-phone numbers — a
bad microphone on one device changes the whole result.

## Privacy / guardrails

- No raw transcripts, no audio, no speaker names in the log; use `speaker_id`
  such as `S1` and `phone_id` such as `P1`.
- The semantic endpoint already logs model, latency and outcome but never the
  transcript. Keep that behaviour.
- A failed or unavailable semantic endpoint must be recorded as
  `fallback_used: false` with `semantic_unavailable: true`; the grammar path
  still counts as a trial result.

## After the trial

Only once the baseline numbers exist, start Phase 2 work from §6 of the
blueprint: streaming endpointing, barge-in, sentence-buffered TTS and reviewed
Amharic replies. Before that, these are unmeasured proposals, not features to
claim.
