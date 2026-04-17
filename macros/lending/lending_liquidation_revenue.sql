{% macro aave_liquidation_revenue(chain, protocol, contract_address, version) %}

-- This macro now outputs a clean Aave liquidations table.

with
liquidator_events as (
    select
        block_timestamp
        , {% if chain == "gnosis" %}tx_hash{% else %} transaction_hash as tx_hash{% endif %}
        , event_index
        , decoded_log:liquidator::string as liquidator
        , decoded_log:user::string as user
        , coalesce(decoded_log:collateralAsset::string, decoded_log:collateral::string) as collateral_asset
        , decoded_log:liquidatedCollateralAmount::float as liquidated_collateral_amount
        , coalesce(decoded_log:debtAsset::string, decoded_log:principal::string) as debt_asset
        , decoded_log:debtToCover::float as debt_to_cover
    {% if chain == "gnosis" %}
        from {{ source('GNOSIS_FLIPSIDE_OSS', 'ez_decoded_event_logs') }}
    {% else %}
        from {{ ref('fact_' ~ chain ~ '_decoded_events')}}
    {% endif %}
    where event_name = 'LiquidationCall'
        and contract_address = lower('{{contract_address}}')
        and coalesce(decoded_log:collateralAsset::string, decoded_log:collateral::string) is not null
    {% if is_incremental() %}
        and block_timestamp >= (select dateadd(day, -3, max(block_timestamp)) from {{ this }})
    {% endif %}
    qualify row_number() over (
        partition by {% if chain == "gnosis" %}tx_hash{% else %}transaction_hash{% endif %}, event_index
        order by block_timestamp
    ) = 1
)
, configuration as (
    select
        -- date, -- Since we have not backfilled we will use the latest configuration for each token, once we have backfilled we can get more accurate data by date
        underlying_token,
        PC_DBT_DB.PROD.DECODE_AAVE_CONFIG(configuration, '{{version}}') as configuration,
        -- Note that V2 deployments have no fee so it will appear as 0
        PC_DBT_DB.PROD.DECODE_AAVE_CONFIG(configuration, '{{version}}'):protocol_fee_decimal * 1 as protocol_fee_decimal, -- * 1 required to convert properly from e notation to float.
        PC_DBT_DB.PROD.DECODE_AAVE_CONFIG(configuration, '{{version}}'):liquidation_bonus_decimal * 1 as liquidation_bonus_percent, -- * 1 required to convert properly from e notation to float
    from {{ ref("raw_" ~ protocol ~ "_" ~ chain ~ "_rpc_data") }}
    WHERE configuration is not null
    qualify row_number() over (partition by underlying_token order by extraction_date desc) = 1 -- Update once backfilled
)
, prices_minutely as (
    {% if chain == 'avalanche' %}
        {% set dune_chain = 'avalanche_c' %}
    {% elif chain == 'bsc' %}
        {% set dune_chain = 'bnb' %}
    {% else %}
        {% set dune_chain = chain %}
    {% endif %}
    
    select
        TO_TIMESTAMP_NTZ(CONVERT_TIMEZONE('UTC', timestamp)) as minute -- Will return the date at midnight UTC.
        , '{{ chain }}' as chain
        , contract_address_hex as contract_address
        , decimals
        , symbol
        , price
    from {{ source("DUNE_PRICES", "minute")}}
    where lower(blockchain) = lower('{{ dune_chain }}')
        and lower(contract_address_hex) in (
        SELECT distinct lower(address) FROM (
            SELECT distinct debt_asset as address FROM liquidator_events
            UNION ALL
            SELECT distinct collateral_asset as address FROM liquidator_events
        )
    )
    {% if is_incremental() %}
        and TO_TIMESTAMP_NTZ(CONVERT_TIMEZONE('UTC', timestamp)) >= (select dateadd(day, -3, max(block_timestamp)) from {{ this }})
    {% endif %}
)
select
    block_timestamp::date as date
    , '{{chain}}' as chain
    , '{{protocol}}' as protocol
    , block_timestamp
    , tx_hash
    , event_index
    , liquidator
    , user
    , collateral_asset
    , liquidated_collateral_amount as liquidated_collateral_amount_native
    , liquidated_collateral_amount/pow(10, COALESCE(collateral_price.decimals, 18)) as liquidated_collateral_amount_nominal
    , liquidated_collateral_amount_nominal * collateral_price.price as liquidated_collateral_amount_usd
    , collateral_price.price as collateral_price
    , collateral_price.decimals as collateral_decimals
    , collateral_price.symbol as collateral_symbol
    , debt_asset
    , debt_to_cover as debt_to_cover_native
    , debt_to_cover / pow(10, COALESCE(debt_price.decimals, 18)) as debt_to_cover_nominal
    , debt_to_cover_nominal * debt_price.price as debt_to_cover_usd
    , debt_price.price as debt_price
    , debt_price.decimals as debt_decimals
    , debt_price.symbol as debt_symbol
    
    -- Configuration parameters
    , config.protocol_fee_decimal as protocol_fee_decimal
    , config.liquidation_bonus_percent as liquidation_bonus_decimal -- Format 1.xx
    
    -- Liquidation bonus calculations using the math: b = (e - e / (1 + x))
    , (liquidated_collateral_amount_nominal - liquidated_collateral_amount_nominal / (liquidation_bonus_decimal)) as liquidation_bonus_nominal
    , liquidation_bonus_nominal * collateral_price.price as liquidation_bonus_usd
    
    -- Protocol fee calculations: b2 = b * y
    , liquidation_bonus_nominal * protocol_fee_decimal as protocol_fee_nominal
    , protocol_fee_nominal * collateral_price.price as protocol_fee_usd
    
    -- Additional vital metrics
    , liquidated_collateral_amount_usd - debt_to_cover_usd as gross_liquidation_profit
    , liquidation_bonus_usd - protocol_fee_usd as liquidator_net_bonus_usd
    , liquidated_collateral_amount_nominal - liquidation_bonus_nominal as actual_collateral_liquidated_nominal
    , (liquidated_collateral_amount_nominal - liquidation_bonus_nominal) * collateral_price.price as actual_collateral_liquidated_usd

from liquidator_events le
left join configuration config
    on lower(le.collateral_asset) = lower(config.underlying_token)
left join prices_minutely collateral_price
    on lower(le.collateral_asset) = lower(collateral_price.contract_address)
        and date_trunc('minute', le.block_timestamp) = date_trunc('minute', collateral_price.minute)
left join prices_minutely debt_price
    on lower(le.debt_asset) = lower(debt_price.contract_address)
        and date_trunc('minute', le.block_timestamp) = date_trunc('minute', debt_price.minute)

{% endmacro %}
