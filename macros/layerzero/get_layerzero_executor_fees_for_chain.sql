{% macro get_layerzero_executor_fees_for_chain(chain) %}

    WITH 
        fee_exploded AS (
            SELECT 
                date(block_timestamp) as date,
                SUM(PC_DBT_DB.PROD.HEX_TO_INT(substr(data, 67, 64))::number / 1e18) as eth_amount
            FROM 
            {% if chain == "arbitrum" %}
                {{ source('ARBITRUM_FLIPSIDE', 'fact_event_logs') }}
            {% elif chain == "avalanche" %}
                {{ source('AVALANCHE_FLIPSIDE', 'fact_event_logs') }}
            {% elif chain == "base" %}
                {{ source('BASE_FLIPSIDE', 'fact_event_logs') }}
            {% elif chain == "blast" %}
                {{ source('BLAST_FLIPSIDE', 'fact_event_logs') }}
            {% elif chain == "bsc" %}
                {{ source('BSC_FLIPSIDE', 'fact_event_logs') }}
            {% elif chain == "ethereum" %}
                {{ source('ETHEREUM_FLIPSIDE', 'fact_event_logs') }}
            {% elif chain == "gnosis" %}
                {{ source('GNOSIS_FLIPSIDE', 'fact_event_logs') }}
            {% elif chain == "optimism" %}
                {{ source('OPTIMISM_FLIPSIDE', 'fact_event_logs') }}
            {% elif chain == "polygon" %}
                {{ source('POLYGON_FLIPSIDE', 'fact_event_logs') }}
            {% endif %}
            WHERE topics[0] = '0x61ed099e74a97a1d7f8bb0952a88ca8b7b8ebd00c126ea04671f92a81213318a'
            {% if is_incremental() %}
                and date(block_timestamp) >= (
                    select dateadd('day', -1, max(date))
                    from {{ this }}
                    )
            {% endif %}
            GROUP BY date(block_timestamp)
        ),
        prices AS (
            SELECT
                date(hour) AS date,
                avg(price) as price
            FROM
                {% if chain == "arbitrum" %}
                    {{ source('ARBITRUM_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
                {% elif chain == "avalanche" %}
                    {{ source('AVALANCHE_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
                {% elif chain == "base" %}
                    {{ source('BASE_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
                {% elif chain == "blast" %}
                    {{ source('BLAST_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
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
                {% endif %}
            WHERE 
                is_native = True
            GROUP BY 1
        )
        SELECT
            f.date,
            f.eth_amount,
            p.price,
            f.eth_amount * p.price AS total_fees_usd,
            '{{chain}}' as chain  
        FROM
            fee_exploded f
        INNER JOIN
          prices p
        ON
            f.date = p.date

{% endmacro %}