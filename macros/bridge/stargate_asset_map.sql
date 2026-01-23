{% macro stargate_asset_map(chain, token_messaging_address, stg_native_pool_address=None, wrapped_native_token_address=None)%}
{% if chain == "sei" %}
-- SEI uses Dune tables
with
    stargate_pools as (
        select
            contract_address_hex as token_messaging_address
            , '0x' || substr(data_hex, 27, 40) as stargate_implementation_pool
        from {{ source('sei_dune', 'logs') }}
        where topic0_hex = '0xac53470cf8e9e3d673caa7d47cd7db36c0d38cf37fc147c70c92bc0c1c4734f5'
            and lower(contract_address_hex) = lower('{{token_messaging_address}}')
        {% if is_incremental() %}
            and CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', block_time) >= (select dateadd('day', -3, max(last_modified_timestamp)) from {{ this }})
        {% endif %}
    )
    , deploy_traces as (
        select
            t.*
            , stargate_implementation_pool
            , stargate_pools.token_messaging_address
        from {{ source('sei_dune', 'traces') }} t
        inner join stargate_pools on lower(t.to_hex) = lower(stargate_implementation_pool)
            and t.type = 'CREATE'
    )
    , contract_addr_table as (
        select *
        from {{ ref('dim_coingecko_token_map')}}
    )
    , pool_to_token_map as (
        select
            stargate_implementation_pool
            , token_messaging_address
            {% if stg_native_pool_address %}
                , case
                    when lower(to_hex) = lower('{{stg_native_pool_address}}') then lower('{{wrapped_native_token_address}}')
                    else '0x' || SUBSTR(input_hex, -552, 40)
                end as token_address
            {% else %}
                , '0x' || SUBSTR(input_hex, -552, 40) as token_address
            {% endif %}
        from deploy_traces
    )
select
    token_messaging_address
    , stargate_implementation_pool
    , token_address
    , decimals
    , case when '{{chain}}' = 'sei' and lower(token_address) = lower('{{wrapped_native_token_address}}') then 'ETH' else symbol end as symbol
    , sysdate()::timestamp as last_modified_timestamp
from pool_to_token_map
left join contract_addr_table on lower(contract_address) = lower(token_address)

{% else %}
-- Other chains use Flipside
with
    stargate_pools as (
        select
            contract_address as token_messaging_address
            , '0x' || substr(data, 27, 40) as stargate_implementation_pool
        {% if chain == "arbitrum" %}
            from {{ source('ARBITRUM_FLIPSIDE', 'fact_event_logs') }}
        {% elif chain == "avalanche" %}
            from {{ source('AVALANCHE_FLIPSIDE', 'fact_event_logs') }}
        {% elif chain == "base" %}
            from {{ source('BASE_FLIPSIDE', 'fact_event_logs') }}
        {% elif chain == "bsc" %}
            from {{ source('BSC_FLIPSIDE', 'fact_event_logs') }}
        {% elif chain == "ethereum" %}
            from {{ source('ETHEREUM_FLIPSIDE', 'fact_event_logs') }}
        {% elif chain == "optimism" %}
            from {{ source('OPTIMISM_FLIPSIDE', 'fact_event_logs') }}
        {% elif chain == "polygon" %}
            from {{ source('POLYGON_FLIPSIDE', 'fact_event_logs') }}
        {% endif %}
        where topics[0]::string = '0xac53470cf8e9e3d673caa7d47cd7db36c0d38cf37fc147c70c92bc0c1c4734f5' and lower(contract_address) = lower('{{token_messaging_address}}')
        {% if is_incremental() %}
            and block_timestamp >= (select dateadd('day', -3, max(last_modified_timestamp)) from {{ this }})
        {% endif %}
    )
    , deploy_traces as (
        select *
        {% if chain == "arbitrum" %}
            from {{ source('ARBITRUM_FLIPSIDE', 'fact_traces') }}
        {% elif chain == "avalanche" %}
            from {{ source('AVALANCHE_FLIPSIDE', 'fact_traces') }}
        {% elif chain == "base" %}
            from {{ source('BASE_FLIPSIDE', 'fact_traces') }}
        {% elif chain == "bsc" %}
            from {{ source('BSC_FLIPSIDE', 'fact_traces') }}
        {% elif chain == "ethereum" %}
            from {{ source('ETHEREUM_FLIPSIDE', 'fact_traces') }}
        {% elif chain == "optimism" %}
            from {{ source('OPTIMISM_FLIPSIDE', 'fact_traces') }}
        {% elif chain == "polygon" %}
            from {{ source('POLYGON_FLIPSIDE', 'fact_traces') }}
        {% endif %}
        inner join stargate_pools on lower(to_address) = lower(stargate_implementation_pool)
            and type = 'CREATE'
    )
    , contract_addr_table as (
        select *
        from {{ ref('dim_coingecko_token_map')}}
    )
    , pool_to_token_map as (
        select
            stargate_implementation_pool
            , token_messaging_address
            {% if stg_native_pool_address %}
                , case
                    when lower(to_address) = lower('{{stg_native_pool_address}}') then lower('{{wrapped_native_token_address}}')
                    else '0x' || SUBSTR(input, -552, 40)
                end as token_address
            {% else %}
                , '0x' || SUBSTR(input, -552, 40) as token_address
            {% endif %}
        from deploy_traces
    )
select
    token_messaging_address
    , stargate_implementation_pool
    , token_address
    , decimals
    , case when '{{chain}}' = 'sei' and lower(token_address) = lower('{{wrapped_native_token_address}}') then 'ETH' else symbol end as symbol
    , sysdate()::timestamp as last_modified_timestamp
from pool_to_token_map
left join contract_addr_table on lower(contract_address) = lower(token_address)
{% endif %}
{% endmacro %}
