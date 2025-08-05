{{
    config(
        materialized="incremental",
        snowflake_warehouse="HYPERION_DEFI",
        database="HYPERION_DEFI",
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
    , num_of_tokens
    , num_of_shares
    , share_price as price
    , token_price
    , nav
    , share_volume
    , debt
    , cash
    , enterprise_value as ev
    , market_cap as mc
    , m_nav
     -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from {{ ref('fact_hyperion_defi_fundamental_metrics') }}
