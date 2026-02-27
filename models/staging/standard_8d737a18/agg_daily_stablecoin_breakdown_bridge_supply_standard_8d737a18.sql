{{ config(
    materialized="incremental",
    unique_key=["date", "chain_name", "asset_id"],
    snowflake_warehouse="STANDARD_8D737A18"
) }}


select
    date
    , chain_name
    , chain_id
    , asset_id
    , contract_address
    , asset_symbol
    , native_usd
    , not_issued_usd
    , bridged_usd
    , net_circulation_usd
from {{ ref("agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver") }}
{% if is_incremental() %}
    {# 7-day lookback: matches silver and the Iceberg sync window (DELETE+INSERT last 7 days)
       so silver, gold, and Iceberg all reprocess the same date range. #}
    where date >= (select DATEADD('day', -7, max(date)) from {{ this }})
{% endif %}
