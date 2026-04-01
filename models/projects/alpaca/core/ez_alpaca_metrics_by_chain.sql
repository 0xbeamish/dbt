{{
    config(
        materialized="table",
        snowflake_warehouse="X_SMALL",
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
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
, date_spine as (
    {{ custom_date_spine(
        ctes_list=['tvl_by_chain'],
        column_name='chain'
    ) }}
)

SELECT
    date_spine.date,
    date_spine.chain,
    'alpaca' AS artemis_id,
    tvl_by_chain.tvl,
    SYSDATE() AS created_on,
    SYSDATE() AS modified_on
FROM date_spine
LEFT JOIN tvl_by_chain using (date, chain)
ORDER BY date_spine.date DESC, date_spine.chain
