{{ config(
    severity='error',
    snowflake_warehouse='NEXT_GEN_XL'
) }}

-- Detective test (Bolton SCD2 seed audit Section 4; scope broadened per
-- Chris msg 2646; retire-aware HYBRID evolution per Chris msg 2722):
-- for any artemis_protocol_contract_id in gold_protocol_contracts, the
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
--     retire shape Fix B-1 wiring will produce once it lands on
--     silver_protocol_contracts.
--
-- HYBRID assertion shape:
--   Branch 1 — fail if any NK has count_current > 1 (Axis 1 regression).
--   Branch 2 — fail if any NK has count_current = 0 AND is_retired=FALSE
--              (Axis 2 silent-absence; legitimate retires excluded).
--
-- The retire signal lives in `protocol_contracts_seed` on
-- (chain, vm_type, contract_address) — the NK columns the silver SCD2
-- carries (artemis_protocol_contract_id is concat(artemis_chain_id, ':',
-- lower(contract_address)); the (chain, vm_type, contract_address)
-- triplet is functionally equivalent for JOIN purposes since
-- artemis_chain_id derives from (chain, vm_type)).
--
-- Today (pre-Fix-B-1 silver wiring on protocol_contracts): retired-NK
-- rows still surface as is_current=TRUE in gold because silver doesn't
-- yet gate is_current on the retire predicate. So branch 2 doesn't fire
-- on any retired NK today (count_current = 1, not 0). Test is
-- backwards-compatible — PASSes pre-Fix-B-1.
--
-- Post-Fix-B-1 silver wiring: silver will gate is_current on
-- `is_active=TRUE AND (deprecated_date IS NULL OR deprecated_date >
-- current_date)`. Retired NKs drop to count_current=0; the hybrid test
-- treats them as ALLOWED (is_retired=TRUE → branch 2 doesn't fire). The
-- detective test is forward-aware — won't re-introduce daily failure
-- noise on legitimate retires.
--
-- NKs absent from the seed (e.g., contracts discovered via runtime
-- detection, not seed-driven) are treated as non-retired
-- (`coalesce(is_retired, FALSE) = FALSE`). For those, the legacy
-- exactly-1 assertion still applies — they have no retire signal so
-- silent absence remains a bug shape worth flagging.

with histories as (
    select
        artemis_protocol_contract_id,
        chain,
        vm_type,
        contract_address,
        count(*) as history_count,
        sum(case when is_current then 1 else 0 end) as current_count
    from {{ ref('gold_protocol_contracts') }}
    group by artemis_protocol_contract_id, chain, vm_type, contract_address
),

-- Seed-driven retire status. Predicate matches the canonical pattern
-- documented in `nextgen_dbt/models/dimensions/CLAUDE.md`:
--   retired NOW = is_active=FALSE OR deprecated_date<=current_date
--   active     = is_active=TRUE AND (deprecated_date IS NULL OR
--                                    deprecated_date > current_date)
-- Lower-case-normalize JOIN keys defensively (gold should already be
-- normalized but seed is operator-edited CSV).
seed_retire_status as (
    select
        lower(chain) as chain,
        lower(vm_type) as vm_type,
        lower(contract_address) as contract_address,
        (coalesce(is_active, TRUE) = FALSE
            OR (deprecated_date IS NOT NULL AND deprecated_date <= current_date)
        ) as is_retired
    from {{ ref('protocol_contracts_seed') }}
),

joined as (
    select
        h.*,
        coalesce(s.is_retired, FALSE) as is_retired
    from histories h
    left join seed_retire_status s
        on lower(h.chain) = s.chain
       and lower(h.vm_type) = s.vm_type
       and lower(h.contract_address) = s.contract_address
)

select
    artemis_protocol_contract_id,
    chain,
    vm_type,
    contract_address,
    history_count,
    current_count,
    is_retired,
    case
        when current_count > 1 then
            'Axis 1 — >1 current rows (got ' || current_count::varchar
                || '); Fix A regression in silver windowing'
        when current_count = 0 and not is_retired then
            'Axis 2 — 0 current rows for non-retired NK; silent absence '
                || '(SCD2 windowing break OR Fix B-1 retire predicate misfire)'
        else 'OK'
    end as failure_reason
from joined
where
    -- Branch 1: >1 current is ALWAYS a fail.
    current_count > 1
    -- Branch 2: 0 current is a fail only for non-retired NKs.
    or (current_count = 0 and not is_retired)
