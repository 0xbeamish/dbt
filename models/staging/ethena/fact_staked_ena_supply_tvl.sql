{{config(materialized="table", snowflake_warehouse="ETHENA")}}

WITH
    sena_mints AS (
        SELECT
            block_timestamp
            , tx_hash
            , symbol
            , amount AS mints_native
        FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
        WHERE 1=1
            AND LOWER(from_address) = LOWER('0x0000000000000000000000000000000000000000')
            AND LOWER(contract_address) = LOWER('0x8bE3460A480c80728a8C4D7a5D5303c85ba7B3b9') -- sENA
    )
    , deposits_mints AS (
        SELECT
            DATE(ez.block_timestamp) AS date
            , ez.symbol AS deposit_token
            , SUM(ez.amount) AS deposits_native
            , SUM(CASE WHEN ez.amount_usd IS NULL THEN ez.amount ELSE ez.amount_usd END) AS deposits_usd
            , SUM(m.mints_native) AS mints_native
        FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }} ez
        JOIN sena_mints m USING (tx_hash, block_timestamp)            
        WHERE LOWER(ez.to_address) = LOWER('0x8bE3460A480c80728a8C4D7a5D5303c85ba7B3b9') -- sENA Contract 
            AND LOWER(ez.contract_address) = LOWER('0x57e114B691Db790C35207b2e685D4A43181e6061') -- ENA Token Contract
        GROUP BY 1,2
    )
    , sena_burns AS (
        SELECT
            block_timestamp
            , tx_hash
            , symbol
            , amount AS burns_native
        FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
        WHERE LOWER(to_address) = LOWER('0x0000000000000000000000000000000000000000')
            AND LOWER(contract_address) = LOWER('0x8bE3460A480c80728a8C4D7a5D5303c85ba7B3b9') -- sENA
    )
    , withdrawals_burns AS (
        SELECT
            DATE(ez.block_timestamp) AS date
            , ez.symbol AS withdrawal_token
            , SUM(ez.amount) AS withdrawals_native
            , SUM(CASE WHEN ez.amount_usd IS NULL THEN ez.amount ELSE ez.amount_usd END) AS withdrawals_usd
            , SUM(b.burns_native) AS burns_native
        FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }} ez
        JOIN sena_burns b USING (tx_hash, block_timestamp)
        WHERE LOWER(ez.from_address) = LOWER('0x8bE3460A480c80728a8C4D7a5D5303c85ba7B3b9') -- sENA Contract 
            AND LOWER(ez.contract_address) = LOWER('0x57e114B691Db790C35207b2e685D4A43181e6061') -- ENA Token Contract
        GROUP BY 1,2
    )
    , net_flows AS (
        SELECT
            COALESCE(d.date, w.date) AS date
            , COALESCE(d.deposit_token, w.withdrawal_token) AS token
            , d.deposits_native
            , w.withdrawals_native
            , COALESCE(d.deposits_native, 0) - COALESCE(w.withdrawals_native, 0) AS net_deposits_native
            , d.deposits_usd
            , w.withdrawals_usd
            , COALESCE(d.deposits_usd, 0) - COALESCE(w.withdrawals_usd, 0) AS net_deposits
            , d.mints_native
            , w.burns_native
            , COALESCE(d.mints_native, 0) - COALESCE(w.burns_native, 0) AS net_mints_native
        FROM deposits_mints d
        FULL OUTER JOIN withdrawals_burns w ON d.date = w.date AND d.deposit_token = w.withdrawal_token
    )
    , tvl_series AS (
        SELECT
            date
            , token 
            , net_mints_native
            , net_deposits_native
            , net_deposits
            , SUM(net_deposits_native) OVER (ORDER BY date) AS tvl_native
            , SUM(net_deposits) OVER (ORDER BY date) AS tvl 
            , SUM(net_mints_native) OVER (ORDER BY date) AS sena_supply
        FROM net_flows
    )
    , date_token_spine AS (
        SELECT 
            ds.date
            , t.token
        FROM {{ ref("dim_date_spine") }} ds
        CROSS JOIN (SELECT DISTINCT token FROM tvl_series) t
        WHERE date > (SELECT MIN(date) FROM tvl_series)
            AND date < TO_DATE(SYSDATE())
    )
    , ff_tvl AS (
        SELECT
            dts.date
            , dts.token
            , t.net_mints_native
            , t.net_deposits_native
            , t.net_deposits
            , LAST_VALUE(t.tvl IGNORE NULLS) OVER (
            ORDER BY dts.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            ) AS tvl
            , LAST_VALUE(t.tvl_native IGNORE NULLS) OVER (
            ORDER BY dts.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            ) AS tvl_native
            , LAST_VALUE(t.sena_supply IGNORE NULLS) OVER (
            ORDER BY dts.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            ) AS sena_supply
        FROM date_token_spine dts
        LEFT JOIN tvl_series t USING (date, token)
    )

SELECT
  date
  , token
  , net_mints_native
  , net_deposits
  , net_deposits_native
  , tvl
  , tvl_native
  , sena_supply
FROM ff_tvl
ORDER BY date DESC