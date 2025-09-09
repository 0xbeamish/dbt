{{config(materialized="table", snowflake_warehouse="ETHENA")}}

WITH
    susde_rewards AS (
        SELECT
            DATE(block_timestamp) AS date
            , symbol AS token
            , SUM(amount) AS susde_rewards_native
            , SUM(amount_usd) AS susde_rewards
        FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
        WHERE LOWER(from_address) = LOWER('0xf2fa332bD83149c66b09B45670bCe64746C6b439')
            AND LOWER(to_address) = LOWER('0x9d39a5de30e57443bff2a8307a4256c8797a3497')
        GROUP BY 1,2
    )
    , susde_mints AS (
        SELECT
            block_timestamp
            , tx_hash
            , symbol
            , amount AS mints_native
        FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
        WHERE 1=1
            AND LOWER(from_address) = LOWER('0x0000000000000000000000000000000000000000')
            AND LOWER(contract_address) = LOWER('0x9D39A5DE30e57443BfF2A8307A4256c8797A3497')
    )
    , deposits_mints AS (
        SELECT
            DATE(ez.block_timestamp) AS date
            , ez.symbol AS deposit_token
            , SUM(ez.amount) AS deposits_native
            , SUM(CASE WHEN ez.amount_usd IS NULL THEN ez.amount ELSE ez.amount_usd END) AS deposits_usd
            , AVG(CASE WHEN ez.amount_usd IS NULL THEN ez.amount ELSE ez.amount_usd END) AS mean_deposit
            , MEDIAN(CASE WHEN ez.amount_usd IS NULL THEN ez.amount ELSE ez.amount_usd END) AS median_deposit
            , SUM(m.mints_native) AS mints_native
        FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }} ez
        JOIN susde_mints m USING (tx_hash, block_timestamp)            
        WHERE LOWER(ez.to_address) = LOWER('0x9D39A5DE30e57443BfF2A8307A4256c8797A3497') -- sUSDe Contract 
            AND LOWER(ez.contract_address) = LOWER('0x4c9EDD5852cd905f086C759E8383e09bff1E68B3') -- USDe Token Contract
        GROUP BY 1,2
    )
    , susde_burns AS (
        SELECT
            block_timestamp
            , tx_hash
            , symbol
            , amount AS burns_native
        FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
        WHERE LOWER(to_address) = LOWER('0x0000000000000000000000000000000000000000')
            AND LOWER(contract_address) = LOWER('0x9D39A5DE30e57443BfF2A8307A4256c8797A3497')
    )
    , withdrawals_burns AS (
        SELECT
            DATE(ez.block_timestamp) AS date
            , ez.symbol AS withdrawal_token
            , SUM(ez.amount) AS withdrawals_native
            , SUM(CASE WHEN ez.amount_usd IS NULL THEN ez.amount ELSE ez.amount_usd END) AS withdrawals_usd
            , AVG(CASE WHEN ez.amount_usd IS NULL THEN ez.amount ELSE ez.amount_usd END) AS mean_withdrawal
            , MEDIAN(CASE WHEN ez.amount_usd IS NULL THEN ez.amount ELSE ez.amount_usd END) AS median_withdrawal
            , SUM(b.burns_native) AS burns_native
        FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }} ez
        JOIN susde_burns b USING (tx_hash, block_timestamp)
        WHERE LOWER(ez.from_address) = LOWER('0x9D39A5DE30e57443BfF2A8307A4256c8797A3497') -- sUSDe Contract
            AND LOWER(ez.contract_address) = LOWER('0x4c9EDD5852cd905f086C759E8383e09bff1E68B3') -- USDe Token Contract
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
            , COALESCE(d.mean_deposit, 0) AS mean_deposit
            , COALESCE(w.mean_withdrawal, 0) AS mean_withdrawal
            , COALESCE(d.median_deposit, 0) AS median_deposit
            , COALESCE(w.median_withdrawal, 0) AS median_withdrawal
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
            , mean_deposit
            , mean_withdrawal
            , median_deposit
            , median_withdrawal
            , SUM(net_deposits_native) OVER (ORDER BY date) AS tvl_native
            , SUM(net_deposits) OVER (ORDER BY date) AS tvl 
            , SUM(net_mints_native) OVER (ORDER BY date) AS susde_supply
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
            , t.net_deposits_native
            , t.net_deposits
            , t.net_mints_native
            , t.mean_deposit
            , t.mean_withdrawal
            , t.median_deposit
            , t.median_withdrawal
            , LAST_VALUE(t.tvl IGNORE NULLS) OVER (
            ORDER BY dts.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            ) AS tvl
            , LAST_VALUE(t.tvl_native IGNORE NULLS) OVER (
            ORDER BY dts.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            ) AS tvl_native
            , LAST_VALUE(t.susde_supply IGNORE NULLS) OVER (
            ORDER BY dts.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            ) AS susde_supply
        FROM date_token_spine dts
        LEFT JOIN tvl_series t USING (date, token)
    )

    , daily AS (
        SELECT
            dts.date
            , dts.token
            , COALESCE(r.susde_rewards, 0) AS rewards
            , COALESCE(r.susde_rewards_native, 0) AS rewards_native
            , t.net_deposits_native
            , t.net_deposits
            , t.net_mints_native
            , t.mean_deposit
            , t.mean_withdrawal
            , t.median_deposit
            , t.median_withdrawal
            , t.tvl AS tvl
            , t.tvl_native AS tvl_native
            , t.susde_supply AS susde_supply_native
            , r.susde_rewards
            , SUM(COALESCE(r.susde_rewards, 0)) OVER (
                ORDER BY dts.date
                ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
            ) AS rewards_7d
            , SUM(COALESCE(r.susde_rewards_native, 0)) OVER (
                ORDER BY dts.date
                ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
            ) AS rewards_7d_native
            , SUM(COALESCE(r.susde_rewards, 0)) OVER (
                ORDER BY dts.date
                ROWS BETWEEN 29 PRECEDING AND CURRENT ROW
            ) AS rewards_30d
            , SUM(COALESCE(r.susde_rewards_native, 0)) OVER (
                ORDER BY dts.date
                ROWS BETWEEN 29 PRECEDING AND CURRENT ROW
            ) AS rewards_30d_native
            , AVG(t.tvl) OVER (
                ORDER BY dts.date
                ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
            ) AS avg_tvl_7d
            , AVG(t.tvl_native) OVER (
                ORDER BY dts.date
                ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
            ) AS avg_tvl_7d_native
            , AVG(t.tvl) OVER (
                ORDER BY dts.date
                ROWS BETWEEN 29 PRECEDING AND CURRENT ROW
            ) AS avg_tvl_30d
            , AVG(t.tvl_native) OVER (
                ORDER BY dts.date
                ROWS BETWEEN 29 PRECEDING AND CURRENT ROW
            ) AS avg_tvl_30d_native
        FROM date_token_spine dts
        LEFT JOIN susde_rewards r USING (date, token)
        JOIN ff_tvl t USING (date, token)
    )

SELECT
  date
  , token
  , mean_deposit
  , mean_withdrawal
  , median_deposit
  , median_withdrawal
  , net_deposits
  , net_deposits_native
  , net_mints_native
  , tvl
  , tvl_native
  , susde_supply_native
  , rewards AS staking_revenue

  -- 7d window
  , rewards_7d
  , rewards_7d_native
  , avg_tvl_7d
  , avg_tvl_7d_native
  , CASE WHEN avg_tvl_7d  > 0 THEN POWER(1 + (rewards_7d / avg_tvl_7d) / 7.0, 365.0) - 1 END AS apy_7d

  -- 30d window
  , rewards_30d
  , rewards_30d_native
  , avg_tvl_30d
  , avg_tvl_30d_native
  , CASE WHEN avg_tvl_30d > 0 THEN POWER(1 + (rewards_30d / avg_tvl_30d) / 30.0, 365.0) - 1 END AS apy_30d
FROM daily
ORDER BY date DESC