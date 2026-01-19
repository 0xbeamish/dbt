{{
    config(
        materialized="incremental",
        snowflake_warehouse="APTOS_TVL_WH",
        database="hyperion",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"],
    )
}}

/*
Hyperion DEX aggregated metrics
- TVL from native scraper (with DeFiLlama historical cutover)
- Market data from CoinGecko (RION token - hyperion-2)
*/

{% set backfill_date = var("backfill_date", None) %}

WITH tvl_data AS (
    SELECT
        date,
        SUM(tvl) AS tvl
    FROM {{ ref('ez_hyperion_metrics_by_chain') }}
    GROUP BY 1
),

market_data AS ({{ get_coingecko_metrics('hyperion-2') }}),

date_spine AS (
    SELECT date
    FROM {{ ref('dim_date_spine') }}
    WHERE date >= (SELECT MIN(date) FROM tvl_data)
        AND date < CURRENT_DATE()
)

SELECT
    date_spine.date,
    'hyperion' AS artemis_id,

    -- Market Data
    market_data.price,
    market_data.market_cap,
    market_data.fdmc,
    market_data.token_volume,

    -- TVL
    tvl_data.tvl,

    -- Turnover Metrics
    market_data.token_turnover_circulating,
    market_data.token_turnover_fdv,

    -- timestamp columns
    SYSDATE() AS created_on,
    SYSDATE() AS modified_on

FROM date_spine
LEFT JOIN tvl_data USING (date)
LEFT JOIN market_data USING (date)
WHERE TRUE
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < CURRENT_DATE()
