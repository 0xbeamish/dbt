{{
    config(
        materialized="table",
        snowflake_warehouse="X_SMALL",
        database="tranchess",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics", "lending"],

    )
}}

/*
    Tranchess Easy Metrics by Chain

    Daily TVL metrics for Tranchess broken down by chain.

    Data Source: DefiLlama API via Modal pipeline
    Currently supported chains: Ethereum, BSC, Scroll

    For aggregated metrics across all chains, see ez_tranchess_metrics
*/

WITH tvl_by_chain AS (
    SELECT
        date,
        chain,
        tvl
    FROM {{ ref("fact_tranchess_tvl") }}
)

SELECT
    date,
    chain,
    'tranchess' AS artemis_id,
    tvl,
    SYSDATE() AS created_on,
    SYSDATE() AS modified_on
FROM tvl_by_chain
WHERE date < TO_DATE(SYSDATE())
ORDER BY date DESC, chain
