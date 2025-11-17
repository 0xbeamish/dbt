{% macro clean_flipside_evm_events(chain, realtime=False) %}
    select
        block_number
        , block_timestamp
        , tx_hash as transaction_hash
        , tx_position as transaction_index
        , event_index
        , contract_address
        , topic_0 as topic_zero
        , topics
        , nullif(concat(coalesce(substring(topic_1, 3), ''), coalesce(substring(topic_2, 3), ''), coalesce(substring(topic_3, 3),'')), '') as topic_data
        , data
    {% if chain == 'sei' %}
        from 
            {{ source('SEI_FLIPSIDE_CORE_EVM', 'fact_event_logs') }}
        left join 
            {{ source('SEI_FLIPSIDE_CORE_EVM', 'fact_transactions') }} ft 
            using (tx_hash)
        where lower(ft.tx_succeeded) = true
        {% if is_incremental() and realtime %}
            and block_timestamp >= (select dateadd('day', -1, max(block_timestamp)) from {{ this }})
        {% elif is_incremental() and not realtime %}
            and block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}
    {% else %}
        from 
            {% if chain == 'arbitrum' %}
                {{ source('ARBITRUM_FLIPSIDE', 'fact_event_logs') }}
            {% elif chain == 'avalanche' %}
                {{ source('AVALANCHE_FLIPSIDE', 'fact_event_logs') }}
            {% elif chain == 'base' %}
                {{ source('BASE_FLIPSIDE', 'fact_event_logs') }}
            {% elif chain == 'bsc' %}
                {{ source('BSC_FLIPSIDE', 'fact_event_logs') }}
            {% elif chain == 'ethereum' %}
                {{ source('ETHEREUM_FLIPSIDE', 'fact_event_logs') }}
            {% elif chain == 'optimism' %}
                {{ source('OPTIMISM_FLIPSIDE', 'fact_event_logs') }}
            {% elif chain == 'polygon' %}
                {{ source('POLYGON_FLIPSIDE', 'fact_event_logs') }}
            {% endif %}
        left join 
            {% if chain == 'arbitrum' %}
                {{ source('ARBITRUM_FLIPSIDE', 'fact_transactions') }}
            {% elif chain == 'avalanche' %}
                {{ source('AVALANCHE_FLIPSIDE', 'fact_transactions') }}
            {% elif chain == 'base' %}
                {{ source('BASE_FLIPSIDE', 'fact_transactions') }}
            {% elif chain == 'bsc' %}
                {{ source('BSC_FLIPSIDE', 'fact_transactions') }}
            {% elif chain == 'ethereum' %}
                {{ source('ETHEREUM_FLIPSIDE', 'fact_transactions') }}
            {% elif chain == 'optimism' %}
                {{ source('OPTIMISM_FLIPSIDE', 'fact_transactions') }}
            {% elif chain == 'polygon' %}
                {{ source('POLYGON_FLIPSIDE', 'fact_transactions') }}
            {% endif %}
            using (tx_hash)
        {% if is_incremental() and realtime %}
            where block_timestamp >= (select dateadd('day', -1, max(block_timestamp)) from {{ this }})
        {% elif is_incremental() and not realtime %}
            where block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}
    {% endif %}
{% endmacro %}
