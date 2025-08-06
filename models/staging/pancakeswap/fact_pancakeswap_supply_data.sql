{{
    config( 
        materialized="table",
        snowflake_warehouse="PANCAKESWAP_SM"
    )
}}

WITH 
    date_spine AS (
        SELECT date
        FROM {{ref("dim_date_spine")}}
        WHERE date >= '2020-10-03' AND date < to_date(sysdate())
    )
    , masterchef_and_treasury_balances AS (
        WITH 
            masterchef_v3_ethereum AS (
                {{ forward_filled_address_balances('ethereum', 'pancakeswap', 'treasury') }}
            )
            , masterchef_v3_bsc AS (
                {{ forward_filled_address_balances('bsc', 'pancakeswap', 'treasury') }}
            )
            , masterchef_v3_base AS (
                {{ forward_filled_address_balances('base', 'pancakeswap', 'treasury') }}
            )
            , masterchef_v3_arbitrum AS (
                {{ forward_filled_address_balances('arbitrum', 'pancakeswap', 'treasury') }}
            )
            , masterchef_v3_balances AS (
                SELECT
                    date
                    , SUM(balance) AS cake_balance
                FROM masterchef_v3_ethereum 
                WHERE LOWER(contract_address) = LOWER('0x152649eA73beAb28c5b49B26eb48f7EAD6d4c898')
                GROUP BY 1
                
                UNION ALL
                
                SELECT
                    date
                    , SUM(balance) AS cake_balance
                FROM masterchef_v3_bsc
                WHERE LOWER(contract_address) = LOWER('0x0E09FaBB73Bd3Ade0a17ECC321fD13a19e81cE82')
                GROUP BY 1
                
                UNION ALL
                
                SELECT
                    date
                    , SUM(balance) AS cake_balance
                FROM masterchef_v3_base
                WHERE LOWER(contract_address) = LOWER('0x3055913c90Fcc1A6CE9a358911721eEb942013A1')
                GROUP BY 1
                
                UNION ALL
                
                SELECT
                    date
                    , SUM(balance) AS cake_balance
                FROM masterchef_v3_arbitrum
                WHERE LOWER(contract_address) = LOWER('0x1b896893dfc86bb67Cf57767298b9073D2c1bA2c')
                GROUP BY 1
            )

        SELECT
            date
            , SUM(cake_balance) AS treasury_balance
        FROM masterchef_v3_balances
        GROUP BY 1
    )
    , daily_mints AS (
        SELECT
            DATE(block_timestamp) AS date
            , SUM(amount) AS mints
        FROM {{source("BSC_FLIPSIDE", "ez_token_transfers")}}
        WHERE LOWER(contract_address) = LOWER('0x0E09FaBB73Bd3Ade0a17ECC321fD13a19e81cE82')
            AND LOWER(from_address) = LOWER('0x0000000000000000000000000000000000000000')
        GROUP BY 1
    )
    , daily_burns AS (
        SELECT
            DATE(block_timestamp) AS date
            , SUM(amount) AS burns
        FROM {{source("BSC_FLIPSIDE", "ez_token_transfers")}}
        WHERE LOWER(contract_address) = LOWER('0x0E09FaBB73Bd3Ade0a17ECC321fD13a19e81cE82')
            AND LOWER(to_address) = LOWER('0x000000000000000000000000000000000000dEaD')
        GROUP BY 1
    )
    , mints_and_burns AS (
        SELECT 
            COALESCE(daily_mints.date, daily_burns.date) AS date
            , COALESCE(daily_mints.mints, 0) AS mints
            , COALESCE(daily_burns.burns, 0) AS burns
            , SUM(COALESCE(daily_mints.mints, 0)) OVER (ORDER BY COALESCE(daily_mints.date, daily_burns.date)) AS cumulative_mints
            , SUM(COALESCE(daily_burns.burns, 0)) OVER (ORDER BY COALESCE(daily_mints.date, daily_burns.date)) AS cumulative_burns
        FROM daily_mints
        FULL OUTER JOIN daily_burns USING (date)
    )
    , ve_locked_supply AS (
        WITH ve_locked_supply_bsc AS ({{forward_filled_address_balances('bsc', 'pancakeswap', 'pool')}})
        SELECT 
            date
            , SUM(balance) AS ve_locked_supply
        FROM ve_locked_supply_bsc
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
