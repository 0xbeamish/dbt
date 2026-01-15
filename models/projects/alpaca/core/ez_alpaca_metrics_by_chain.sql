{{
    config(
        materialized="table",
        snowflake_warehouse="X_SMALL",
        database="alpaca",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics"]
    )
}}

/*
    Alpaca Finance Easy Metrics by Chain

    Daily TVL metrics for Alpaca Finance broken down by chain.

    Data Source: DefiLlama API via Modal pipeline
    Currently supported chains: BSC, Fantom

    For aggregated metrics across all chains, see ez_alpaca_metrics
*/

WITH tvl_by_chain AS (
    SELECT
        date,
        chain,
        tvl
    FROM {{ ref("fact_alpaca_tvl") }}
)

SELECT
    date,
    chain,
    'alpaca' AS artemis_id,
    tvl,
    SYSDATE() AS created_on,
    SYSDATE() AS modified_on
FROM tvl_by_chain
WHERE date < TO_DATE(SYSDATE())
ORDER BY date DESC, chain
