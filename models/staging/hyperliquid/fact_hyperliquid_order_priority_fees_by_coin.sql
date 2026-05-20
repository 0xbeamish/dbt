-- Per-coin daily breakdown of Order Priority Fees (Hyperliquid, launched 2026-04-13).
-- Useful for HIP-3 deployer analysis (most priority fee volume today is on
-- HIP-3 assets like xyz:CL). Companion to fact_hyperliquid_order_priority_fees.
-- Ref: https://hyperliquid.gitbook.io/hyperliquid-docs/for-developers/api/priority-fees
{{
    config(
        materialized="incremental",
        snowflake_warehouse="HYPERLIQUID",
        unique_key=["date", "coin"],
        on_schema_change="append_new_columns",
    )
}}

select
    date
    , base_asset as coin
    , sum(priority_gas) as order_priority_fees_native
    , count(case when priority_gas > 0 then 1 end) as order_priority_fills
    , count(distinct case when priority_gas > 0 then from_address end) as order_priority_users
    , 'hyperliquid' as chain
from {{ source("PC_DBT_DB", "fact_hyperliquid_node_fills_hourly") }}
where priority_gas > 0
{% if is_incremental() %}
  and date > (select dateadd(day, -2, max(date)) from {{ this }})
{% endif %}
group by date, base_asset
