{{
    config(
        materialized="table",
        snowflake_warehouse="PANGOLIN",
        database="pangolin",
        schema="raw",
        alias="ez_dex_swaps",
    )
}}

-- Standardized DEX swap data for Pangolin
-- Used by data products and API endpoints

select
    block_timestamp,
    'pangolin' as app,
    'DeFi' as category,
    chain,
    'v2' as version,
    tx_hash,
    sender,
    recipient,
    pool,
    token_0,
    token_0_symbol,
    token_1,
    token_1_symbol,
    trading_volume,
    trading_fees,
    gas_cost_native
from {{ ref("fact_pangolin_avalanche_dex_swaps") }}
where to_date(block_timestamp) < to_date(sysdate())
