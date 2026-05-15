{{ config(
    severity='warn',
    snowflake_warehouse='COMMON'
) }}

-- Detective test — events_metadata SCD2 NK alignment with source-of-truth.
--
-- For every (topic_zero, indexed_topic_count) natural-key tuple with
-- is_current=TRUE in gold_events_metadata, there MUST exist a matching row in
-- the current source-of-truth surrogate (raw_events_metadata, which is a thin
-- view over the upstream DECODING.dim_events_silver ABI registry). Surfaces
-- SCD2 orphan rows: gold partitions with is_current=TRUE that no longer have
-- a corresponding upstream entry — the events-side analogue of the chains
-- Akhil-pattern carve-out trap.
--
-- WHY THIS TEST EXISTS (the load-bearing mechanism)
--
-- silver_events_metadata partitions LAG + LEAD windowing by artemis_event_id
-- (= MD5(topic_zero, indexed_topic_count) per bronze line 25). Today the dim
-- is documented as a delete-by-absence carve-out per
-- `nextgen_dbt/models/dimensions/CLAUDE.md` line 159 — events accumulate and
-- never retire in the live ABI registry, so the canonical retire-flag pattern
-- doesn't apply. But the same structural risk that bit chains applies here if
-- an event signature is ever removed from the upstream registry:
--
--   - bronze_events_metadata is `incremental, merge` keyed on
--     (artemis_event_id, observed_at). Old NK rows persist in bronze forever.
--   - silver_events_metadata reads bronze with `observed_at > max(silver.ingested_at)`.
--     A signature that drops from raw never produces a new bronze row → silver
--     never sees a non-arrival signal.
--   - silver line 181: `is_current = (next_change_ts IS NULL)` re-derives on
--     every rebuild via LEAD windowing. The last observed row for a now-absent
--     signature stays is_current=TRUE forever.
--
-- Net: if an upstream signature ever retires (intentionally or via a typo /
-- bad registry edit), it remains is_current=TRUE in gold indefinitely with no
-- detective signal. This test closes that gap.
--
-- WHAT THIS TEST CATCHES (and what it doesn't)
--
-- Catches (Axis 2 — the absence axis):
--   - Orphan in gold (is_current=TRUE for (topic_zero, indexed_topic_count))
--     but absent from current raw_events_metadata. Same shape as the chains
--     Phase 1 detective (`assert_chains_seed_nk_alignment_with_dim_current`,
--     PR #4631).
--
-- Does NOT catch (out of scope here):
--   - >1 is_current=TRUE rows for the same (topic_zero, indexed_topic_count).
--     events_metadata has no `unique_combination_of_columns` style test today;
--     the SCD2 partition key (artemis_event_id) makes a doubled current row
--     structurally improbable given the bronze incremental shape, but a future
--     hardening could add an Axis-1 hybrid test analogous to
--     `assert_protocol_contracts_history_resolves_to_1_current.sql`.
--   - Type-4 fact-side orphan cleanup (events reclassified AWAY from
--     `token_transfer`) — covered by `cleanup_orphan_token_transfers` post-hook
--     on `fact_evm_token_transfers` per `core/evm/CLAUDE.md` Type 4.
--
-- SEVERITY: WARN today (per the SCD2 unification roadmap, stage 4 — see
-- `~/farm-artemis-data/lumbergh/planning/2026-05-15-scd2-dimension-unification-roadmap-peter.md`
-- and Chris ratify tg 4122).
--
-- Initial severity is warn for the same reason chains Phase 1 #4631 started at
-- warn — accumulate operational signal before flipping to error. events_metadata
-- is structurally clean per Samir's audit (#4652 — artemis_event_id is a pure
-- content hash of (topic_zero, indexed_topic_count); no chain-side SCD2 trap
-- exists). Expected steady-state: 0 orphan rows. Flip to error after a week of
-- clean operational signal.
--
-- FLIP TO 'error' when:
--   - One full week of daily Dagster runs surfaces 0 orphans.
--   - No upstream-registry retire events are scheduled in that window (to
--     avoid the daily-failure-on-first-retire surface chains Phase 1 had to
--     manage). If a retire is needed, Stage 4 follow-up: evolve to the
--     HYBRID retire-aware shape mirroring `assert_protocol_contracts_history_resolves_to_1_current.sql`.
--
-- POST-FLIP BEHAVIOR
--
-- The test continues catching upstream drift. If an event signature ever
-- needs to be retired from the live ABI registry, the operator workflow is:
-- coordinate the DECODING.dim_events_silver row removal with a parallel
-- silver+gold prod DELETE (mirrors the chains Phase 1 ops pattern documented
-- in `nextgen_dbt/models/dimensions/chains/CLAUDE.md` Guardrail 1) — OR
-- evolve this dim to the canonical retire-flag pattern per
-- `nextgen_dbt/models/dimensions/CLAUDE.md`'s Canonical retire-flag pattern
-- section if event retires become a real operational concern.
--
-- WAREHOUSE: COMMON (sub-second runtime — the upstream registry is small,
-- O(thousands of event signatures); the LEFT JOIN scans both sides cheaply).
--
-- Pattern reference: mirrors `tests/dimensions/chains/assert_chains_seed_nk_alignment_with_dim_current.sql`
-- (the chains Phase 1 detective, PR #4631). Source-of-truth surrogate is
-- raw_events_metadata (thin view over DECODING.dim_events_silver, analogous
-- to raw_chains_metadata being a thin view over chains_seed). Per Bolton's
-- Phase 3 pre-design doc § §3, the bronze-as-seed-surrogate framing applies
-- to events_metadata; raw_events_metadata is the closest surrogate to the
-- live registry's current state (one degree closer than bronze, which retains
-- historical observations).

with current_gold_nks as (
    select
        lower(topic_zero) as topic_zero,
        indexed_topic_count
    from {{ ref('gold_events_metadata') }}
    where is_current = true
),

-- raw_events_metadata is a thin view over DECODING.dim_events_silver (no
-- normalization at the raw layer); lower(topic_zero) defensively to match
-- gold's bronze-normalized topic_zero (canonical lowercase hex per Bronze
-- convention). indexed_topic_count is a number; no case normalization needed.
current_source_nks as (
    select
        lower(topic_zero) as topic_zero,
        indexed_topic_count
    from {{ ref('raw_events_metadata') }}
)

-- Orphan = (topic_zero, indexed_topic_count) is_current=TRUE in gold but
-- absent from current source-of-truth.
select
    g.topic_zero,
    g.indexed_topic_count,
    'orphan_in_gold_not_in_source' as failure_reason
from current_gold_nks g
left join current_source_nks s
    on s.topic_zero = g.topic_zero
    and s.indexed_topic_count = g.indexed_topic_count
where s.topic_zero is null
