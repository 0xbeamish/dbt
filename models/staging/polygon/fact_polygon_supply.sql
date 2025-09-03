{{
    config(
        materialized="table",
        snowflake_warehouse="POLYGON"
    )
}}

WITH 
    monthly_unlocks AS (
        SELECT
            date
            , unvested_supply
            , foundation_owned_supply
            , premine_unlocks_native
        FROM {{ ref("matic_monthly_unlocks") }}
    )
    , date_spine AS (
        SELECT date
        FROM {{ref("dim_date_spine")}}
        WHERE date >= (SELECT MIN(date) FROM monthly_unlocks) AND date < to_date(sysdate())
    )
    , matic_mints AS (
        SELECT
            DATE(block_timestamp) AS date
            , SUM(amount) AS matic_mints
        FROM {{source("ETHEREUM_FLIPSIDE", "ez_token_transfers")}}
        WHERE 1=1
            AND LOWER(from_address) = LOWER('0x0000000000000000000000000000000000000000')
            AND LOWER(contract_address) = LOWER('0x7D1AfA7B718fb893dB30A3aBc0Cfc608AaCfeBB0')
        GROUP BY 1
    )
    , matic_migration AS (
        SELECT
            DATE(block_timestamp) AS date
            , SUM(amount) AS matic_migration
        FROM {{source("ETHEREUM_FLIPSIDE", "ez_token_transfers")}}
        WHERE 1=1
            AND LOWER(to_address) = LOWER('0x29e7DF7b6A1B2b07b731457f499E1696c60E2C4e')
            AND LOWER(contract_address) = LOWER('0x7D1AfA7B718fb893dB30A3aBc0Cfc608AaCfeBB0')
        GROUP BY 1
    )
    , pol_mints AS (
        SELECT
            DATE(block_timestamp) AS date
            , SUM(amount) AS pol_mints_native
            , SUM(CASE
                WHEN LOWER(tx_hash) = LOWER('0x2a88c595a815c6aac8bf6734ee12d939c7d0dce8965771330b72f2ebc3d673bd') THEN 0
                ELSE amount
            END) AS gross_emissions_native
        FROM {{source("ETHEREUM_FLIPSIDE", "ez_token_transfers")}}
        WHERE 1=1
            AND LOWER(from_address) = LOWER('0x0000000000000000000000000000000000000000')
            AND LOWER(contract_address) = LOWER('0x455e53CBB86018Ac2B8092FdCd39d8444aFFC3F6')
        GROUP BY 1
    )
    , pol_migration_balances AS (
        WITH migration_contract_balances AS (
            {{ forward_filled_address_balances('ethereum', 'polygon', 'pool') }}
        )
        SELECT
            date
            , SUM(balance_native) AS balance_native
        FROM migration_contract_balances
        WHERE LOWER(contract_address) = LOWER('0x455e53CBB86018Ac2B8092FdCd39d8444aFFC3F6')
        GROUP BY 1
    )
    , pol_burns AS (
        SELECT
            date
            , SUM(native_token_burn) AS burns_native
        FROM {{ ref("agg_daily_polygon_revenue") }}
        WHERE date >= '2022-01-18'
        GROUP BY 1
    )
    , final AS (
        SELECT 
            ds.date
            , LAST_VALUE(monthly_unlocks.unvested_supply) 
                IGNORE NULLS 
                OVER (ORDER BY ds.date 
                    ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS unvested_supply
            , LAST_VALUE(monthly_unlocks.foundation_owned_supply) 
                IGNORE NULLS 
                OVER (ORDER BY ds.date 
                    ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS foundation_owned_supply
            , COALESCE(monthly_unlocks.premine_unlocks_native, 0) AS premine_unlocks_native
            , SUM(COALESCE(matic_mints.matic_mints, 0)) OVER (ORDER BY date) AS cumulative_matic_mints
            , SUM(COALESCE(matic_migration.matic_migration, 0)) OVER (ORDER BY date) AS cumulative_matic_migration
            , SUM(COALESCE(pol_mints.pol_mints_native, 0)) OVER (ORDER BY date) AS cumulative_pol_mints
            , COALESCE(pol_mints.gross_emissions_native, 0) AS gross_emissions_native
            , COALESCE(pol_migration_balances.balance_native, 0) AS pol_migration_balances
            , COALESCE(pol_burns.burns_native, 0) AS burns_native
        FROM date_spine ds
        LEFT JOIN monthly_unlocks USING (date)
        LEFT JOIN matic_mints USING (date)
        LEFT JOIN matic_migration USING (date)
        LEFT JOIN pol_mints USING (date)
        LEFT JOIN pol_migration_balances USING (date)
        LEFT JOIN pol_burns USING (date)
    )
SELECT 
    date
    , premine_unlocks_native
    , gross_emissions_native
    , CASE
        WHEN date < '2024-09-04' THEN cumulative_matic_mints - cumulative_matic_migration - burns_native
        ELSE cumulative_pol_mints - pol_migration_balances - burns_native
    END AS total_supply_native
    , total_supply_native - foundation_owned_supply AS outstanding_supply_native
    , outstanding_supply_native - unvested_supply AS circulating_supply_native
FROM final



