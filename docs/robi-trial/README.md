# Robi first-attempt trial kit

Machine-readable preparation for the measurement plan in
`Robi-Voice-Research-and-Rebuild-Blueprint.pdf` §5. **No results are recorded
here yet.**

| File | Purpose |
|---|---|
| `runbook.md` | Who/what/when: 5 speakers, 3 phones, A/B bias crossover, builds, privacy rules |
| `corpus-en.md` | 40 English commands with stable `en-001` .. `en-040` IDs |
| `corpus-am.md` | 40 Amharic commands, **provisional until a fluent speaker signs off** |
| `log-schema.json` | Fields for each trial run; no raw transcript or hypothesis text |
| `analyze_trial.py` | Computes first-attempt rate, clarification completion, p50/p95 latency and breakdowns |
| `adb-trial-connect.sh` | Reconnects phones when Android re-randomises the wireless-debugging port; run it before each session |

Run header format: one `run-<id>.header.json` per session, containing
`run_id`, `start_utc`, `end_utc`, `speaker_id`, `phone_id`, `build`,
`apk_sha256`, `app_version`, `api_base_url` (host only), and
`semantic_key_present` (boolean, never the key). The log's `run_id` points to
this file.

Quick start:

```bash
python docs/robi-trial/analyze_trial.py trial.jsonl --out trial-report.md
```

The trial needs three phones, five speakers (two outside the product team) and
a fluent Amharic reviewer. Phase 2 work (streaming endpointing, barge-in,
sentence-buffered TTS) starts only after the baseline numbers exist.
