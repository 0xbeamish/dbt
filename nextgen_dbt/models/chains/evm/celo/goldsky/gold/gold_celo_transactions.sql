{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_CELO_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_CELO_SMALL', 'NEXTGEN_CELO_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="GOLD",
    schema="CELO",
    group="celo"
) }}

-- Gold layer: Consumer-facing slim transactions (24 columns)
-- Passes through additional_chain_metadata VARIANT for downstream analytics
-- Drops pipeline metadata, precision variants, signature fields, and niche gas fields
-- Column schema: gold_columns('evm', 'transactions') — see macros/config/gold_schema.sql
-- Core (15): block_number through artemis_chain_id
-- Extended (5): tx_type through value_precise_raw
-- Chain metadata (1): additional_chain_metadata VARIANT
-- Calldata (1): input_data
-- Operational (2): ingested_at, source_row_hash


with silver_transactions as (
    -- Reference: goldsky/silver/silver_celo_transactions.sql
    -- Silver unions bronze_celo_transactions (blocks >= 31M) + bronze_celo_l1_transactions
    select * from {{ ref("silver_celo_transactions") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
)

select
    {{ gold_columns('evm', 'transactions') }}
from silver_transactions
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
