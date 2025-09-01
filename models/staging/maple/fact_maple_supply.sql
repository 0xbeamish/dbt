{{ 
    config(
        materialized="table",
        snowflake_warehouse="MAPLE",
    )
}}

WITH
    locked_supply AS (
        SELECT 
            date, 
            SUM(balance_native) AS locked_supply_native
        FROM {{ref('fact_maple_treasury')}}
        WHERE 1=1
            AND LOWER(contract_address) = LOWER('0x33349B282065b0284d756F0577FB39c158F935e6')
            AND LOWER(address) IN (
                LOWER('0xd6d4Bcde6c816F17889f1Dd3000aF0261B03a196')
                , LOWER('0x4c3b453652cc3dd5d004d594e216f44d7541ea61')
            )
            AND date BETWEEN '2021-04-28' AND '2023-03-31'
        GROUP BY 1
        ORDER BY date DESC
    ) 
    , date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date < to_date(sysdate()) 
            AND date >= (SELECT MIN(date) FROM locked_supply)
    )
    , foundation_owned_maple_pre_vesting as (
        SELECT
            date, 
            SUM(balance_native) AS foundation_owned_balance_native
        FROM {{ref('fact_maple_treasury')}}
        WHERE 1=1
            AND LOWER(contract_address) = LOWER('0x33349B282065b0284d756F0577FB39c158F935e6')
            AND LOWER(address) IN (
                LOWER('0xa7cC8d3E64EA81670181B005A476D0cA46E4C1fc')
                , LOWER('0x6a01C16EB312B80535F4799E4BF7522B715AAcfF')
                , LOWER('0xa9466eabd096449d650d5aeb0dd3da6f52fd0b19')
            )
            AND date BETWEEN '2021-04-28' AND '2023-03-31'
        GROUP BY 1
    )
    , foundation_owned_maple_post_vesting as (
        SELECT
            date, 
            SUM(balance_native) AS foundation_owned_balance_native
        FROM {{ref('fact_maple_treasury')}}
        WHERE 1=1
            AND LOWER(contract_address) = LOWER('0x33349B282065b0284d756F0577FB39c158F935e6')
            AND date >= '2023-04-01'
        GROUP BY 1
    )
    , foundation_owned_maple AS (
        SELECT 
            date
            , foundation_owned_balance_native
        FROM foundation_owned_maple_pre_vesting
        UNION ALL
        SELECT 
            date
            , foundation_owned_balance_native
        FROM foundation_owned_maple_post_vesting
    )
    , maple_migrated AS (
        SELECT
            DATE(block_timestamp) AS date
            , SUM(amount) AS maple_migrated_amount
        FROM {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
        WHERE 1=1 
            AND LOWER(contract_address) = LOWER('0x33349B282065b0284d756F0577FB39c158F935e6')
            AND LOWER(to_address) = LOWER('0x9c9499edD0cd2dCBc3C9Dd5070bAf54777AD8F2C')
        GROUP BY 1
    )
    , final AS (
        SELECT 
            ds.date
            , COALESCE(ls.locked_supply_native, 0) AS locked_supply_native
            , COALESCE(fom.foundation_owned_balance_native, 0) AS foundation_owned_balance_native 
            , SUM(COALESCE(mm.maple_migrated_amount, 0)) OVER (ORDER BY date) AS maple_migrated_amount
        FROM date_spine ds
        LEFT JOIN locked_supply ls USING (date)
        LEFT JOIN foundation_owned_maple fom USING (date)
        LEFT JOIN maple_migrated mm USING (date)
    )
SELECT
    final.date
    , 10000000 AS max_supply_native
    , 10000000 - final.maple_migrated_amount AS total_supply_native
    , final.locked_supply_native
    , final.foundation_owned_balance_native
    , total_supply_native - final.foundation_owned_balance_native AS issued_supply_native
    , issued_supply_native - final.locked_supply_native AS circulating_supply_native
FROM final