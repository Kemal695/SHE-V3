-- =============================================================================
-- SHE V3 — audit chain fork diagnosis (V55 reconciliation companion)
--
-- Companion to precheck-migrations.sql Section 3. That section tells you a
-- tenant's audit chain forked: two rows share (tenant_id, sequence_number)
-- with different created_at. This file tells you WHICH of the fork rows to
-- KEEP and which to ARCHIVE during reconciliation.
--
--   psql "$PROD_DATABASE_URL" -v ON_ERROR_STOP=1 -f docs/ops/diagnose-audit-forks.sql
--
-- Every statement is a read-only SELECT. Prefer a replica if you have one:
-- the prev_hash/hash joins below have no supporting index, so each one is a
-- scan (audit_log is large by design). This file DIAGNOSES; it does not
-- repair. Do the repair in a reviewed transaction and record it as a
-- SECURITY audit entry, per the runbook.
--
-- THE RULE — AND WHY THE NIGHTLY VERIFIER LOG IS MISLEADING HERE
-- A fork means two writers both chained from the same predecessor: both fork
-- rows carry the same prev_hash. The chain then continues through exactly
-- ONE of them — the fork row whose `hash` equals the next row's `prev_hash`.
--
--   KEEP the fork row a later row references (prev_hash = this hash).
--   ARCHIVE the fork row no later row references.
--
-- Do NOT go by the nightly verifier's SECURITY_ALERT line alone: it walks
-- each tenant ORDER BY sequence_number, created_at (ScheduledJobs, 03:00
-- UTC), so it flags the SECOND row in that order — which is normally the
-- LATER-created fork row, i.e. exactly the row the chain continues through
-- (AuditService chains the next entry from the latest created_at row). If
-- you delete the row the verifier flags, you orphan every row after it and
-- make the chain worse. The prev_hash linkage in Section B is the truth.
--
-- Expected output on clean data: Sections A–D all return ZERO rows.
-- =============================================================================

-- ── Section A: fork groups overview ─────────────────────────────────────────
-- One row per fork group. `rows_children` is how many fork rows the chain
-- continues through: 1 is the normal legacy-fork shape; 0 means the fork sits
-- at the head of the chain (nothing follows it yet); 2+ means a SPLIT chain —
-- two divergent continuations both still referenced, which needs manual
-- analysis, not simple archival.

WITH fork_rows AS (
    SELECT a.id, a.tenant_id, a.sequence_number, a.created_at,
           (SELECT count(*) FROM audit_log c
             WHERE c.tenant_id = a.tenant_id
               AND c.prev_hash = a.hash) AS children
    FROM audit_log a
    JOIN (SELECT tenant_id, sequence_number
            FROM audit_log
           WHERE sequence_number IS NOT NULL
           GROUP BY tenant_id, sequence_number
          HAVING count(*) > 1) g USING (tenant_id, sequence_number)
)
SELECT tenant_id,
       sequence_number,
       count(*)                                   AS fork_rows,
       min(created_at)                            AS first_row_at,
       max(created_at)                            AS last_row_at,
       count(*) FILTER (WHERE children > 0)       AS rows_children,
       (SELECT max(sequence_number) FROM audit_log t
         WHERE t.tenant_id = f.tenant_id)         AS tenant_max_seq,
       CASE WHEN count(*) FILTER (WHERE children > 0) = 0
              THEN 'FORK AT CHAIN HEAD — nothing follows the fork'
            WHEN count(*) FILTER (WHERE children > 0) > 1
              THEN 'SPLIT CHAIN — more than one fork row has children; manual analysis'
            ELSE NULL END                         AS warning
FROM fork_rows f
GROUP BY tenant_id, sequence_number
ORDER BY tenant_id, sequence_number;

-- ── Section B: verdict per fork row ─────────────────────────────────────────
-- The decision table. `children` = later rows whose prev_hash references this
-- row's hash. `backward_linked` = this row's prev_hash matches an existing
-- row's hash (both fork rows normally link backward to the same predecessor).
--
--   KEEP   — children > 0: the chain continues through this row.
--   ARCHIVE — children = 0 and a higher sequence exists in the tenant:
--            nothing references this row.
--   (tail) — children = 0 and this is the tenant's highest sequence: the
--            next audit write will chain from the LATEST created_at row of
--            the group (AuditService head rule), so keep that one and
--            archive the rest.

WITH fork_rows AS (
    SELECT a.id, a.tenant_id, a.sequence_number, a.created_at, a.hash,
           a.prev_hash, a.action, a.actor_type,
           (SELECT count(*) FROM audit_log c
             WHERE c.tenant_id = a.tenant_id
               AND c.prev_hash = a.hash) AS children,
           EXISTS (SELECT 1 FROM audit_log p
                    WHERE p.tenant_id = a.tenant_id
                      AND p.hash = a.prev_hash) AS backward_linked
    FROM audit_log a
    JOIN (SELECT tenant_id, sequence_number
            FROM audit_log
           WHERE sequence_number IS NOT NULL
           GROUP BY tenant_id, sequence_number
          HAVING count(*) > 1) g USING (tenant_id, sequence_number)
)
SELECT tenant_id,
       sequence_number,
       id,
       created_at,
       action,
       actor_type,
       children,
       backward_linked,
       CASE
         WHEN children > 0
           THEN 'KEEP — chain continues through this row'
         WHEN sequence_number < (SELECT max(sequence_number) FROM audit_log t
                                  WHERE t.tenant_id = f.tenant_id)
           THEN 'ARCHIVE — nothing references this row'
         ELSE 'TAIL FORK — keep the latest created_at row of this group, archive the rest'
       END AS verdict
