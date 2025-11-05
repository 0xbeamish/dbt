{% macro uniswap_v4_tvl_by_token(contract_address, chain, wrapped_token) %}
WITH hooks AS (
    SELECT DISTINCT LOWER(decoded_log:hooks::string) AS address
    FROM {{ ref('fact_uniswap_v4_' ~ chain ~ '_pools_created') }}
    WHERE decoded_log:hooks::string IS NOT NULL
      AND LOWER(decoded_log:hooks::string) <> '0x0000000000000000000000000000000000000000'
),
addr AS (
    SELECT address FROM hooks
    UNION
    SELECT LOWER('{{ contract_address }}') AS address
),
balance AS (
    SELECT
        b.block_timestamp::date AS date,
        CASE
            WHEN b.contract_address ILIKE '%native%'
            THEN lower('{{ wrapped_token }}')
            ELSE LOWER(b.contract_address)
        END AS token,
        MAX(CASE
            WHEN b.contract_address ILIKE '%native%'
            THEN b.balance_token * 1e18
            ELSE b.balance_token
        END) AS balance_raw
    FROM {{ ref('fact_' ~ chain ~ '_address_balances_by_token') }} b
        JOIN addr a
        ON LOWER(b.address) = a.address
    WHERE b.balance_token IS NOT NULL
        AND b.balance_token > 0
        {% if is_incremental() %}
            and block_timestamp >= dateadd(day, -3, to_date(sysdate()))
        {% else %}
            and block_timestamp >= '2025-01-01'
        {% endif %}
    GROUP BY 1, 2
),
price AS (
    SELECT
        LOWER(token_address) AS token,
        DATE_TRUNC('day', hour) AS date,
        AVG(price) AS price,
        ANY_VALUE(decimals) AS decimals
    FROM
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
    {% elif chain == "optimism" %}
        {{ source('OPTIMISM_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
    {% elif chain == "POLYGON" %}
        {{ source('POLYGON_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
    {% endif %}
    {% if is_incremental() %}
        where date >= dateadd(day, -3, to_date(sysdate()))
    {% else %}
        where date >= '2025-01-01'
    {% endif %}
    GROUP BY 1, 2
),
token_start_dates AS (
    SELECT
        token,
        MIN(date) AS first_date
    FROM balance
    GROUP BY token
),
date_spine AS (
    SELECT
        ds.date,
        '{{ chain }}' AS chain,
        tsd.token
    FROM {{ ref("dim_date_spine") }} ds
    CROSS JOIN token_start_dates tsd
    WHERE ds.date >= tsd.first_date
      AND ds.date < TO_DATE(SYSDATE())
),
balance_forward_filled AS (
    SELECT
        ds.date,
        ds.chain,
        ds.token,
        LAST_VALUE(b.balance_raw IGNORE NULLS) OVER (
            PARTITION BY ds.token ORDER BY ds.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS balance_raw
    FROM date_spine ds
    LEFT JOIN balance b
        ON ds.date = b.date
        AND ds.token = b.token
)
SELECT
    bff.date,
    bff.chain,
    bff.token,
    (bff.balance_raw / COALESCE(POWER(10, px.decimals), 18)) * px.price AS tvl
FROM balance_forward_filled bff
LEFT JOIN price px
    ON LOWER(bff.token) = px.token
    AND bff.date = px.date
WHERE (bff.balance_raw / COALESCE(POWER(10, px.decimals), 18)) * px.price IS NOT NULL
  AND (bff.balance_raw / COALESCE(POWER(10, px.decimals), 18)) * px.price < 1000000000
{% endmacro %}
