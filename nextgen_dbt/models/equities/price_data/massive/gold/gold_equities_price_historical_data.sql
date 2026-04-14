{{
    config(
        materialized="table",
        database="GOLD",
        snowflake_warehouse="EQUITIES_XS",
        schema="EQUITIES",
        tags=["nextgen_equities_historical_pricing", "ai_agent_enabled"],
        group="nextgen_equities_historical_pricing"
    )
}}

select
    s.date || '_' || d.current_ticker as daily_price_id,
    s.date,
    d.current_ticker as ticker,
    s.close,
    s.low,
    s.high,
    s.volume,
    s.transactions
from {{ ref('silver_equities_price_historical_data') }} s
inner join {{ ref('dim_equity_ticker_metadata') }} d
    on s.ticker = d.ticker
    and s.date >= d.valid_from
    and (s.date <= d.valid_to or d.valid_to is null)
qualify row_number() over (
    partition by s.date || '_' || d.current_ticker
    order by case when s.ticker = d.current_ticker then 0 else 1 end, s.date desc
) = 1
