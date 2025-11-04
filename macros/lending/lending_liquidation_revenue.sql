{% macro aave_liquidation_revenue(chain, protocol, contract_address) %}
with
liquidator_events as (
    select 
        block_timestamp
        , {% if chain in ['plasma', 'linea'] %}transaction_hash as tx_hash{% else %}tx_hash{% endif %}
        , event_index
        , decoded_log:liquidator::string as liquidator
        , decoded_log:user::string as user
        , coalesce(decoded_log:collateralAsset::string, decoded_log:collateral::string) as collateral_asset
        , decoded_log:liquidatedCollateralAmount::float as liquidated_collateral_amount
        , coalesce(decoded_log:debtAsset::string, decoded_log:principal::string) as debt_asset
        , decoded_log:debtToCover::float as debt_to_cover
    {% if chain in ['plasma', 'linea'] %}
    from {{ ref('fact_' ~ chain ~ '_decoded_events')}}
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
        {{ source('GNOSIS_FLIPSIDE', 'ez_decoded_event_logs') }}
    {% elif chain == "optimism" %}
        {{ source('OPTIMISM_FLIPSIDE', 'ez_decoded_event_logs') }}
    {% elif chain == "polygon" %}
        {{ source('POLYGON_FLIPSIDE', 'ez_decoded_event_logs') }}
    {% endif %}
    {% endif %}
    where event_name = 'LiquidationCall'
        and contract_address = lower('{{contract_address}}')
    {% if is_incremental() %}
        and block_timestamp >= (select max(block_timestamp) from {{ this }})
    {% endif %}
)
{% if chain in ['plasma', 'linea'] %}
, prices as (
    {{ get_multiple_coingecko_price_with_latest(chain) }}
)
{% endif %}
select
    block_timestamp::date as date
    , '{{chain}}' as chain
    , '{{protocol}}' as protocol
    , block_timestamp
    , tx_hash
    , event_index
    , collateral_asset
    , liquidated_collateral_amount/pow(10, collateral_price.decimals) as collateral_amount_nominal
    , collateral_amount_nominal * collateral_price.price as collateral_amount_usd
    , debt_asset
    , debt_to_cover / pow(10, debt_price.decimals) as debt_amount_nominal
    , debt_amount_nominal * debt_price.price as debt_amount_usd
    , collateral_amount_usd - debt_amount_usd as liquidation_revenue
from liquidator_events

{% if chain in ['plasma', 'linea'] %}

left join prices collateral_price
    on lower(collateral_asset) = lower(collateral_price.contract_address)
        and block_timestamp::date = collateral_price.date
left join prices debt_price
    on lower(debt_asset) = lower(debt_price.contract_address)
        and block_timestamp::date = debt_price.date

{% else %}

left join 
{% if chain == "arbitrum" %}
    {{ source('ARBITRUM_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
{% elif chain == "avalanche" %}
    {{ source('AVALANCHE_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
{% elif chain == "base" %}
    {{ source('BASE_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
{% elif chain == "bsc" %}
    {{ source('BSC_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
{% elif chain == "ethereum" %}
    {{ source('ETHEREUM_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
{% elif chain == "gnosis" %}
    {{ source('GNOSIS_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
{% elif chain == "optimism" %}
    {{ source('OPTIMISM_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
{% elif chain == "polygon" %}
    {{ source('POLYGON_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
{% endif %} collateral_price
    on lower(collateral_asset) = lower(collateral_price.token_address)
        and date_trunc(hour, block_timestamp) = hour
left join 
{% if chain == "arbitrum" %}
    {{ source('ARBITRUM_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
{% elif chain == "avalanche" %}
    {{ source('AVALANCHE_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
{% elif chain == "base" %}
    {{ source('BASE_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
{% elif chain == "bsc" %}
    {{ source('BSC_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
{% elif chain == "ethereum" %}
    {{ source('ETHEREUM_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
{% elif chain == "gnosis" %}
    {{ source('GNOSIS_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
{% elif chain == "optimism" %}
    {{ source('OPTIMISM_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
{% elif chain == "polygon" %}
    {{ source('POLYGON_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
{% endif %} debt_price
    on lower(debt_asset) = lower(debt_price.token_address)
        and date_trunc(hour, block_timestamp) = debt_price.hour

{% endif %}

{% endmacro %}