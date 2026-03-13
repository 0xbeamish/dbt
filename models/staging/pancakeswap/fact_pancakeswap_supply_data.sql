{{
    config(
        materialized="incremental",
        unique_key="date",
        snowflake_warehouse="PANCAKESWAP_SM"
    )
}}

WITH
    date_spine AS (
        SELECT date
        FROM {{ref("dim_date_spine")}}
        WHERE date >= '2020-10-03' AND date < to_date(sysdate())
        {% if is_incremental() %}
            AND date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
        {% endif %}
    )
    , masterchef_v3_balances AS (
        SELECT
            date
            , SUM(balance) AS cake_balance
        FROM {{ ref('fact_pancakeswap_ethereum_treasury_balances') }}
        WHERE LOWER(contract_address) = LOWER('0x152649eA73beAb28c5b49B26eb48f7EAD6d4c898')
        GROUP BY 1

        UNION ALL

        SELECT
            date
            , SUM(balance) AS cake_balance
        FROM {{ ref('fact_pancakeswap_bsc_treasury_balances') }}
        WHERE LOWER(contract_address) = LOWER('0x0E09FaBB73Bd3Ade0a17ECC321fD13a19e81cE82')
        GROUP BY 1

        UNION ALL

        SELECT
            date
            , SUM(balance) AS cake_balance
        FROM {{ ref('fact_pancakeswap_base_treasury_balances') }}
        WHERE LOWER(contract_address) = LOWER('0x3055913c90Fcc1A6CE9a358911721eEb942013A1')
        GROUP BY 1

        UNION ALL

        SELECT
            date
            , SUM(balance) AS cake_balance
        FROM {{ ref('fact_pancakeswap_arbitrum_treasury_balances') }}
        WHERE LOWER(contract_address) = LOWER('0x1b896893dfc86bb67Cf57767298b9073D2c1bA2c')
        GROUP BY 1
    )
    , masterchef_and_treasury_balances AS (
        SELECT
            date
            , SUM(cake_balance) AS treasury_balance
        FROM masterchef_v3_balances
        GROUP BY 1
    )
    , mints_and_burns AS (
        SELECT
            date
            , mints
            , burns
            , SUM(mints) OVER (ORDER BY date) AS cumulative_mints
            , SUM(burns) OVER (ORDER BY date) AS cumulative_burns
        FROM {{ ref('fact_pancakeswap_bsc_mints_and_burns') }}
    )
    , ve_locked_supply AS (
        SELECT
            date
            , SUM(balance) AS ve_locked_supply
        FROM {{ ref('fact_pancakeswap_bsc_pool_balances') }}
        WHERE LOWER(contract_address) = LOWER('0x0E09FaBB73Bd3Ade0a17ECC321fD13a19e81cE82')
        GROUP BY 1
    )

SELECT
    date_spine.date
    , mints_and_burns.cumulative_mints - mints_and_burns.cumulative_burns AS total_supply
    , total_supply - COALESCE(masterchef_and_treasury_balances.treasury_balance, 0) AS issued_supply
    , issued_supply - COALESCE(ve_locked_supply.ve_locked_supply, 0) AS circulating_supply
FROM date_spine
LEFT JOIN masterchef_and_treasury_balances USING (date)
LEFT JOIN mints_and_burns USING (date)
LEFT JOIN ve_locked_supply USING (date)
