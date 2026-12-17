# Robi first-attempt trial — Amharic corpus (40 commands)

> **PROVISIONAL — NOT CANONICAL.** The product specification requires a fluent
> Amharic speaker to review every line before this corpus is used for measured
> results. The English glosses exist only so the reviewer can check intent;
> never log the utterance text itself. Use `am-001` .. `am-040` as
> `utterance_id`.

### Machine pre-pass — NOT a sign-off

These flags came from a mechanical review. They are prompts for the fluent
reviewer, not approved edits; the reviewer decides every line.

| ID | Flag | Suggestion for review |
|---|---|---|
| `am-001` | reads "accompany me" rather than "turn on"; other turn-ons use አብራ | የመኝታ ክፍል መብራት አብራ (or አብራልኝ) |
| `am-002` | verb-first plus `-ልኝ` and an explicit object is double-marked | ሶኬት ሁለትን አጥፋ |
| `am-005`, `am-012` | አድናቂ means "admirer", not the fan device | ፋን (commonly used) |
| `am-017`, `am-020` | register check for "activate" | አስጀምር — reviewer's call |
| `am-019` | አስኪያጅ is not a standard verb | የፊልም ምሽት አስጀምር |
| `am-021` | "scene" rendered as "show/performance" | match the product UI term — reviewer's call |
| `am-037` | as written says "could you kill **me**?" (`-ኝ` on the verb) | የመግቢያ መብራትን አጥፋ |

Register is mixed across the corpus (polite `-ልኝ` forms and plain imperatives);
normalising it helps both the recogniser and the reviewer.

## Single devices (am-001 .. am-008)

- `am-001` — አብረልኝ የመኝታ ክፍል መብራት (turn on the bedroom light)
- `am-002` — አጥፋልኝ ሶኬት ሁለት (turn off socket two)
- `am-003` — የሳሎን መብራትን ወደ አርባ በመቶ አዘጋጅ (set the living room light to 40 percent)
- `am-004` — የወጥ ቤት መብራትን ሞቅ ያለ ነጭ አድርግ (set the kitchen light to warm white)
- `am-005` — አድናቂውን ቀያይር (toggle the fan)
- `am-006` — የቲቪ ሶኬትን አብራ (switch on the TV socket)
- `am-007` — መብራት ሰባትን አጥፋ (turn off Light 7)
- `am-008` — የመኝታ ክፍል መብራትን አብራ (brighten the bedroom light)

## Multi-device lists (am-009 .. am-014)

- `am-009` — የመኝታ ክፍል መብራትን እና ሶኬት ሁለትን አብራ (turn on the bedroom light and socket two)
- `am-010` — ሁሉንም መብራቶች አጥፋ (turn off all the lights)
- `am-011` — መብራት ሁለት፣ ሶስት እና አራትን አብራ (turn on Light 2, Light 3 and Light 4)
- `am-012` — ቲቪውንና አድናቂውን አጥፋ (switch off the TV and the fan)
- `am-013` — የወጥ ቤትና የመግቢያ መብራቶችን አብራ (turn on the kitchen and hallway lights)
- `am-014` — ሁሉንም አጥፋ (turn off everything)

## Groups (am-015 .. am-018)

- `am-015` — የላይኛው ፎቅ ቡድን አብራ (turn on the upstairs group)
- `am-016` — የመብራቶች ቡድን አጥፋ (turn off the lights group)
- `am-017` — የፊልም ቡድን አንቃ (activate the movie group)
- `am-018` — የታችኛው ፎቅ ቡድንን ወደ ሃሳ በመቶ አዘጋጅ (set the ground floor group to 50 percent)

## Scenes (am-019 .. am-022)

- `am-019` — የፊልም ምሽት አስኪያጅ (run movie night)
- `am-020` — መልካሙ ጥዋት አንቃ (activate good morning)
- `am-021` — የማታ ትዕይንት ጀምር (start the evening scene)
- `am-022` — ያለውን ትዕይንት አቁም (stop the current scene)

## Automations (am-023 .. am-026)

- `am-023` — በሳምንቱ ቀናት 18:05 ላይ የመኝታ ክፍል መብራትን የሚያበራ አውቶሜሽን ፍጠር (create a weekday 18:05 automation)
- `am-024` — አውቶሜሽኖቼን ዘርዝር (list my automations)
- `am-025` — የጥዋት አውቶሜሽንን አስቁም (pause the morning automation)
- `am-026` — የሙከራ አውቶሜሽንን ሰርዝ (delete the test automation)

## State questions (am-027 .. am-030)

- `am-027` — የመኝታ ክፍል መብራት በርቷል? (is the bedroom light on?)
- `am-028` — በሳሎን ውስጥ ሙቀት ስንት ነው? (what is the temperature in the living room?)
- `am-029` — ስንት መሳሪያዎች በርተዋል? (how many devices are on?)
- `am-030` — የትኞቹ መብራቶች ጠፍተዋል? (which lights are off?)

## Brightness and corrections (am-031 .. am-035)

- `am-031` — እዚህ ጨለማ አድርግ (make it darker in here)
- `am-032` — ወደ ሰላሳ በመቶ አዘጋጅ (set it to thirty percent)
- `am-033` — አይ፣ አጥፋው (no, turn it off)
- `am-034` — ሁለተኛው (the second one)
- `am-035` — መብራት አንድ (Light 1)

## Deliberately unusual phrasings (am-036 .. am-040)

- `am-036` — መኝታ ክፍል (bedroom)
- `am-037` — የመግቢያ መብራትን ልትገድለኝ? (could you kill the hallway light?)
- `am-038` — ሶኬቱ እንዲጠፋ እፈልጋለሁ (I want the socket off)
- `am-039` — ትንሽ ብርሃን ስጠኝ (give me some light)
- `am-040` — መብራቶቹን አስተካክል (sort the lights out)
