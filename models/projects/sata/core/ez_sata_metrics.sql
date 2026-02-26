{{
    config(
        materialized="incremental",
        snowflake_warehouse="sata",
        database="sata",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        tags=["dat_ez_metrics", "ai_agent_enabled"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

select 
    date
    , market_cap as fully_diluted_market_cap
    , num_of_shares
    , num_of_shares_issued
    , sata_notional
    , atm_issuance
    , share_price
    , share_volume
    , historical_volatility
    , yield
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from {{ ref('fact_sata_fundamental_metrics') }}
where true
    and dayofweek(date) not in (0, 6)  -- Exclude Saturday (6) and Sunday (0)
{{ ez_metrics_incremental('date', backfill_date, custom_healing_days=2) }}