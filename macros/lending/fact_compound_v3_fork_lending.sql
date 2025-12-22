{% macro fact_compound_v3_fork_lending(source_table, chain, app) %}
with base as (
        SELECT 
        extraction_date,
        to_timestamp(trunc(flat_json.value:"day"::timestamp, 'day')) as date,
        flat_json.value:"category"::string as category,
        flat_json.value:"app"::string as app, 
        flat_json.value:"market"::string as market,
        flat_json.value:"base_token_address"::string as base_token_address,
        flat_json.value:"ctoken_price"::float as ctoken_price,
        flat_json.value:"ctoken_borrows"::float as ctoken_borrows,
        flat_json.value:"borrows_usd"::float as borrows_usd,
        flat_json.value:"ctoken_supply"::float as ctoken_supply,
        flat_json.value:"collateral_metadata"::string as collateral_metadata,
        flat_json.value:"supply_usd"::float as supply_usd,
        flat_json.value:"utilization_rate"::float as utilization_rate,
        flat_json.value:"borrow_rate"::float as borrow_rate,
        flat_json.value:"supply_rate"::float as supply_rate
    from
    {{ source("PROD_LANDING", source_table) }}
    , lateral flatten (input => parse_json(source_json)) flat_json
    WHERE flat_json.value:"supply_rate"::float is not null
    QUALIFY ROW_NUMBER() OVER (PARTITION BY flat_json.value:day, lower(flat_json.value:"market"::string) ORDER BY extraction_date DESC) = 1
)
select
    date
    , '{{ chain }}' as chain
    , app
    , category

    -- Raw values
    , market
    , base_token_address
    , borrows_usd as daily_borrows_usd
    , supply_usd as daily_supply_usd
    , supply_usd - borrows_usd as tvl
    , ctoken_price
    , ctoken_borrows
    , ctoken_supply
    , collateral_metadata
    , utilization_rate /1e18 as utilization_rate
    , borrow_rate
    , supply_rate

    -- Metrics
    , (borrow_rate / 1e18) * 86400 as borrow_rate_daily
    , (borrow_rate / 1e18) * 86400 * 365 as borrow_apr
    , daily_borrows_usd * borrow_rate_daily as interest_fees_daily_usd

    , (supply_rate / 1e18) * 86400 as supply_rate_daily
    , (supply_rate / 1e18) * 86400 * 365 as supply_apr

    , daily_borrows_usd * (borrow_rate_daily - supply_rate_daily) as interest_rate_spread_revenue
from base

{% endmacro %}
