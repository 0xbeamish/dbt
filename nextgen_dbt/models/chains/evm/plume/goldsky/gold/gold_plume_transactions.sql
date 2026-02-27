{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_PLUME_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_PLUME_SMALL', 'NEXTGEN_PLUME_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="GOLD",
    schema="PLUME",
    group="plume"
) }}

-- Gold layer: Consumer-facing slim transactions
-- Passes through additional_chain_metadata VARIANT for downstream analytics
-- Column schema: {{ gold_columns('evm', 'transactions') }}


with bronze_transactions as (
    select * from {{ ref("bronze_plume_transactions") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
)

select
    {{ gold_columns('evm', 'transactions') }}
from bronze_transactions
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
