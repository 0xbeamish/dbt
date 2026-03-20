-- Test: No orphan rows in decoded_events (recent window)
--
-- Every decoded event must have a corresponding row in fact_evm_events.
-- Orphans indicate a delete predicate bug where stale rows survived partition replacement.
--
-- Scoped to last 3 days to keep test cheap.
-- Returns orphan rows (test passes when zero rows returned).

select
    de.chain,
    de.block_date,
    de.transaction_hash,
    de.event_index,
    de.artemis_chain_id
from {{ ref('fact_evm_decoded_events') }} de
left join {{ ref('fact_evm_events') }} fe
    on de.transaction_hash = fe.transaction_hash
    and de.event_index = fe.event_index
    and de.artemis_chain_id = fe.artemis_chain_id
    and fe.block_date = de.block_date
where de.block_date >= current_date - 3
    and fe.transaction_hash is null
limit 10
