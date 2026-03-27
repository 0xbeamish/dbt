{{
    config(
        tags=['extraction_coverage'],
        severity='warn',
        snowflake_warehouse='ANALYTICS_XL'
    )
}}

{#
    Extraction coverage monitor for fact_evm_token_transfers.

    Surfaces token_transfer events producing NULL amount_raw — indicates either:
    1. Missing extraction rule in token_transfer_extraction_config (new event_type needs keys)
    2. Misclassified event (not actually a token transfer, should be reclassified)
    3. ABI with unnamed params (positional keys, can't match by name)

    NULL amount_raw rows are intentionally kept in the table for observability.
    Downstream consumers (enriched view, metrics) must filter for calculations.

    Returns rows only for topic_0/chain combos with >100 NULL amounts in the last 7 days
    to avoid noise from low-volume edge cases.

    Action: For each flagged topic_0, inspect the ABI (event_info) and decoded_log
    to determine if an extraction rule should be added or the event reclassified.
#}

select
    tt.topic_0,
    tt.event_name,
    tt.chain,
    count(*) as total_rows,
    count_if(tt.amount_raw is null) as null_amount_rows,
    round(100.0 * count_if(tt.amount_raw is null) / count(*), 2) as null_pct
from {{ ref('fact_evm_token_transfers') }} tt
where tt.block_date >= current_date - 7
group by 1, 2, 3
having count_if(tt.amount_raw is null) > 100
order by null_amount_rows desc
