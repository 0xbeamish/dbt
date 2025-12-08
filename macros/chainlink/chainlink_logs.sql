{% macro chainlink_logs(chain, topics) %}
    select
        '{{ chain }}' as chain
        , contract_address
        , decoded_log
        , tx_hash
        , block_number
        , block_timestamp
        , event_index
        , origin_from_address as tx_from
        , event_name
        , tx_succeeded AS tx_status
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
    {% if topics is string %} where topics[0]::string = '{{ topics }}'
    {% else %} where topics[0]::string in {{ topics }}
    {%endif%}
    {% if is_incremental() %}
        and block_timestamp >= (select max(block_timestamp) from {{ this }})
    {% endif %}
{% endmacro %}
