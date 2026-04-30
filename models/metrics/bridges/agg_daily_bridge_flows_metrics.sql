{{ config(materialized="table", snowflake_warehouse='BRIDGE_FLOWS') }}
select
    date, source_chain, destination_chain, app, coalesce(category, 'Not Categorized') as category, symbol, amount_usd, fee_usd, unique_id
from {{ ref("agg_daily_bridge_flows_metrics_silver") }}
