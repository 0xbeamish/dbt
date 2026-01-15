{{
    config(
        materialized="table",
        snowflake_warehouse="X_SMALL",
        database="biswap",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics"],
    )
}}

/*
    BiSwap Easy Metrics by Chain

    Daily TVL metrics for BiSwap broken down by chain.

    Data Source: DefiLlama API via Modal pipeline
    Currently supported chains: BSC (primary), plus any other chains with deployment

    For aggregated metrics across all chains, see ez_biswap_metrics
*/

WITH tvl_by_chain AS (
    SELECT
        date,
        chain,
        tvl
    FROM {{ ref("fact_biswap_tvl") }}
)

SELECT
    date,
    chain,
    'biswap' AS artemis_id,
    tvl,
    SYSDATE() AS created_on,
    SYSDATE() AS modified_on
FROM tvl_by_chain
WHERE date < TO_DATE(SYSDATE())
ORDER BY date DESC, chain
