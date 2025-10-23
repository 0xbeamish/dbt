{{config(materialized="table",snowflake_warehouse="WISDOMTREE")}}

WITH 
    chain_metrics AS (
        SELECT * FROM {{ ref("fact_wisdomtree_stellar_metrics") }}
        UNION ALL
        SELECT * FROM {{ ref("fact_wisdomtree_ethereum_metrics") }}
        UNION ALL
        SELECT * FROM {{ ref("fact_wisdomtree_optimism_metrics") }}
        UNION ALL
        SELECT * FROM {{ ref("fact_wisdomtree_base_metrics") }}
        UNION ALL
        SELECT * FROM {{ ref("fact_wisdomtree_avalanche_metrics") }}
        UNION ALL
        SELECT * FROM {{ ref("fact_wisdomtree_arbitrum_metrics") }}
    )
    , date_chain_ticker_spine AS (
        SELECT
            date,
            chain,
            ticker
        FROM {{ ref("dim_date_spine") }}
        CROSS JOIN (
            SELECT DISTINCT chain, ticker FROM chain_metrics
        )
        WHERE date >= (SELECT MIN(date) FROM chain_metrics) AND date < to_date(sysdate())
    )
SELECT
    dct.date,
    LOWER(dct.chain) AS chain,
    LOWER(dct.ticker) AS ticker,
    cm.dau,
    cm.txns,
    cm.holder_count, 
    cm.mints_native,
    cm.burns_native,
    cm.transfer_volume_native,
    cm.balance_native,
FROM date_chain_ticker_spine dct
LEFT JOIN chain_metrics cm 
    ON dct.date = cm.date
    AND LOWER(dct.chain) = LOWER(cm.chain)
    AND LOWER(dct.ticker) = LOWER(cm.ticker)