{% macro fact_compound_v2_fork_lending(source_table, chain, app) %}

with base as (
    SELECT 
        extraction_date,
        to_timestamp(trunc(flat_json.value:"day"::timestamp, 'day')) as date,
        flat_json.value:"category"::string as category,
        flat_json.value:"app"::string as app,
        flat_json.value:"ctoken_address"::string as ctoken_address,
        flat_json.value:"underlying_token_address"::string as underlying_token_address,
        flat_json.value:"underlying_token_price"::float
        as underlying_token_price,
        flat_json.value:"underlying_borrows"::float as underlying_borrows,
        flat_json.value:"borrows_usd"::float as borrows_usd,
        flat_json.value:"underlying_supply"::float as underlying_supply,
        flat_json.value:"supply_usd"::float as supply_usd,
        flat_json.value:"borrow_index"::float as borrow_index,
        flat_json.value:"exchange_rate"::float as exchange_rate,
        flat_json.value:"reserve_factor_mantissa"::float as reserve_factor_mantissa
    from
    {{ source("PROD_LANDING", source_table) }}
    , lateral flatten (input => parse_json(source_json)) flat_json
    WHERE flat_json.value:"ctoken_address" is not null -- Necessary since we have several different backfills, but only the most recent ones have the ctoken_address. This prevents duplicates
    QUALIFY ROW_NUMBER() OVER (PARTITION BY flat_json.value:day, flat_json.value:"ctoken_address"::string ORDER BY extraction_date DESC) = 1
    ORDER BY flat_json.value:day DESC
)
SELECT 
    date
    , '{{ chain }}' as chain
    , app
    , category
    , ctoken_address
    , underlying_token_address
    , underlying_token_price
    , underlying_borrows
    , underlying_supply
    , borrow_index
    , exchange_rate
    , reserve_factor_mantissa
    , borrow_index / 1e18 as borrow_index_norm
    , borrow_index_norm / lag(borrow_index_norm) OVER (PARTITION BY ctoken_address ORDER BY date ASC) - 1 as daily_borrow_rate
    , reserve_factor_mantissa / 1e18 as reserve_factor

    -- Lending Metrics
    , borrows_usd as daily_borrows_usd
    , supply_usd as daily_supply_usd
    , supply_usd - borrows_usd as tvl
    , daily_borrow_rate * 365 as borrow_apr
    , exchange_rate - lag(exchange_rate) OVER (PARTITION BY ctoken_address ORDER BY date ASC) as daily_supply_rate
    , (exchange_rate - lag(exchange_rate) OVER (PARTITION BY ctoken_address ORDER BY date ASC)) * 365 as supply_apr
    , daily_borrows_usd / nullif(daily_supply_usd, 0) as utilization_rate
    , borrows_usd * daily_borrow_rate as interest_rate_fees
    , interest_rate_fees * reserve_factor as reserve_factor_fees
from base
{% endmacro %}
