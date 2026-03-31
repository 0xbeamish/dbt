-- Test: No orphan rows in decoded_events (recent window)
--
-- Every decoded event must have a corresponding row in fact_evm_events.
-- Orphans indicate a delete predicate bug where stale rows survived partition replacement.
--
-- Scoped to last 3 days (excluding today) to keep test cheap.
-- Uses NOT EXISTS for efficient anti-join (no full build of join result set).
-- Returns orphan rows (test passes when zero rows returned).

{{ config(snowflake_warehouse='NEXTGEN_EVM_MEDIUM', severity='warn') }}

select
    de.chain,
    de.block_date,
    de.transaction_hash,
    de.event_index,
    de.artemis_chain_id
from {{ ref('fact_evm_decoded_events') }} de
where de.block_date >= current_date - 3
    and de.block_date < current_date
    and not exists (
        select 1
        from {{ ref('fact_evm_events') }} fe
        where fe.block_date >= current_date - 3
            and fe.block_date < current_date
            and fe.transaction_hash = de.transaction_hash
            and fe.event_index = de.event_index
            and fe.artemis_chain_id = de.artemis_chain_id
            and fe.block_date = de.block_date
    )
limit 10
