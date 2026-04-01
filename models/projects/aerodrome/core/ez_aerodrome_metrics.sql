{{
    config(
        materialized='incremental',
        snowflake_warehouse='AERODROME',
        database='aerodrome',
        schema='core',
        alias='ez_metrics',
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

with swap_metrics as (
    SELECT
        block_timestamp::date as date,
        COUNT(DISTINCT sender) as unique_traders,
        COUNT(*) as total_swaps,
        SUM(COALESCE(amount_in_usd, 0)) as daily_volume_usd,
        SUM(COALESCE(fee_usd, 0)) as daily_fees_usd
    FROM {{ ref('fact_aerodrome_swaps') }}
    GROUP BY 1
)
, tvl_metrics as (
    SELECT
        date,
        SUM(COALESCE(token_balance_usd, 0)) as tvl_usd
    FROM {{ ref('fact_aerodrome_tvl') }}
    GROUP BY date
)
, market_data as (
    {{get_coingecko_metrics('aerodrome-finance')}}
)
, supply_metrics as (
    SELECT
        date,
        pre_mine_unlocks,
        emissions_native,
        locked_supply,
        total_supply,
        circulating_supply_native, 
        issued_supply_native,
    FROM {{ ref('fact_aerodrome_supply_data') }}
)
, buybacks_metrics as (
    SELECT
        date,
        buybacks_native,
        buybacks
    FROM {{ ref('fact_aerodrome_buybacks') }}
)
, pools_metrics as (
    SELECT
        date,
        cumulative_count
    FROM {{ ref('fact_aerodrome_pools') }}
)
, token_incentives as (
    select
        day as date,
        usd_value as token_incentives
    from {{ref('fact_aerodrome_token_incentives')}}
)
, third_party_incentives as (
    select
        date,
        incentive_type,
        sum(amount_usd) as amount_usd
    from {{ref('fact_aerodrome_third_party_incentives')}}
    group by 1, 2
)
, locked_aero_by_lps as (
    select 
        date,
        total_running_aero_locked_by_lps
    from {{ ref('fact_aerodrome_aero_locked_by_lps') }}
)
, date_spine as (
    SELECT
        ds.date
    FROM {{ ref('dim_date_spine') }} ds
    WHERE ds.date >= '2023-08-29'
        and ds.date < to_date(sysdate())
)

, net_emissions_holder_revenue as (
    WITH daily_values AS (
        SELECT 
            ds.date 
            -- subtracting buybacks from fees and third party incentives to avoid double counting, since buybacks are paid for from fees
            , COALESCE(sm.daily_fees_usd, 0) + COALESCE(bribes.amount_usd, 0) + COALESCE(community_launch.amount_usd, 0) - COALESCE(bb.buybacks, 0) as holder_revenue
            , COALESCE(sp.emissions_native, 0) + COALESCE(sp.pre_mine_unlocks, 0) - COALESCE(bb.buybacks_native, 0) AS net_emissions_native
            , COALESCE(net_emissions_native, 0) * COALESCE(md.price, 0) as net_emissions
        FROM date_spine ds
        LEFT JOIN supply_metrics sp using (date)
        LEFT JOIN market_data md using (date)
        LEFT JOIN swap_metrics sm using (date)
        LEFT JOIN buybacks_metrics bb using (date)
        LEFT JOIN third_party_incentives bribes
            ON ds.date = bribes.date
            AND bribes.incentive_type = 'bribes'
        LEFT JOIN third_party_incentives community_launch
            ON ds.date = community_launch.date
            AND community_launch.incentive_type = 'community_launch'
    )

    SELECT 
        date,  -- Start of month (e.g., 2025-12-01)
        SUM(net_emissions) OVER (
            ORDER BY date 
            ROWS BETWEEN 29 PRECEDING AND CURRENT ROW
        ) AS trailing_30d_emissions,
        SUM(holder_revenue) OVER (
            ORDER BY date 
            ROWS BETWEEN 29 PRECEDING AND CURRENT ROW
        ) AS trailing_30d_revenue,

        -- Metrics to be used in ez metrics below
        trailing_30d_revenue - trailing_30d_emissions as token_holder_value_accrual,
        
        trailing_30d_emissions / nullif(trailing_30d_revenue, 0) AS net_emissions_to_holder_revenue
    FROM daily_values
    QUALIFY date = date_trunc(month, date) -- Can toggle here if we want to make this quarterly
    ORDER BY date
)

SELECT
    ds.date
    , 'aerodrome' AS artemis_id

    -- Standardized Metrics

    -- Market Data
    , md.price
    , md.market_cap
    , md.fdmc
    , md.token_volume

    -- Usage Data
    , sm.unique_traders as spot_dau
    , sm.unique_traders as dau
    , sm.total_swaps as spot_txns
    , sm.total_swaps as txns
    , tm.tvl_usd as spot_tvl
    , tm.tvl_usd as tvl
    , sm.daily_volume_usd as spot_volume

    -- Cash Flow Metrics
    
    , sm.daily_fees_usd as fees
    , sm.daily_fees_usd as spot_fees
    , sm.daily_fees_usd as staking_fee_allocation
    , bb.buybacks AS buybacks
    , coalesce(bribes.amount_usd, 0) as bribes
    , coalesce(community_launch.amount_usd, 0) as community_launch_incentives
    , coalesce(bribes, 0) + coalesce(community_launch_incentives, 0) as third_party_incentives

    -- Financial Statements
    , COALESCE(bb.buybacks, 0) as passive_revenue -- There are days with no buybacks and thus no passive revenue - it's not NULL as it isn't a lack of data
    , COALESCE(sm.daily_fees_usd, 0) + COALESCE(third_party_incentives, 0) as active_revenue
    , COALESCE(sm.daily_fees_usd, 0) + COALESCE(third_party_incentives, 0) as revenue
    , ti.token_incentives
    , revenue - COALESCE(ti.token_incentives, 0) as earnings

    -- Supply Metrics
    , COALESCE(sp.emissions_native, 0) AS gross_emissions_native
    , COALESCE(sp.emissions_native, 0) * md.price as gross_emissions
    , COALESCE(bb.buybacks_native, 0) AS buybacks_native
    , sp.total_supply AS total_supply_native
    , sp.locked_supply AS locked_supply_native
    , COALESCE(sp.pre_mine_unlocks, 0) AS premine_unlocks_native
    , sp.issued_supply_native AS outstanding_supply_native
    , sp.circulating_supply_native AS circulating_supply_native

    -- Turnover Data
    , md.token_turnover_circulating
    , md.token_turnover_fdv

    -- Bespoke Metrics
    , pm.cumulative_count as total_pools
    , sp.locked_supply / sp.total_supply AS percent_token_locked
    , CASE 
        WHEN sp.locked_supply = 0 THEN 0
        ELSE la.total_running_aero_locked_by_lps / sp.locked_supply
    END AS percent_token_locked_by_lps
    , CASE WHEN tm.tvl_usd = 0 THEN 0 ELSE sm.daily_volume_usd / tm.tvl_usd END AS capital_efficiency
    , nmt.token_holder_value_accrual
    , nmt.net_emissions_to_holder_revenue

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine ds
LEFT JOIN swap_metrics sm using (date)
LEFT JOIN tvl_metrics tm using (date)
LEFT JOIN market_data md using (date)
LEFT JOIN supply_metrics sp using (date)
LEFT JOIN pools_metrics pm using (date)
LEFT JOIN token_incentives ti using (date)
LEFT JOIN locked_aero_by_lps la using (date)
LEFT JOIN net_emissions_holder_revenue nmt using (date)
LEFT JOIN buybacks_metrics bb ON ds.date = bb.date
LEFT JOIN third_party_incentives bribes
    ON ds.date = bribes.date
    AND bribes.incentive_type = 'bribes'
LEFT JOIN third_party_incentives community_launch
    ON ds.date = community_launch.date
    AND community_launch.incentive_type = 'community_launch'
WHERE true 
{{ ez_metrics_incremental("ds.date", backfill_date) }}
and ds.date < to_date(sysdate())