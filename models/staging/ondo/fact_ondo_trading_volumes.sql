{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        snowflake_warehouse="ONDO",
        unique_key=["date"]
    )
}}

SELECT
    DATE(block_time) AS date 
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
    {% if is_incremental() %}
        AND DATE(block_time) >= (select max(date) from {{ this }})
    {% endif %}
GROUP BY 1