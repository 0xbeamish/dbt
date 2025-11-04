{% macro get_layerzero_dvn_fees_for_chain(chain) %}

WITH fee_exploded AS (
        SELECT
            date(block_timestamp) AS date,
            value::NUMBER AS fee
        FROM
            {% if chain == "arbitrum" %}
                {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }}
            {% elif chain == "avalanche" %}
                {{ source('AVALANCHE_FLIPSIDE', 'ez_decoded_event_logs') }}
            {% elif chain == "base" %}
                {{ source('BASE_FLIPSIDE', 'ez_decoded_event_logs') }}
            {% elif chain == "blast" %}
                {{ source('BLAST_FLIPSIDE', 'ez_decoded_event_logs') }}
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
            {% endif %},
            LATERAL FLATTEN(input => decoded_log['fees']) 
        WHERE
            event_name = 'DVNFeePaid'
        {% if is_incremental() %}
            and date(block_timestamp) >= (
                select dateadd('day', -1, max(date))
                from {{ this }}
                )
        {% endif %}
        ),
        total_fees_native AS (
            SELECT
                date,
                SUM(fee) / 1e18 AS total_fees_native
            FROM
                fee_exploded
            GROUP BY
                date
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
                {% if chain == 'gnosis' %}
                    AND symbol = 'XDAI'
                {% endif %}
            GROUP BY 1
        )
        SELECT
            t.date,
            t.total_fees_native,
            p.price,
            t.total_fees_native * p.price AS total_fees_usd,
            '{{chain}}' as chain  
        FROM
            total_fees_native t
        INNER JOIN
          prices p
        ON
            t.date = p.date

{% endmacro %}