{{config(materialized="table",snowflake_warehouse="WORLD_LIBERTY_FINANCIAL")}}

WITH 
    foundation_addresses AS (
        SELECT
            address
        FROM {{ ref("dim_all_addresses_labeled_gold") }}
        WHERE artemis_application_id = 'world_liberty_financial'
        AND chain = 'ethereum'
        AND type = 'treasury'
    ),
    foundation_address_transfers AS (
        SELECT date, address, SUM(amount) AS amount
        FROM (
            SELECT
                DATE(block_timestamp) AS date,
                LOWER(from_address) AS address,
                -SUM(amount) AS amount
            FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
            WHERE LOWER(contract_address) = LOWER('0xdA5e1988097297dCdc1f90D4dFE7909e847CBeF6')
            AND LOWER(from_address) IN (SELECT LOWER(address) FROM foundation_addresses)
            GROUP BY 1, 2

            UNION ALL

            SELECT
                DATE(block_timestamp) AS date,
                LOWER(to_address) AS address,
                SUM(amount) AS amount
            FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
            WHERE LOWER(contract_address) = LOWER('0xdA5e1988097297dCdc1f90D4dFE7909e847CBeF6')
            AND LOWER(to_address) IN (SELECT LOWER(address) FROM foundation_addresses)
            GROUP BY 1, 2
        )
        GROUP BY 1, 2
    ),
    date_address_spine AS (
        SELECT date, address
        FROM {{ ref("dim_date_spine") }}
        CROSS JOIN (SELECT DISTINCT address FROM foundation_address_transfers)
        WHERE date >= (SELECT MIN(date) FROM foundation_address_transfers)
        AND date < TO_DATE(SYSDATE())
    )
SELECT
    ds.date,
    ds.address,
    SUM(COALESCE(fat.amount, 0)) OVER (
        PARTITION BY ds.address 
        ORDER BY ds.date
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS balance_native
FROM date_address_spine ds
LEFT JOIN foundation_address_transfers fat
  ON ds.date = fat.date AND ds.address = fat.address
ORDER BY ds.address, ds.date