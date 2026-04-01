{{
    config(
        materialized="table",
        snowflake_warehouse="BSC_TVL_WH",
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

-- Avalon Labs Metrics
-- Aggregates TVL across all chains (Ethereum, BSC, Arbitrum, Mantle, etc.)
-- Includes lending protocol TVL and USDa CDP vault TVL

with avalon_total_tvl as (
    select
        date,
        chain,
        sum(balance) as tvl
    from {{ ref("fact_avalon_tvl") }}
    group by date, chain
),

date_spine as (
    {{ custom_date_spine(ctes_list=[
            'avalon_total_tvl'
        ], column_name='chain'
    ) }}
)

SELECT
    date_spine.date,
    date_spine.chain,
    'avalon_labs' as artemis_id,

    -- TVL Metrics
    avalon_total_tvl.tvl,

    -- Timestamp columns
    sysdate() as created_on,
    sysdate() as modified_on
FROM date_spine
LEFT JOIN avalon_total_tvl USING (date, chain)
WHERE true
AND date_spine.date < to_date(sysdate())
