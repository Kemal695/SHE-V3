# Diagnostics — "14 devices on a Free plan, and scheduling still works"

Read this first. It answers three questions with the code as merged on master (`00ec53c`, SEC-06 enforce live):

1. Which plan are you actually on?
2. Why do you have 14 devices if Free allows 5?
3. Why did scheduling "work" — and is anything actually broken?

---

## 1. What the catalog says (plan_free v2, the published Free tier)

| Key | Free value | Meaning |
|---|---|---|
| `devices.total` | **5** | max paired devices per customer |
| `automations.max_rules` | **0** | server automation rules: none (removed 2026-11-29) |
| `automations.schedules` | **false** | SCHEDULE triggers: not included |
| `scenes.max_scenes` | 2 | |
| `members.max_members` | 2 | |
| `homes.max_homes` | 1 | |
| `energy.basic_monitoring` | absent | not in the Free plan at all |
| `voice.wake_word`, `voice.background_listening`, `voice.custom_commands` | absent | |

## 2. Why you have 14 devices — nothing is broken

Enforcement is a **gate on creation**, not a retroactive purge. All 14 devices were paired **before** SEC-06 went live (merged 2026-12-04). Deleting a customer's paired devices because a limit shipped later would be the hostile behavior, so the design is:

- existing devices keep working,
- the plan card shows `14 / 5` (over the limit, with the lock reason),
- the **next claim attempt** gets the in-app upsell sheet and a 403 `ENTITLEMENT_LOCKED` from the backend.

This is the intended behavior. The number you should watch is: can a **15th** device be claimed? It must not.

## 3. Why scheduling "worked" — which scheduling did you test?

There are two completely different features that both look like "scheduling a device":

| Path | Where it runs | Gated? |
|---|---|---|
| **Server automation rule** (Automations tab → rule with a SCHEDULE trigger) | backend | **Yes** — `automations.schedules` false + `max_rules` 0 on Free → 403 |
| **Local schedule** (Local mode → schedules) | **the board itself**, over LAN, works offline | **No server gate possible** — the board is authoritative offline; the server only mirrors what the board reports |

If you created a **local** schedule: that is by design ungated server-side — the board runs it with no internet, so the backend cannot veto it. This is not an entitlements bug; it is the offline-first architecture. Today's patch adds the missing **app-side advisory gate** (same upsell sheet as every other creation flow) so a signed-in Free user gets the "Schedules aren't in your plan" sheet instead of a silent success. Signed-out/offline use stays open — that is the local-first promise.

If you created a **server** rule with a schedule trigger and it succeeded, then enforcement is not actually running on your backend. Run the diagnostic below.

## 4. The 60-second diagnostic (run where the backend runs)

```bash
TOKEN="<your access token>"   # the app's token, or login once and copy it

# A. What plan does the engine say I am on? What are my limits and usage?
curl -s -H "Authorization: Bearer $TOKEN" \
  http://localhost:8080/api/v3/me/entitlements | python3 -m json.tool
```

Read the output against this table:

| What you see | What it means | Fix |
|---|---|---|
| no `plan` block at all | backend jar predates SEC-06 (`8629852`) | rebuild + redeploy the backend from master |
| `plan.isFree: true`, `plan.effectiveTier: "FREE"` | you are on Free — 14 devices are grandfathered, next claim must 403 | expected; nothing to fix |
| `plan.effectiveTier: "PREMIUM"` (or any paid tier) | your account resolves to a paid plan — subscription row or tenant plan | that is why everything works; check `subscriptions` / `tenants.plan` for this user |
| `data[?].key == "devices.total"` → `used: 14, limit: 5` | usage counter sees all 14 | expected; over-limit display |
| `grants` array non-empty | someone granted you overrides/campaigns | each grant says who/why/until-when |

Then confirm enforcement is live:

```bash
# B. Try to create ONE server automation rule as this (Free) user — must be 403
curl -s -o /dev/null -w "%{http_code}\n" -X POST \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  http://localhost:8080/api/v3/automations \
  -d '{"homeId":"<home-uuid>","name":"probe","trigger":{"type":"SCHEDULE","hour":7,"minute":0,"daysMask":127},"actions":[{"nodeId":"<node-uuid>","relay":1,"on":true}]}'
# 403 = enforcing. 200/201 = NOT enforcing.
```

If B returns 200, check the environment of the running backend:

```bash
# C. Per-point mode overrides — anything set here wins over the enforce default
env | grep ENT_CHECK_          # empty or all =enforce is correct
# and confirm the jar is post-#74: the /me response above must contain "grants"
```

## 5. What was fixed/added today (so the answer changes)

- **Local schedules & scenes** now have the app-side advisory gate — a Free user gets the upsell sheet instead of an ungated creation.
- **Plan card** now shows **active bonuses** (support grants and campaign giveaways with expiry), so "which plan am I on" is answered on the phone, not only via curl.
- **Admin console** got the giveaway layer: a Giveaways page (campaigns with benefit packages, windows, enrollment) and a friendlier override modal (plain-language operations, expiry presets for every operation, a before → after preview).
- Backend: campaign admin API + `grants` on `/me/entitlements` and the admin customer snapshot.

## 6. The one command to run right now

If you only do one thing: open **More → top of the list** on the phone. The plan card tells you the plan, the usage (`14 / 5`), and any active bonuses in one glance. If the card is missing entirely, section 4's row 1 applies: the backend build predates the plan block.
