{{
    config(
        materialized="incremental",
        unique_key=["date", "instrument_name"],
        snowflake_warehouse="DERIVE",
    )
}}

/*
Derive native trading stats from api.lyra.finance/public/statistics.
One row per date per instrument type (OPTION, PERP).
Metrics: notional volume, premium volume, fees, trades, open interest.
*/

with raw_data as (
    select
        parse_json(source_json) as data,
        extraction_date
    from {{ source("PROD_LANDING", "raw_derive_trading_stats") }}
    {% if is_incremental() %}
        where extraction_date >= (select dateadd(day, -3, max(extraction_date)) from {{ this }})
    {% endif %}
)

select
    data:"date"::date as date,
    data:"instrument_name"::string as instrument_name,
    data:"daily_notional_volume"::float as daily_notional_volume,
    data:"daily_premium_volume"::float as daily_premium_volume,
    data:"daily_fees"::float as daily_fees,
    data:"daily_trades"::int as daily_trades,
    -- OI from this API is a live snapshot, not historical.
    -- Only trust it when extraction_date ~ data date (daily runs going forward).
    case
        when datediff(day, data:"date"::date, extraction_date::date) <= 1
        then data:"open_interest"::float
    end as open_interest,
    data:"total_notional_volume"::float as total_notional_volume,
    data:"total_premium_volume"::float as total_premium_volume,
    data:"total_fees"::float as total_fees,
    data:"total_trades"::int as total_trades,
    extraction_date
from raw_data
where data:"date" is not null
qualify row_number() over (
    partition by data:"date"::date, data:"instrument_name"::string
    order by extraction_date desc
) = 1
