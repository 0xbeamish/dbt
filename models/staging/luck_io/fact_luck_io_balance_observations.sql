{{
    config(
        materialized="incremental",
        unique_key=["date", "owner", "mint"],
        snowflake_warehouse="LUCK_IO",
    )
}}

WITH balance_addresses AS (
    SELECT column1 AS owner
    FROM
        VALUES
        ('E1f2ZX387tP8MJweeVRqhrShs8Ge8hpZnJeNGEFKQ7kN')
        , ('4xMajQJ7GSyUpRK2iyaQDN8vHnZpow8NZWuPjeWoYYBc')
        , ('yYWjk6ycNwCPYAjqykJYYDK12geW9JBRi3RqZHu4Rmt')
)

SELECT
    block_timestamp::date AS date
    , owner
    , mint
    , balance
FROM {{ source('SOLANA_FLIPSIDE', 'fact_token_balances') }}
WHERE
    owner IN (SELECT owner FROM balance_addresses)
    {% if is_incremental() %}
        AND block_timestamp
        >= (SELECT DATEADD('day', -3, MAX(t."DATE")) FROM {{ this }} AS t)
    {% endif %}
QUALIFY
    ROW_NUMBER() OVER (
        PARTITION BY block_timestamp::date, owner, mint
        ORDER BY block_timestamp DESC
    ) = 1
