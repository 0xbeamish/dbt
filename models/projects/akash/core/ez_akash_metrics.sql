{{
    config(
        materialized="incremental",
        snowflake_warehouse="AKASH",
        database='RESULTS',
        schema='EZ_METRICS',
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

{% set backfill_date = var("backfill_date", None) %}

WITH
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2020-09-25' AND date < to_date(sysdate())
    )

    , active_providers AS (
        SELECT * 
        FROM {{ ref("fact_akash_active_providers_silver") }}
    )

    , active_leases AS (
        SELECT * 
        FROM {{ ref("fact_akash_active_leases_silver") }}
    )

    , new_leases AS (
        SELECT * 
        FROM {{ ref("fact_akash_new_leases_silver") }}
    )

    , compute_fees_native AS (
        SELECT * 
        FROM {{ ref("fact_akash_compute_fees_native_silver") }}
    )

    , compute_fees_usdc AS (
        SELECT * 
        FROM {{ ref("fact_akash_compute_fees_usdc_silver") }}
    )

    , compute_fees_total_usd AS (
        SELECT * 
        FROM {{ ref("fact_akash_compute_fees_total_usd_silver") }}
    )

    , validator_fees_native AS (
        SELECT * 
        FROM {{ ref("fact_akash_validator_fees_native_silver") }}
    )
    , validator_fees AS (
        SELECT * 
        FROM {{ ref("fact_akash_validator_fees_silver") }}
    )

    , total_fees AS (
        SELECT * 
        FROM {{ ref("fact_akash_total_fees_silver") }}
    )

    , revenue AS (
        SELECT * 
        FROM {{ ref("fact_akash_revenue_silver") }}
    )

    , mints AS (
        SELECT * 
        FROM {{ ref("fact_akash_mints_silver") }}
    )

    , burns AS (
        SELECT * 
        FROM {{ ref("fact_akash_burns_native_silver") }}
    )
    , market_data AS ({{ get_coingecko_metrics("akash-network") }})

    , premine_unlocks AS (
        SELECT *
        FROM {{ ref("fact_akash_premine_unlocks") }}
    )

    , supply_data AS (
        SELECT
            d.date,
            SUM(
                (COALESCE(m.mints, 0) - COALESCE(b.total_burned_native, 0))
                + COALESCE(p.pre_mine_unlocks, 0)
            ) OVER (ORDER BY d.date) AS circulating_supply_native
        FROM {{ ref("dim_date_spine") }} d
        LEFT JOIN {{ ref("fact_akash_mints_silver") }} m ON d.date = m.date
        LEFT JOIN {{ ref("fact_akash_burns_native_silver") }} b ON d.date = b.date
        LEFT JOIN {{ ref("fact_akash_premine_unlocks") }} p ON d.date = p.date
        WHERE d.date >= '2020-09-25' AND d.date < to_date(sysdate())
    )

SELECT
    date_spine.date
    , 'akash' AS artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume  

    -- Fee Data
    , (COALESCE(compute_fees_total_usd.compute_fees_total_usd, 0)) / 1e6 AS compute_fees
    , validator_fees.validator_fees AS chain_fees
    , COALESCE(compute_fees, 0) + COALESCE(chain_fees, 0) AS fees
    , validator_fees.validator_fees AS validator_fee_allocation
    , revenue.revenue AS treasury_fee_allocation
    , COALESCE(compute_fees, 0) - COALESCE(treasury_fee_allocation, 0) AS other_fee_allocation

    -- Financial Statements
    , COALESCE(revenue.revenue, 0) + (COALESCE(burns.total_burned_native, 0) * COALESCE(market_data.price, 0)) AS passive_revenue
    , validator_fees.validator_fees AS active_revenue
    , COALESCE(passive_revenue, 0) + COALESCE(active_revenue, 0) AS revenue
    , revenue.revenue AS earnings

    -- Supply Data
    , COALESCE(mints.mints, 0) AS gross_emissions_native
    , COALESCE(premine_unlocks.pre_mine_unlocks, 0) AS premine_unlocks_native
    , COALESCE(burns.total_burned_native, 0) AS burns_native
    , supply_data.circulating_supply_native
    
    -- Turnover Metrics
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv 

    -- Bespoke Metrics
    , COALESCE(active_leases.active_leases, 0) AS active_leases
    , COALESCE(active_providers.active_providers, 0) AS active_providers
    , COALESCE(new_leases.new_leases, 0) AS new_leases

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN mints USING (date)
LEFT JOIN active_providers USING (date)
LEFT JOIN new_leases USING (date)
LEFT JOIN compute_fees_native USING (date)
LEFT JOIN compute_fees_usdc USING (date)
LEFT JOIN compute_fees_total_usd USING (date)
LEFT JOIN validator_fees_native USING (date)
LEFT JOIN validator_fees USING (date)
LEFT JOIN total_fees USING (date)
LEFT JOIN revenue USING (date)
LEFT JOIN burns USING (date)
LEFT JOIN active_leases USING (date)
LEFT JOIN market_data USING (date)
LEFT JOIN premine_unlocks USING (date)
LEFT JOIN supply_data USING (date)
WHERE true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
AND date_spine.date < to_date(sysdate())
ORDER BY date DESC
