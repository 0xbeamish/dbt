{% macro uniswap_v4_pools_created(contract_address, chain) %}
    SELECT
        BLOCK_TIMESTAMP,
        '{{ chain }}' AS chain,
        decoded_log:"id"::STRING AS pool_id,
        LOWER(decoded_log:"currency0"::STRING) AS token0,
        LOWER(decoded_log:"currency1"::STRING) AS token1,
        decoded_log:"fee"::NUMBER AS fee,
        decoded_log
    FROM
        {% if chain == 'arbitrum' %}
            {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }}
        {% elif chain == 'avalanche' %}
            {{ source('AVALANCHE_FLIPSIDE', 'ez_decoded_event_logs') }}
        {% elif chain == 'base' %}
            {{ source('BASE_FLIPSIDE', 'ez_decoded_event_logs') }}
        {% elif chain == 'bsc' %}
            {{ source('BSC_FLIPSIDE', 'ez_decoded_event_logs') }}
        {% elif chain == 'ethereum' %}
            {{ source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs') }}
        {% elif chain == 'optimism' %}
            {{ source('OPTIMISM_FLIPSIDE', 'ez_decoded_event_logs') }}
        {% elif chain == 'polygon' %}
            {{ source('POLYGON_FLIPSIDE', 'ez_decoded_event_logs') }}
        {% endif %}
    WHERE LOWER(contract_address) = LOWER('{{ contract_address }}')
    AND event_name = 'Initialize'
    AND decoded_log IS NOT NULL
        QUALIFY ROW_NUMBER() OVER (
        PARTITION BY decoded_log:"id"::STRING
        ORDER BY block_number ASC, event_index ASC
        ) = 1
    {% if is_incremental() %}
        and block_timestamp >= dateadd(day, -3, to_date(sysdate()))
    {% else %}
        and block_timestamp >= '2025-01-01'
    {% endif %}
{% endmacro %}
