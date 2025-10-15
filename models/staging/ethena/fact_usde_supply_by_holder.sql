{{config(materialized="table",snowflake_warehouse="ETHENA")}}

WITH 
    relevant_addresses AS (
        SELECT
            name
            , address
        FROM {{ ref("ethena_relevant_addresses") }}
    ),
    relevant_address_transfers AS (
        SELECT date, address, SUM(amount) AS amount
        FROM (
            SELECT
                DATE(block_timestamp) AS date,
                LOWER(from_address) AS address,
                -SUM(amount) AS amount
            FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
            WHERE LOWER(contract_address) = LOWER('0x4c9EDD5852cd905f086C759E8383e09bff1E68B3')
            AND LOWER(from_address) IN (SELECT LOWER(address) FROM relevant_addresses)
            GROUP BY 1, 2

            UNION ALL

            SELECT
                DATE(block_timestamp) AS date,
                LOWER(to_address) AS address,
                SUM(amount) AS amount
            FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
            WHERE LOWER(contract_address) = LOWER('0x4c9EDD5852cd905f086C759E8383e09bff1E68B3')
            AND LOWER(to_address) IN (SELECT LOWER(address) FROM relevant_addresses)
            GROUP BY 1, 2
        )
        GROUP BY 1, 2
    ),
    date_address_spine AS (
        SELECT date, address
        FROM {{ ref("dim_date_spine") }}
        CROSS JOIN (SELECT DISTINCT address FROM relevant_address_transfers)
        WHERE date >= (SELECT MIN(date) FROM relevant_address_transfers)
        AND date < TO_DATE(SYSDATE())
    )
SELECT
    ds.date,
    CASE
        WHEN ra.name IS NULL THEN 'Other'
        ELSE ra.name
    END AS name,
    ds.address,
    SUM(COALESCE(rat.amount, 0)) OVER (
        PARTITION BY ds.address 
        ORDER BY ds.date
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS balance_native
FROM date_address_spine ds
LEFT JOIN relevant_address_transfers rat
  ON ds.date = rat.date AND LOWER(ds.address) = LOWER(rat.address)
LEFT JOIN relevant_addresses ra
  ON LOWER(ds.address) = LOWER(ra.address)
ORDER BY ds.address, ds.date