FROM fork_rows f
ORDER BY tenant_id, sequence_number, created_at;

-- ── Section C: what the nightly verifier will log ──────────────────────────
-- Walks the same order as ScheduledJobs.verifyAuditLogHashChain
-- (ORDER BY sequence_number, created_at) over a window around each fork (one
-- row before it through one row after), so you can correlate these rows with
-- the 03:00 UTC SECURITY_ALERT log lines. verifier_link_ok = false is what
-- the verifier flags. Note how that flag lands on the row Section B says to
-- KEEP — that is expected, and the reason this file exists. The row BEFORE
-- the fork is shown for context only (link verdict NULL): its predecessor
-- lies outside the window and is not judged here.

WITH fork_groups AS (
    SELECT tenant_id, sequence_number
    FROM audit_log
    WHERE sequence_number IS NOT NULL
    GROUP BY tenant_id, sequence_number
    HAVING count(*) > 1
),
bounds AS (
    SELECT tenant_id,
           min(sequence_number) - 1 AS lo,
           min(sequence_number)     AS fork_min,
           max(sequence_number) + 1 AS hi
    FROM fork_groups
    GROUP BY tenant_id
)
SELECT a.tenant_id,
       a.sequence_number,
       a.created_at,
       a.id,
       a.action,
       CASE WHEN a.sequence_number >= b.fork_min
            THEN (a.prev_hash IS NOT DISTINCT FROM lag(a.hash) OVER w)
            ELSE NULL END                              AS verifier_link_ok,
       lag(a.id) OVER w                                AS previous_row_in_walk
FROM audit_log a
JOIN bounds b ON b.tenant_id = a.tenant_id
WHERE a.sequence_number BETWEEN b.lo AND b.hi
WINDOW w AS (PARTITION BY a.tenant_id
             ORDER BY COALESCE(a.sequence_number, 0), a.created_at)
ORDER BY a.tenant_id, COALESCE(a.sequence_number, 0), a.created_at;

-- ── Section D: the archive worksheet ────────────────────────────────────────
-- The concrete row list to move out of audit_log during the repair
-- transaction: every fork row with no children that is either superseded by
-- a higher sequence or, at the chain head, not the latest created_at row of
-- its group. Empty on clean data. This is a SELECT — the archive/move itself
-- is yours to write, review, and record as a SECURITY audit entry.
--
-- EXCLUDED from this worksheet: tenants flagged SPLIT CHAIN in Section A
-- (a fork group where more than one row has children). There the fix is a
-- branch-level decision — pick one continuation, archive the whole other
-- branch — and no single-row rule can make it for you. Those tenants appear
-- in Section A with a warning and in no worksheet row.

WITH fork_rows AS (
    SELECT a.id, a.tenant_id, a.sequence_number, a.created_at, a.action,
           (SELECT count(*) FROM audit_log c
             WHERE c.tenant_id = a.tenant_id
               AND c.prev_hash = a.hash) AS children
    FROM audit_log a
    JOIN (SELECT tenant_id, sequence_number
            FROM audit_log
           WHERE sequence_number IS NOT NULL
           GROUP BY tenant_id, sequence_number
          HAVING count(*) > 1) g USING (tenant_id, sequence_number)
),
fork_groups AS (
    SELECT tenant_id, sequence_number,
           count(*) FILTER (WHERE children > 0) AS keepers
    FROM fork_rows
    GROUP BY tenant_id, sequence_number
),
split_tenants AS (
    SELECT DISTINCT tenant_id FROM fork_groups WHERE keepers > 1
)
SELECT f.tenant_id,
       f.sequence_number,
       f.id,
       f.created_at,
       f.action,
       CASE WHEN f.sequence_number < (SELECT max(sequence_number) FROM audit_log t
                                      WHERE t.tenant_id = f.tenant_id)
            THEN 'mid-chain orphan'
            ELSE 'tail fork loser (earlier created_at at chain head)'
       END AS reason
FROM fork_rows f
JOIN fork_groups k USING (tenant_id, sequence_number)
WHERE f.children = 0
  AND f.tenant_id NOT IN (SELECT tenant_id FROM split_tenants)
  AND (f.sequence_number < (SELECT max(sequence_number) FROM audit_log t
                             WHERE t.tenant_id = f.tenant_id)
       OR f.created_at < (SELECT max(s.created_at) FROM audit_log s
                           WHERE s.tenant_id = f.tenant_id
                             AND s.sequence_number = f.sequence_number))
ORDER BY f.tenant_id, f.sequence_number, f.created_at;
