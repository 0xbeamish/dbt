{{ config(
    severity='error',
    enabled=false,
    snowflake_warehouse='NEXT_GEN_XL'
) }}

-- Detective test (Bolton SCD2 seed audit Section 4; scope broadened per
-- Chris ratify msg 2646): for any artemis_address_label_id in
-- gold_address_labels, exactly 1 row must have is_current = TRUE —
-- regardless of history depth (N=1 or N>1).
--
-- DISABLED IN LOCKSTEP with the address_labels dim model itself
-- (`dimensions.address_labels: +enabled: false` in dbt_project.yml).
-- When the pathway re-enables (post Phase-1 of the labels framework
-- lifecycle), flip this config's `enabled=false` to `enabled=true` —
-- the preventive boundary test (Fix C in
-- `models/dimensions/address_labels/gold/schema.yml`) shares the
-- same lockstep semantics.
--
-- Test shape (when enabled): the canonical SCD2 invariant — every NK
-- that exists in the dim has exactly one current row. The earlier
-- framing (`HAVING count(*) > 1`) came from Bolton's audit naming
-- convention and was designed to isolate Fix A regressions specifically
-- — but the actual invariant is broader. Catches BOTH bug shapes:
--
--   1. N>1 silent-drop / duplicate-current — Fix A regression in
--      silver windowing. Two history rows tied on (change_ts) produce
--      either 0 current (mantle bug shape) or 2 current rows.
--   2. N=1 silent-absence-of-current — a partition has exactly one
--      historical row but is_current = FALSE (the row was closed
--      without a successor opening). The narrower framing would have
--      missed this entirely.
--
-- Test fails (returns rows) when current_count != 1 for any NK.

with histories as (
    select
        artemis_address_label_id,
        count(*) as history_count,
        sum(case when is_current then 1 else 0 end) as current_count
    from {{ ref('gold_address_labels') }}
    group by artemis_address_label_id
)

select
    artemis_address_label_id,
    history_count,
    current_count,
    'Expected exactly 1 current row given history_count=' || history_count::varchar
        || ', got current_count=' || current_count::varchar as failure_reason
from histories
where current_count != 1
