{{ config(
    severity='error',
    snowflake_warehouse='NEXT_GEN_XL'
) }}

-- Detective test (Bolton SCD2 seed audit Section 4; scope broadened per
-- Chris msg 2646; retire-aware HYBRID evolution per Fix B-2 wiring,
-- Chris msg 2756): for any artemis_protocol_id in gold_protocols, the
-- canonical SCD2 invariant must hold across both axes of the principle
-- stack (per `nextgen_dbt/models/dimensions/CLAUDE.md`):
--
--   Axis 1 (>1 current — STRICT, ALWAYS):
--     count(is_current=TRUE) <= 1 per NK. Catches Fix A regression in
--     silver windowing where tied (change_ts) produces 2+ current rows
--     (mantle bug shape).
--
--   Axis 2 (0 current — PERMISSIVE when retire signal carried):
--     count(is_current=TRUE) = 1 required ONLY for non-retired NKs.
--     A retired NK (is_active=FALSE OR deprecated_date<=current_date in
--     the seed) is ALLOWED to have 0 current rows — that's the intentional
--     retire shape Fix B-2 silver wiring produces.
--
-- HYBRID assertion shape:
--   Branch 1 — fail if any NK has count_current > 1 (Axis 1 regression).
--   Branch 2 — fail if any NK has count_current = 0 AND is_retired=FALSE
--              (Axis 2 silent-absence; legitimate retires excluded).
--
-- The retire signal lives in `protocols_seed` keyed on protocol_code (the
-- silver SCD2 natural key — silver derives artemis_protocol_id as a
-- surrogate hash of protocol_code). Mirrors the protocol_contracts
-- hybrid pattern from PR #4421 + the protocols B-2 wiring in this PR.
--
-- NKs absent from the seed (e.g., contracts discovered via runtime
-- detection) are treated as non-retired (`coalesce(is_retired, FALSE) =
-- FALSE`). For those, the legacy exactly-1 assertion still applies —
-- they have no retire signal so silent absence remains a bug shape.

with histories as (
    select
        artemis_protocol_id,
        protocol_code,
        count(*) as history_count,
        sum(case when is_current then 1 else 0 end) as current_count
    from {{ ref('gold_protocols') }}
    group by artemis_protocol_id, protocol_code
),

-- Seed-driven retire status. Predicate matches the canonical pattern
-- documented in `nextgen_dbt/models/dimensions/CLAUDE.md`:
--   retired NOW = is_active=FALSE OR deprecated_date<=current_date
--   active     = is_active=TRUE AND (deprecated_date IS NULL OR
--                                    deprecated_date > current_date)
-- Lower-case-normalize JOIN key defensively (gold should already be
-- normalized but seed is operator-edited CSV).
seed_retire_status as (
    select
        lower(protocol_code) as protocol_code,
        (coalesce(is_active, TRUE) = FALSE
            OR (deprecated_date IS NOT NULL AND deprecated_date <= current_date)
        ) as is_retired
    from {{ ref('protocols_seed') }}
),

joined as (
    select
        h.*,
        coalesce(s.is_retired, FALSE) as is_retired
    from histories h
    left join seed_retire_status s
        on lower(h.protocol_code) = s.protocol_code
)

select
    artemis_protocol_id,
    protocol_code,
    history_count,
    current_count,
    is_retired,
    case
        when current_count > 1 then
            'Axis 1 — >1 current rows (got ' || current_count::varchar
                || '); Fix A regression in silver windowing'
        when current_count = 0 and not is_retired then
            'Axis 2 — 0 current rows for non-retired NK; silent absence '
                || '(SCD2 windowing break OR Fix B-2 retire predicate misfire)'
        else 'OK'
    end as failure_reason
from joined
where
    -- Branch 1: >1 current is ALWAYS a fail.
    current_count > 1
    -- Branch 2: 0 current is a fail only for non-retired NKs.
    or (current_count = 0 and not is_retired)
