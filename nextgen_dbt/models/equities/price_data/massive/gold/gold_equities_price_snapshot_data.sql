{{
    config(
        materialized="table",
        database="GOLD",
        snowflake_warehouse="EQUITIES_XS",
        schema="EQUITIES",
        tags=["nextgen_equities_snapshot_pricing", "ai_agent_enabled"],
        group="nextgen_equities_snapshot_pricing"
    )
}}

select
    ticker || '_' || snapshot_timestamp as snapshot_id,
    snapshot_timestamp,
    date(convert_timezone('America/New_York', snapshot_timestamp)) as date,
    ticker,
    day_close,
    prev_day_close,
    day_close - prev_day_close as change_from_prev_day_close,
    (day_close - prev_day_close) / nullif(prev_day_close, 0) as change_from_prev_day_close_pct,
    day_low,
    day_high,
    day_volume,
    last_trade_price,
    last_trade_timestamp,
    updated
from {{ source('MASSIVE_PIPELINE', 'RAW_MASSIVE_STOCK_SNAPSHOTS') }}
