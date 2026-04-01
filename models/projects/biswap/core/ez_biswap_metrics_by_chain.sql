{{
    config(
        materialized="table",
        snowflake_warehouse="X_SMALL",
        database="biswap",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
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
, date_spine as (
    {{ custom_date_spine(
        ctes_list=['tvl_by_chain'],
        column_name='chain'
    ) }}
)

SELECT
    date_spine.date,
    date_spine.chain,
    'biswap' AS artemis_id,
    tvl_by_chain.tvl,
    SYSDATE() AS created_on,
    SYSDATE() AS modified_on
FROM date_spine
LEFT JOIN tvl_by_chain using (date, chain)
ORDER BY date_spine.date DESC, date_spine.chain
