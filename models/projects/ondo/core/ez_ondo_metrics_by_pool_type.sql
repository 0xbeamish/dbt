{{
    config(
        materialized="table",
        snowflake_warehouse="ONDO",
        database="ondo",
        schema="core",
        alias="ez_metrics_by_pool_type",
        tags=["ez_metrics"],
    )
}}

-- This dimension model is comparing primary (on-platform) and secondary(off-platform / defi) stats for Ondo GM tokenized stocks
WITH primary_stats AS (
    SELECT 
        date,
        spot_volume,
        spot_txns,
        spot_dau
    FROM {{ ref("fact_ondo_gm_fundamentals") }}
)

, secondary_stats AS (
    SELECT
        DATE_TRUNC(DAY, block_time) AS date 
        , SUM(amount_usd) AS spot_volume
        , COUNT(DISTINCT(tx_hash_hex)) AS spot_txns
        , COUNT(DISTINCT(taker_hex)) AS spot_dau
    FROM {{ source('DUNE_DEX_VOLUMES', 'trades')}}
    WHERE 1=1
        AND block_time >= DATE('2025-09-02')
        AND (
            token_bought_address_hex IN (SELECT DISTINCT contract_address FROM {{ ref("fact_ondo_gm_symbols") }})
            OR 
            token_sold_address_hex IN (SELECT DISTINCT contract_address FROM {{ ref("fact_ondo_gm_symbols") }})
        )
    GROUP BY 1
)

SELECT
    date
    , 'ondo_gm' AS pool_type 
    , spot_volume 
    , spot_txns 
    , spot_dau
FROM primary_stats

UNION ALL

SELECT
    date
    , 'dex' AS pool_type 
    , spot_volume 
    , spot_txns 
    , spot_dau
FROM secondary_stats