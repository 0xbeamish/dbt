{{
    config(
        materialized="incremental",
        snowflake_warehouse="BMNR",
        database="BMNR",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        tags=["ez_metrics"],
    )
}}

select 
    date
    , market_cap
    , nav
    , fully_diluted_shares
    , fully_diluted_market_cap
    , convertible_debt
    , convertible_debt_shares
    , non_convertible_debt
    , warrents
    , warrent_shares
    , num_of_tokens
    , num_of_shares
    , share_price
    , token_price
    , share_volume
    , historical_volatility
    , m_nav
    , fdm_nav
    , num_of_tokens / num_of_shares as token_per_share
     -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from {{ ref('fact_sbet_fundamental_metrics') }}
