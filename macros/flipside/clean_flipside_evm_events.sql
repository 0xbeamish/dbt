{% macro clean_flipside_evm_events(chain, realtime=False) %}
    {% if chain == 'sei' %}
        -- SEI uses Dune instead of Flipside
        select
            logs.block_number
            , CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', logs.block_time) as block_timestamp
            , logs.tx_hash_hex as transaction_hash
            , logs.tx_index as transaction_index
            , logs.index as event_index
            , logs.contract_address_hex as contract_address
            , logs.topic0_hex as topic_zero
            , ARRAY_COMPACT(ARRAY_CONSTRUCT(logs.topic0_hex, logs.topic1_hex, logs.topic2_hex, logs.topic3_hex)) AS topics
            , nullif(concat(coalesce(substring(logs.topic1_hex, 3), ''), coalesce(substring(logs.topic2_hex, 3), ''), coalesce(substring(logs.topic3_hex, 3),'')), '') as topic_data
            , logs.data_hex as data
        from {{ source('sei_dune', 'logs') }} logs
        left join {{ source('sei_dune', 'transactions') }} txn
            on logs.tx_hash_hex = txn.hash_hex
        where txn.success = true
        {% if is_incremental() and realtime %}
            and CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', logs.block_time) >= (select dateadd('day', -1, max(block_timestamp)) from {{ this }})
        {% elif is_incremental() and not realtime %}
            and CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', logs.block_time) >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}
        qualify row_number() over (partition by logs.tx_hash_hex, logs.index order by logs.block_time desc) = 1
    {% else %}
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
        qualify row_number() over (partition by tx_hash, event_index order by block_timestamp desc) = 1
    {% endif %}
{% endmacro %}
