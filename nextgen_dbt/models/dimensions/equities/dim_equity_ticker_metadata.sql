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

with ticker_changes as (
    select
        current_ticker,
        composite_figi,
        cik,
        name,
        event_ticker as ticker,
        event_date as valid_from,
        dateadd('day', -1, lead(event_date) over (
            partition by coalesce(nullif(composite_figi, ''), cik, current_ticker) order by event_date
        )) as valid_to
    from {{ source('MASSIVE_PIPELINE', 'RAW_MASSIVE_TICKER_EVENTS') }}
    where event_type = 'ticker_change'
),

{# ── Self-mapping for current_tickers that don't appear as a ticker ── #}
missing_self_mappings as (
    select
        tc.current_ticker,
        tc.composite_figi,
        tc.cik,
        tc.name,
        tc.current_ticker as ticker,
        min(tc.valid_from) as valid_from,
        null::date as valid_to
    from ticker_changes tc
    where not exists (
        select 1
        from ticker_changes tc2
        where tc2.ticker = tc.current_ticker
          and coalesce(nullif(tc2.composite_figi, ''), tc2.cik, tc2.current_ticker)
            = coalesce(nullif(tc.composite_figi, ''), tc.cik, tc.current_ticker)
    )
    group by tc.current_ticker, tc.composite_figi, tc.cik, tc.name
),

combined as (
    select * from ticker_changes
    union all
    select * from missing_self_mappings
)

select
    composite_figi,
    cik,
    name,
    current_ticker,
    ticker,
    valid_from,
    valid_to
from combined
qualify row_number() over (
    partition by cik, current_ticker, ticker, valid_from, valid_to
    order by case when composite_figi is not null and composite_figi <> '' then 0 else 1 end
) = 1
