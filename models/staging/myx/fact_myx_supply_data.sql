{{config(enabled=false,materialized="table",snowflake_warehouse="MYX")}}

WITH 
    max_supply AS (
        SELECT
            DATE(block_timestamp) AS date
            , SUM(amount) AS myx_mints
        FROM {{ source('BSC_FLIPSIDE', 'ez_token_transfers') }}
        WHERE 1=1
            AND LOWER(contract_address) = LOWER('0xd82544bf0dfe8385ef8fa34d67e6e4940cc63e16')
            AND LOWER(from_address) = LOWER('0x0000000000000000000000000000000000000000')
        GROUP BY 1
    )
    , foundation_balances AS (
        SELECT
            date
            , SUM(COALESCE(balance_native, 0)) AS foundation_owned_balance_native
        FROM {{ ref('fact_myx_foundation_balances') }}
        WHERE LOWER(contract_address) = LOWER('0xd82544bf0dfe8385ef8fa34d67e6e4940cc63e16')
        GROUP BY 1
    )
    , date_spine AS (
        SELECT
            date
        FROM {{ ref('dim_date_spine') }}
        WHERE date < to_date(sysdate())
        AND date >= (SELECT MIN(date) FROM max_supply)
    )

SELECT
    ds.date
    , SUM(COALESCE(ms.myx_mints, 0)) OVER (ORDER BY date) AS max_supply_native
    , max_supply_native AS total_supply_native
    , total_supply_native - fb.foundation_owned_balance_native AS issued_supply_native
    , issued_supply_native AS circulating_supply_native
FROM date_spine ds
LEFT JOIN max_supply ms USING (date)
LEFT JOIN foundation_balances fb USING (date)

