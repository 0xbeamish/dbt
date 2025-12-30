{{
    config(
        materialized="incremental",
        snowflake_warehouse="MICROSTRATEGY",
        database="microstrategy",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        tags=["dat_ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", none) %}

with 
mstr_price as ({{get_equity_data_with_latest('MSTR')}})
select 
    date
    , mstr_price.price
    , num_of_tokens
    , btc_nav as nav
    , trading_volume as share_volume
    , debt
    , enterprise_value as eq_ev
    , market_cap as mc
    , debt_by_nav
    , m_nav
    , mstr_price.historical_volatility as historical_volatility
    , fully_diluted_market_cap
    , fully_diluted_shares
    , convertible_debt
    , convertible_debt_shares
    , coalesce(non_convertible_debt, 0) as non_convertible_debt
    , coalesce(warrents, 0) as warrents
    , coalesce(warrent_shares, 0) as warrent_shares
    , num_of_shares
    , fdm_nav
    , coalesce(num_of_tokens / nullif(num_of_shares, 0), 0) as token_per_share
    , coalesce(latest_cash, 0) as latest_cash
    , eq_ev_mNav
    , eq_fd_ev_mNav
    , nav_per_share
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from {{ ref('fact_microstrategy_fundamental_metrics') }}
left join mstr_price using(date)
where true
    and dayofweek(date) not in (0, 6)  -- Exclude Saturday (6) and Sunday (0)
{{ ez_metrics_incremental('date', backfill_date, custom_healing_days=2) }}
