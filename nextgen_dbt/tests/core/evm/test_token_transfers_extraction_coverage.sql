{{
    config(
        tags=['extraction_coverage'],
        severity='warn',
        snowflake_warehouse='NEXTGEN_EVM_LARGE'
    )
}}

{#
    Extraction coverage monitor for fact_evm_token_transfers.

    Groups by (topic_0, indexed_topic_count) — the dim grain. If a specific
    (topic_0, itc) combo consistently produces NULL amount_raw, the extraction
    config for that event_type is missing or wrong.

    Surfaces three scenarios:
    1. Missing extraction rule in build_token_transfer_extraction (new event_type needs keys)
    2. Misclassified event (not actually a token transfer, should be reclassified in dim)
    3. ABI with unnamed params (positional keys, can't match by name)

    NULL amount_raw rows are intentionally kept in the table for observability.
    Downstream consumers (enriched view, metrics) must filter for calculations.

    Returns rows only for (topic_0, itc) combos with >100 NULL amounts in the
    last 3 days to avoid noise from low-volume edge cases.

    Action: For each flagged combo, inspect the ABI (event_info) and decoded_log
    to determine if an extraction rule should be added or the event reclassified.
#}

select
    tt.topic_0,
    ed.indexed_topic_count,
    tt.event_name,
    count(*) as total_rows,
    count_if(tt.amount_raw is null) as null_amount_rows,
    round(100.0 * count_if(tt.amount_raw is null) / count(*), 2) as null_pct,
    count(distinct tt.chain) as affected_chains
from {{ ref('fact_evm_token_transfers') }} tt
inner join {{ ref('gold_events_metadata') }} ed
    on tt.artemis_event_id = ed.artemis_event_id
    and ed.is_current = true
where tt.block_date >= current_date - 3
group by 1, 2, 3
having count_if(tt.amount_raw is null) > 100
order by null_amount_rows desc
