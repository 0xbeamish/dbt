{{config(materialized='table', snowflake_warehouse='SUN')}}

WITH 
mints_burns AS (
    SELECT 
        DATE(block_timestamp) AS date,
        SUM(CASE WHEN LOWER(from_address) = LOWER('T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb') THEN amount_native ELSE 0 END) AS mints_native,
        SUM(CASE WHEN LOWER(to_address) = LOWER('T9yD14Nj9j7xAB4dbGeiX9h8unkKLxmGkn') THEN amount_native ELSE 0 END) AS burns_native,
        SUM(CASE WHEN LOWER(to_address) = LOWER('T9yD14Nj9j7xAB4dbGeiX9h8unkKLxmGkn') THEN amount ELSE 0 END) AS revenue
    FROM {{ ref("fact_tron_token_transfers") }}
    WHERE 1=1
        AND LOWER(contract_address) = LOWER('TSSMHYeV2uE9qYH95DqyoCuNCzEL1NvU3S') -- SUN token address
        AND (
            LOWER(from_address) = LOWER('T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb')  -- Blackhole (minting source)
            OR LOWER(to_address) = LOWER('T9yD14Nj9j7xAB4dbGeiX9h8unkKLxmGkn') -- Blackhole (burn target)
        )
    GROUP BY 1
),

foundation_owned_balances AS (
    SELECT
        DATE(block_timestamp) AS date,
        LOWER(address) AS address,
        balance_native
    FROM {{ ref("fact_tron_address_balances") }}
    WHERE 1=1
        AND LOWER(address) IN (
            LOWER('TWNmwzEqsDKXJoSpBWrSidDbQr5LV7LPhu'), -- Initial address that received all mints
            LOWER('TDQaYrhQynYV9aXTYj63nwLAafRffWSEj6'), -- Mining address that distributed mints
            LOWER('TSB5XcidLZUBRHd2sMbUZ1LLQkcHRUFtuF')  -- SUN Token Exchange contract for distributions
        )
        AND LOWER(contract_address) = LOWER('TSSMHYeV2uE9qYH95DqyoCuNCzEL1NvU3S')
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY DATE(block_timestamp), LOWER(address)
        ORDER BY block_timestamp DESC
    ) = 1
),

date_spine AS (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date < TO_DATE(SYSDATE())
      AND date >= (SELECT MIN(date) FROM mints_burns)
),

date_foundation_address_spine AS (
    SELECT DISTINCT
        ds.date,
        fob.address
    FROM foundation_owned_balances fob
    CROSS JOIN date_spine ds
),

foundation_owned_balances_backfilled AS (
    SELECT
        s.date,
        s.address,
        LAST_VALUE(fob.balance_native IGNORE NULLS)
            OVER (
                PARTITION BY s.address
                ORDER BY s.date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            ) AS foundation_owned_balance_native
    FROM date_foundation_address_spine s
    LEFT JOIN foundation_owned_balances fob
        ON s.date = fob.date AND s.address = fob.address
),

foundation_balances_aggregated AS (
    SELECT
        date,
        SUM(foundation_owned_balance_native) AS foundation_owned_balance_native
    FROM foundation_owned_balances_backfilled
    GROUP BY date
),

final AS (
    SELECT 
        ds.date,
        SUM(COALESCE(mb.mints_native, 0)) OVER (ORDER BY ds.date) AS cumulative_mints_native,
        SUM(COALESCE(mb.burns_native, 0)) OVER (ORDER BY ds.date) AS cumulative_burns_native,
        COALESCE(mb.mints_native, 0) AS gross_emissions_native,
        COALESCE(mb.burns_native, 0) AS burns_native,
        COALESCE(mb.burns_native, 0) AS revenue_native,
        COALESCE(mb.revenue, 0) AS revenue,
        fab.foundation_owned_balance_native
    FROM date_spine ds
    LEFT JOIN mints_burns mb USING (date)
    LEFT JOIN foundation_balances_aggregated fab USING (date)
)

SELECT 
    f.date,
    f.gross_emissions_native,
    f.burns_native,
    f.revenue_native,
    f.revenue,
    f.cumulative_mints_native,
    f.cumulative_burns_native,
    f.cumulative_mints_native - f.cumulative_burns_native AS total_supply_native,
    f.foundation_owned_balance_native,
    (f.cumulative_mints_native - f.cumulative_burns_native) - f.foundation_owned_balance_native AS outstanding_supply_native,
    (f.cumulative_mints_native - f.cumulative_burns_native) - f.foundation_owned_balance_native AS circulating_supply_native
FROM final f