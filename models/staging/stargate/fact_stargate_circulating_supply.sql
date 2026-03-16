{{ config(
    materialized="table",
    snowflake_warehouse="STARGATE",
) }}

WITH observations AS (
    SELECT
        date
        , chain
        , wallet_type
        , wallet_balance
    FROM {{ ref("fact_stargate_daily_wallet_observations") }}
)

, date_range AS (
    SELECT
        min(date) AS min_date
        , to_date(sysdate()) AS max_date
    FROM observations
)

, date_chain_wallet_combinations AS (
    SELECT
        ds.date
        , c.chain
        , w.wallet_type
    FROM {{ ref("dim_date_spine") }} AS ds
    CROSS JOIN date_range AS dr
    CROSS JOIN (SELECT DISTINCT chain FROM observations) AS c
    CROSS JOIN (SELECT DISTINCT wallet_type FROM observations) AS w
    WHERE ds.date BETWEEN dr.min_date AND dr.max_date
)

, complete_daily_series AS (
    SELECT
        dc.date
        , dc.chain
        , dc.wallet_type
        , obs.wallet_balance
    FROM date_chain_wallet_combinations AS dc
    LEFT JOIN observations AS obs
        ON
            dc.date = obs.date
            AND dc.chain = obs.chain
            AND dc.wallet_type = obs.wallet_type
)

, backfilled_daily_series AS (
    SELECT
        date
        , chain
        , wallet_type
        , coalesce(
            wallet_balance
            , last_value(wallet_balance IGNORE NULLS) OVER (
                PARTITION BY chain, wallet_type
                ORDER BY date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            )
        ) AS wallet_balance
    FROM complete_daily_series
)

, daily_wallet_type_totals AS (
    SELECT
        date
        , wallet_type
        , sum(coalesce(wallet_balance, 0)) AS total_balance
    FROM backfilled_daily_series
    GROUP BY date, wallet_type
)

, daily_wallet_summary AS (
    SELECT
        date
        , max(
            CASE WHEN wallet_type = 'Treasury' THEN total_balance ELSE 0 END
        ) AS treasury_balance
        , max(CASE WHEN wallet_type = 'Vesting' THEN total_balance ELSE 0 END)
            AS vesting_balance
    FROM daily_wallet_type_totals
    GROUP BY date
)

, historical_circulating_supply AS (
    SELECT
        date
        , treasury_balance
        , vesting_balance
        , 1000000000 - (vesting_balance) AS circulating_supply
    FROM daily_wallet_summary
)

, treasury_chain_breakdown AS (
    SELECT
        date
        , max(
            CASE
                WHEN
                    chain = 'Ethereum' AND wallet_type = 'Treasury'
                    THEN wallet_balance
                ELSE 0
            END
        ) AS ethereum_balance
        , max(
            CASE
                WHEN
                    chain = 'Avalanche' AND wallet_type = 'Treasury'
                    THEN wallet_balance
                ELSE 0
            END
        ) AS avalanche_balance
        , max(
            CASE
                WHEN
                    chain = 'BSC' AND wallet_type = 'Treasury'
                    THEN wallet_balance
                ELSE 0
            END
        ) AS bsc_balance
        , max(
            CASE
                WHEN
                    chain = 'Polygon' AND wallet_type = 'Treasury'
                    THEN wallet_balance
                ELSE 0
            END
        ) AS polygon_balance
        , max(
            CASE
                WHEN
                    chain = 'Arbitrum' AND wallet_type = 'Treasury'
                    THEN wallet_balance
                ELSE 0
            END
        ) AS arbitrum_balance
        , max(
            CASE
                WHEN
                    chain = 'Optimism' AND wallet_type = 'Treasury'
                    THEN wallet_balance
                ELSE 0
            END
        ) AS optimism_balance
        , max(
            CASE
                WHEN
                    chain = 'Base' AND wallet_type = 'Treasury'
                    THEN wallet_balance
                ELSE 0
            END
        ) AS base_balance
    FROM backfilled_daily_series
    GROUP BY date
)

SELECT
    hcs.date
    , hcs.treasury_balance
    , hcs.vesting_balance
    , hcs.circulating_supply
    , cb.ethereum_balance
    , cb.avalanche_balance
    , cb.bsc_balance
    , cb.polygon_balance
    , cb.arbitrum_balance
    , cb.optimism_balance
    , cb.base_balance
    , hcs.treasury_balance + hcs.vesting_balance AS total_locked_balance
    , round((hcs.circulating_supply / 1000000000) * 100, 2)
        AS percent_circulating
    , CASE
        WHEN hcs.treasury_balance > 0
            THEN round((cb.ethereum_balance / hcs.treasury_balance) * 100, 2)
        ELSE 0
    END AS ethereum_percent
    , CASE
        WHEN hcs.treasury_balance > 0
            THEN round((cb.avalanche_balance / hcs.treasury_balance) * 100, 2)
        ELSE 0
    END AS avalanche_percent
    , CASE
        WHEN hcs.treasury_balance > 0
            THEN round((cb.bsc_balance / hcs.treasury_balance) * 100, 2)
        ELSE 0
    END AS bsc_percent
    , CASE
        WHEN hcs.treasury_balance > 0
            THEN round((cb.polygon_balance / hcs.treasury_balance) * 100, 2)
        ELSE 0
    END AS polygon_percent
    , CASE
        WHEN hcs.treasury_balance > 0
            THEN round((cb.arbitrum_balance / hcs.treasury_balance) * 100, 2)
        ELSE 0
    END AS arbitrum_percent
    , CASE
        WHEN hcs.treasury_balance > 0
            THEN round((cb.optimism_balance / hcs.treasury_balance) * 100, 2)
        ELSE 0
    END AS optimism_percent
    , CASE
        WHEN hcs.treasury_balance > 0
            THEN round((cb.base_balance / hcs.treasury_balance) * 100, 2)
        ELSE 0
    END AS base_percent
FROM historical_circulating_supply AS hcs
INNER JOIN treasury_chain_breakdown AS cb ON hcs.date = cb.date
ORDER BY hcs.date DESC
