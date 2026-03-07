{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_TRON_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TRON_MEDIUM', 'NEXTGEN_TRON_XL')],
    database="GOLD",
    schema="TRON"
) }}

{# Gold layer: Production-grade events (incremental, from Silver)
   Silver layer active — maps token_transfers to events schema + enriches with tx addresses
   Column schema: gold_columns('evm', 'events') — 27 columns

   additional_chain_metadata domains:
     decoded_event_data: Pre-decoded token transfer data from SonarX
       - event_type: 'trc20_transfer', 'trc10_transfer', 'trc721_transfer', 'internal_transfer'
       - decoded_log: full decoded transfer payload (from, to, value, symbol, token_address, etc.)
#}

with silver_events as (
    select * from {{ ref("silver_tron_events") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
)

select
    {{ gold_columns('evm', 'events') }}
from silver_events
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
