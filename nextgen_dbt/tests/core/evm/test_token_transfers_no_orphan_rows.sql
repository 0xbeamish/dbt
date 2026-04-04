{#
    Test: No orphan rows in token_transfers.

    Checks for topic_0 values in the token_transfers base table whose current
    dim classification is NOT 'token_transfer'. These orphans occur when an event
    is reclassified away from the token_transfer universe but the detection system
    fails to clean up existing rows.

    Scoped to a 7-day recent window to keep the test cheap on large tables.
    Returns rows only when a single topic_0 has >100 orphans (filters noise).

    See issue #3581 Finding 3.
#}

{{ config(
    snowflake_warehouse='NEXTGEN_EVM_MEDIUM',
    severity='warn',
    tags=['evm_core']
) }}

select
    tt.topic_0,
    tt.chain,
    count(*) as orphan_count
from {{ ref('fact_evm_token_transfers') }} tt
left join {{ ref('gold_events_metadata') }} ed
    on tt.artemis_event_id = ed.artemis_event_id
    and ed.is_current = true
where tt.block_date >= current_date - 7
    and tt.block_date < current_date
    and (ed.event_category is null or ed.event_category != 'token_transfer')
group by 1, 2
having count(*) > 100
limit 10
