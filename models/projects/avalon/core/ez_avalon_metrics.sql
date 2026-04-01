{{
    config(
        materialized="incremental",
        snowflake_warehouse="BSC_TVL_WH",
        database="RESULTS",
        schema="EZ_METRICS",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

-- Avalon Labs Metrics
-- Aggregates TVL across all chains (Ethereum, BSC, Arbitrum, Mantle, etc.)
-- Includes lending protocol TVL and USDa CDP vault TVL

{% set backfill_date = var("backfill_date", None) %}

with avalon_total_tvl as (
    select
        date,
        sum(balance) as tvl
    from {{ ref("fact_avalon_tvl") }}
    group by date
),

market_metrics as (
    {{ get_coingecko_metrics('avalon-2') }}  -- Using CoinGecko ID for Avalon (AVL token)
),

date_spine as (
    {{ custom_date_spine(ctes_list=[
            'avalon_total_tvl',
            'market_metrics'
        ]
    ) }}
)

SELECT
    date_spine.date,
    'avalon_labs' as artemis_id,

    -- Market Data
    market_metrics.price,
    market_metrics.market_cap,
    market_metrics.fdmc,
    market_metrics.token_volume,

    -- TVL Metrics
    avalon_total_tvl.tvl,

    -- Timestamp columns
    sysdate() as created_on,
    sysdate() as modified_on
FROM date_spine
LEFT JOIN avalon_total_tvl USING (date)
LEFT JOIN market_metrics USING (date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < to_date(sysdate())
