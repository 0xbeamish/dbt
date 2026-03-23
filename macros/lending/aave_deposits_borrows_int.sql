{% macro aave_deposits_borrows_int(chain, contract_address, reserve_factor_address) %}
with decoded_logs as (
    select
        block_timestamp
        , contract_address
        , event_name
        , decoded_log
    {% if chain in ['plasma', 'linea', 'hyperevm', 'ink', 'mantle'] %}
    from {{ ref('fact_' ~ chain ~ '_decoded_events') }}
    {% else %}
    from
    {% if chain == "arbitrum" %}
        {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }}
    {% elif chain == "avalanche" %}
        {{ source('AVALANCHE_FLIPSIDE', 'ez_decoded_event_logs') }}
    {% elif chain == "base" %}
        {{ source('BASE_FLIPSIDE', 'ez_decoded_event_logs') }}
    {% elif chain == "bsc" %}
        {{ source('BSC_FLIPSIDE', 'ez_decoded_event_logs') }}
    {% elif chain == "ethereum" %}
        {{ source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs') }}
    {% elif chain == "gnosis" %}
        {{ source('GNOSIS_FLIPSIDE_OSS', 'ez_decoded_event_logs') }}
    {% elif chain == "optimism" %}
        {{ source('OPTIMISM_FLIPSIDE', 'ez_decoded_event_logs') }}
    {% elif chain == "polygon" %}
        {{ source('POLYGON_FLIPSIDE', 'ez_decoded_event_logs') }}
    {% endif %}
    {% endif %}
    where 1=1
        and contract_address IN (lower('{{ contract_address }}'), lower('{{ reserve_factor_address }}'))
        and event_name IN ('ReserveDataUpdated', 'ReserveFactorChanged')
        {% if is_incremental() %}
            and block_timestamp >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
        {% endif %}
)
, average_liquidity_rate as (
    select
        block_timestamp::date as date
        , coalesce(decoded_log:reserve::string, decoded_log:asset::string) as reserve -- Coalesce asset due to hyperevm using asset instead of reserve prior to 2025-11-11
        , avg(decoded_log:stableBorrowRate::float / 1e27) as stable_borrow_rate
        , avg(decoded_log:variableBorrowIndex::float / 1e27) as borrow_index
        , avg(decoded_log:liquidityIndex::float / 1e27) as liquidity_index
    from decoded_logs
    where contract_address = lower('{{ contract_address }}')
        and event_name = 'ReserveDataUpdated'
    group by 1, 2
)
, reserve_factor_data as (
    select
        block_timestamp::date as date
        , decoded_log:asset::string as reserve
        , max(coalesce(decoded_log:newReserveFactor::number, decoded_log:factor::number)) / 1E4 as reserve_factor
        , max(decoded_log:oldReserveFactor::number) / 1E4 as old_reserve_factor
    from decoded_logs
    where contract_address = lower('{{ reserve_factor_address }}')
        and event_name = 'ReserveFactorChanged'
    group by 1, 2
)
, dates as (
    select date
    from {{ ref('dim_date_spine') }}
    where date >= (select min(block_timestamp::date) from decoded_logs)
        and date < to_date(sysdate())
)
, cross_join_reserve_dates as (
    select
        reserve
        , date
    from dates
    cross join (
        select distinct reserve
        from reserve_factor_data
        {% if is_incremental() %}
            union
            select distinct reserve
            from {{this}}
        {% endif %}
    )
)

SELECT
    c.date
    , c.reserve
    , a.stable_borrow_rate
    , a.borrow_index
    , a.liquidity_index
    , r.reserve_factor
    , r.old_reserve_factor
FROM cross_join_reserve_dates c
LEFT JOIN average_liquidity_rate a
    ON c.date = a.date
    AND c.reserve = a.reserve
LEFT JOIN reserve_factor_data r
    ON c.date = r.date
    AND c.reserve = r.reserve
{% endmacro %}
