{{
    config(
        materialized="table",
        snowflake_warehouse="X_SMALL",
        database="tranchess",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics", "lending", "ai_agent_enabled", "production"],

        group="ez_metrics",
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
, date_spine as (
    {{ custom_date_spine(ctes_list=[
        'tvl_by_chain'
    ], column_name='chain') }}
)

SELECT
    date_spine.date,
    date_spine.chain,
    'tranchess' AS artemis_id,
    tvl_by_chain.tvl,
    SYSDATE() AS created_on,
    SYSDATE() AS modified_on
FROM date_spine
LEFT JOIN tvl_by_chain using (date, chain)
ORDER BY date_spine.date DESC, date_spine.chain
