{{ 
    config(
        materialized="table",
        snowflake_warehouse="MAPLE",
    )
}}

WITH 
    max_supply AS (
        SELECT
            DATE(block_timestamp) AS date
            , SUM(amount) AS syrup_mints
        FROM {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
        WHERE 1=1
            AND LOWER(contract_address) = LOWER('0x643C4E15d7d62Ad0aBeC4a9BD4b001aA3Ef52d66')
            AND LOWER(from_address) = LOWER('0x0000000000000000000000000000000000000000')
        GROUP BY 1
    )
    , emissions AS (
        SELECT
            DATE(block_timestamp) AS date
            , SUM(amount) AS syrup_mints
        FROM {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
        WHERE 1=1
            AND LOWER(contract_address) = LOWER('0x643C4E15d7d62Ad0aBeC4a9BD4b001aA3Ef52d66')
            AND LOWER(from_address) = LOWER('0x0000000000000000000000000000000000000000')
            AND LOWER(to_address) <> LOWER('0x9c9499edd0cd2dcbc3c9dd5070baf54777ad8f2c')
        GROUP BY 1        
    )
    , burns AS (
        SELECT
            DATE(block_timestamp) AS date
            , SUM(amount) AS syrup_burns
        FROM {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
        WHERE 1=1
            AND LOWER(contract_address) = LOWER('0x643C4E15d7d62Ad0aBeC4a9BD4b001aA3Ef52d66')
            AND LOWER(to_address) = LOWER('0x0000000000000000000000000000000000000000')
        GROUP BY 1       
    )
    , unclaimed_syrup AS (
        SELECT
            date
            , SUM(balance_native) AS unclaimed_balance_native
        FROM {{ref('fact_maple_migration')}}
        WHERE 1=1
            AND LOWER(contract_address) = LOWER('0x643C4E15d7d62Ad0aBeC4a9BD4b001aA3Ef52d66')
        GROUP BY 1
    )
    , foundation_owned_syrup AS (
        SELECT
            date
            , SUM(balance_native) AS foundation_owned_balance_native
        FROM {{ref('fact_maple_treasury')}}
        WHERE 1=1
            AND LOWER(contract_address) = LOWER('0x643C4E15d7d62Ad0aBeC4a9BD4b001aA3Ef52d66')
        GROUP BY 1
    )
    , date_spine AS (
        SELECT
            date
        FROM {{ ref("dim_date_spine") }}
        WHERE date < to_date(sysdate()) 
            AND date >= (SELECT MIN(date) FROM max_supply)
    )
    , final AS (
        SELECT
            ds.date
            , SUM(COALESCE(ms.syrup_mints, 0)) OVER (ORDER BY date) AS cumulative_syrup_mints
            , SUM(COALESCE(bs.syrup_burns, 0)) OVER (ORDER BY date) AS cumulative_syrup_burns
            , COALESCE(es.syrup_mints, 0) AS gross_emissions_native
            , fom.foundation_owned_balance_native
            , us.unclaimed_balance_native
        FROM date_spine ds
        LEFT JOIN max_supply ms USING (date)
        LEFT JOIN emissions es USING (date)
        LEFT JOIN foundation_owned_syrup fom USING (date)
        LEFT JOIN unclaimed_syrup us USING (date)
        LEFT JOIN burns bs USING (date)
    )
SELECT
    date
    , cumulative_syrup_mints AS max_supply_native
    , max_supply_native - cumulative_syrup_burns - unclaimed_balance_native AS total_supply_native
    , total_supply_native - foundation_owned_balance_native AS issued_supply_native
    , issued_supply_native AS circulating_supply_native
    , gross_emissions_native
FROM final