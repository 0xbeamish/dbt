{{
    config(
        materialized='incremental',
        snowflake_warehouse='PYTH',
        database='RESULTS',
        schema='EZ_METRICS',
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with 
    dau_txns as (
        SELECT * FROM {{ ref('fact_pyth_txns_dau') }}
    )
    , date_spine as (
        SELECT
            date
        FROM {{ ref('dim_date_spine') }}
        WHERE date between (SELECT min(date) FROM dau_txns) and to_date(sysdate())
    ),
    market_metrics as (
        {{ get_coingecko_metrics("pyth-network") }}
    )
    , dfl_tvs as (
        SELECT
            date,
            dfl_tvs
        FROM {{ ref('fact_pyth_dfl_tvs') }}
    )
    , supply_data as (
        SELECT
            date,
            premine_unlocks_native,
            net_supply_change_native,
            circulating_supply_native
        FROM {{ ref('fact_pyth_supply_data') }}
    )
    , pro_revenue as (
        SELECT date, pro_revenue
        FROM {{ ref('fact_pyth_pro_revenue') }}
    )
    , express_relay as (
        SELECT date, express_relay_fees
        FROM {{ ref('fact_pyth_express_relay_fees') }}
    )
    , pyth_buybacks as (
        SELECT date, buybacks_native, buybacks
        FROM {{ ref('fact_pyth_buybacks') }}
    )

SELECT
    date_spine.date

    --Standardized Metrics

    --Market Metrics
    , market_metrics.price as price
    , market_metrics.token_volume as token_volume
    , market_metrics.market_cap as market_cap
    , market_metrics.fdmc as fdmc

    --Usage Metrics
    , dau_txns.txns as oracle_txns
    , dau_txns.txns
    , dau_txns.dau as oracle_dau
    , dau_txns.dau
    , dfl_tvs.dfl_tvs as tvs

    --Fee Metrics (Solana oracle fees are 1 lamport/txn, ~$0.03/day, excluded as immaterial)
    , 0 as oracle_fees
    , coalesce(pro_revenue.pro_revenue, 0)
      + coalesce(express_relay.express_relay_fees, 0) as fees
    , coalesce(pro_revenue.pro_revenue, 0)
      + coalesce(express_relay.express_relay_fees, 0) as revenue
    , coalesce(pyth_buybacks.buybacks, 0) as buybacks
    , coalesce(pyth_buybacks.buybacks_native, 0) as buybacks_native

    --Supply Metrics
    , supply_data.premine_unlocks_native as premine_unlocks_native
    , supply_data.net_supply_change_native as net_supply_change_native
    , supply_data.circulating_supply_native as circulating_supply_native

    --Other Metrics
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN dau_txns ON date_spine.date = dau_txns.date
LEFT JOIN market_metrics ON date_spine.date = market_metrics.date
LEFT JOIN dfl_tvs ON date_spine.date = dfl_tvs.date
LEFT JOIN supply_data ON date_spine.date = supply_data.date
LEFT JOIN pro_revenue ON date_spine.date = pro_revenue.date
LEFT JOIN express_relay ON date_spine.date = express_relay.date
LEFT JOIN pyth_buybacks ON date_spine.date = pyth_buybacks.date
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())