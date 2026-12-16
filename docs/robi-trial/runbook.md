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
   who are not on the product team.
2. **A fluent Amharic speaker** to review `corpus-am.md`. Until they sign it off,
   the Amharic corpus is provisional and no Amharic number may be published.
3. **Four builds** for a clean comparison, all using the same API/WS endpoints:
   - `baseline`: commit `c53f29e` (before PR #107), bias enabled;
   - `new-bias-on`: current master, `BIAS_ENABLED = true`;
   - `new-bias-off`: current master, `BIAS_ENABLED = false` (edit
     `mobile/android/app/src/main/kotlin/et/she/v3/she_mobile/RobiSpeech.kt`
     and rebuild);
   - optional `new-semantic`: same as `new-bias-on` with
     `SHE_ASSISTANT_LLM_API_KEY` set on the backend, to measure the fallback.
   Build with the same `--dart-define` values you use for the release APK. Keep
   the exact APK hashes in the log header.
4. A device/home whose names match the corpus (Bedroom light, Socket 2, Light 7,
   the groups/scenes named in the corpus). Renames made for the trial are fine.

## Running a trial

1. Give each speaker a random, balanced order: half start with bias on, half
   with bias off; rotate phones so every phrase set is read on all three phones
   across the group. Do not let a speaker see another speaker's results.
2. Read each corpus phrase **once**. If Robi asks a clarification, answer it
   naturally and record `clarification_requested` and `clarification_completed`.
   If it fails and the speaker repeats the phrase, record `repeat_needed`.
3. For every phrase, append one JSON line to the run log with the fields in
   `log-schema.json`. Use `utterance_id` — **never write the raw utterance text,
   the recogniser's full hypothesis strings, or any transcript** into the log.
   Store only `hypothesis_count`, `chosen_hypothesis_index`, parse result,
   decision, latency, and the fallback flag.
4. Reset the home to its known starting state between speakers (all devices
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
