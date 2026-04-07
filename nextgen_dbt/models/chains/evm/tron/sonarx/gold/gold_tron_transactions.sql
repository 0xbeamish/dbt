{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_TRON_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TRON_MEDIUM', 'NEXTGEN_TRON_2XL')],
    database="GOLD",
    schema="TRON"
) }}

{# Gold layer: Production-grade transactions (incremental, direct from Bronze)
   Column schema: gold_columns('evm', 'transactions') — 24 columns
   Silver disabled for transactions — no enrichment needed
   additional_chain_metadata contains: tron_transaction_data, tron_receipt, tron_addresses
#}

with bronze_transactions as (
    select * from {{ ref("bronze_tron_transactions") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
)

select
    {{ gold_columns('evm', 'transactions') }}
from bronze_transactions
