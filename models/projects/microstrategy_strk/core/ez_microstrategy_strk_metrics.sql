{{
    config(
        materialized="incremental",
        snowflake_warehouse="microstrategy_strk",
        database="microstrategy_strk",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="dat_ez_metrics",
        tags=["dat_ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", none) %}

select
    date
    , eq_market_cap as eq_fully_diluted_market_cap
    , eq_num_of_shares
    , share_price
    , eq_share_volume
    , eq_historical_volatility
    , eq_yield
    , eq_notional_value
    , eq_num_of_shares_issued
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from {{ ref('fact_strk_fundamental_metrics') }}
where true
    and dayofweek(date) not in (0, 6)  -- Exclude Saturday (6) and Sunday (0)
{{ ez_metrics_incremental('date', backfill_date, custom_healing_days=14) }}
