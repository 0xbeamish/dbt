{{
    config(
        materialized="incremental",
        snowflake_warehouse="MEDIUM",
        unique_key=["transaction_hash", "trade_id", "order_id"],
        tags=["realtime"],
        group="realtime",
        incremental_predicates = [
            "DBT_INTERNAL_DEST.trade_timestamp >= dateadd(day, -3, sysdate())"
        ]
    )
}}

select 
    date
    , trade_timestamp
    , from_address
    , transaction_hash
    , base_asset
    , quote_asset
    , fee_token
    , fee
    , direction
    , trade_type
    , closed_pnl
    , crossed
    , trade_id
    , order_id
    , client_order_id
    , side
    , start_position
    , price
    , size
from {{ ref("fact_hyperliquid_trades_hyperliquid_public")}}
where date <= '2025-08-25'
{% if is_incremental() %}
    and trade_timestamp >= (select dateadd('day', -1, max(trade_timestamp)) from {{ this }})
{% endif %}
union all
select 
    date
    , trade_timestamp
    , from_address
    , transaction_hash
    , base_asset
    , quote_asset
    , fee_token
    , fee
    , direction
    , trade_type
    , closed_pnl
    , crossed
    , trade_id
    , order_id
    , client_order_id
    , side
    , start_position
    , price
    , size
from {{ source("PC_DBT_DB", "fact_hyperliquid_node_fills_hourly")}}
where date > '2025-08-25'
{% if is_incremental() %}
    and trade_timestamp >= (select dateadd('day', -1, max(trade_timestamp)) from {{ this }})
{% endif %}