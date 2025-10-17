{{
    config(
        materialized="table",
        snowflake_warehouse="WORLD_LIBERTY_FINANCIAL",
    )
}}

WITH 
    wlfi_mints AS (
        WITH mints AS (
            SELECT
                DATE(block_timestamp) AS date,
                SUM(amount) AS mints_native
            FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
            WHERE LOWER(contract_address) = LOWER('0xdA5e1988097297dCdc1f90D4dFE7909e847CBeF6')
            AND LOWER(from_address) = '0x0000000000000000000000000000000000000000'
            GROUP BY 1        
        )
        SELECT
            date,
            SUM(mints_native) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_mints_native
        FROM mints
    )
    , wlfi_burns AS (
        WITH burns AS (
            SELECT
                DATE(block_timestamp) AS date,
                SUM(amount) AS burns_native
            FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
            WHERE LOWER(contract_address) = LOWER('0xdA5e1988097297dCdc1f90D4dFE7909e847CBeF6')
            AND LOWER(to_address) = '0x0000000000000000000000000000000000000000'
            GROUP BY 1        
        )
        SELECT
            date,
            SUM(burns_native) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_burns_native
        FROM burns
    )
    , foundation_balances AS (
        SELECT
            date,
            SUM(balance_native) AS foundation_owned_balance_native
        FROM {{ ref('fact_world_liberty_financial_foundation_balances') }}
        GROUP BY 1
    )
    , vesting_balances AS (
        SELECT
            date,
            SUM(balance_native) AS vesting_balance_native
        FROM {{ ref('fact_world_liberty_financial_vesting_balances') }}
        GROUP BY 1
    )
    , date_spine AS (
        SELECT date
        FROM {{ ref('dim_date_spine') }}
        WHERE date >= (SELECT MIN(date) FROM wlfi_mints)
          AND date < TO_DATE(SYSDATE())
    )

SELECT
    ds.date,
    LAST_VALUE(wm.cumulative_mints_native IGNORE NULLS) OVER (ORDER BY ds.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS max_supply_native
    , max_supply_native - COALESCE(LAST_VALUE(wb.cumulative_burns_native IGNORE NULLS) OVER (ORDER BY ds.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW), 0) AS total_supply_native
    , foundation_owned_balance_native
    , total_supply_native - COALESCE(foundation_owned_balance_native, 0) AS outstanding_supply_native
    , vesting_balance_native
    , outstanding_supply_native - COALESCE(vesting_balance_native, 0) AS circulating_supply_native
FROM date_spine ds
LEFT JOIN wlfi_mints wm USING (date)
LEFT JOIN wlfi_burns wb USING (date)
LEFT JOIN foundation_balances fb USING (date)
LEFT JOIN vesting_balances vb USING (date)
ORDER BY ds.date