{{ config(materialized="table", snowflake_warehouse="SMALL") }}

{#
    Calculates TRON issued supply and floating supply by tracking:
    - Block issuance (rewards) from agg_tron_daily_block_metrics
    - Burned TRX from agg_tron_daily_block_metrics
    - Foundation wallet balances from agg_tron_daily_wallet_flows
    - Team vesting balances from agg_tron_daily_wallet_flows

    This model must remain materialized="table" because it uses UNBOUNDED PRECEDING
    window functions which require full history to compute correctly.

    Cost optimization: All expensive block/transaction scanning is done in the
    incremental upstream models. This model only reads from small pre-aggregated tables.
#}

-- Step 0: Generate date spine (starts 2018-06-24 to include block 0 rewards)
WITH date_spine AS (
    SELECT
        DATEADD(day, seq4(), DATE '2018-06-24') AS date
    FROM TABLE(GENERATOR(ROWCOUNT => 5000))
    WHERE DATEADD(day, seq4(), DATE '2018-06-24') <= CURRENT_DATE
),

-- Step 1: Block metrics from optimized intermediate model (single join for both rewards and burns)
cumulative_block_metrics AS (
    SELECT
        ds.date,
        99000000000 + SUM(COALESCE(dbm.daily_rewards, 0)) OVER (
            ORDER BY ds.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS max_supply_to_date,
        SUM(COALESCE(dbm.daily_burned_trx, 0)) OVER (
            ORDER BY ds.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS cumulative_burned_trx
    FROM date_spine ds
    LEFT JOIN {{ ref('agg_tron_daily_block_metrics') }} dbm ON ds.date = dbm.date
),

-- Step 2: Wallet balances from optimized intermediate model (single join for both foundation and team)
cumulative_wallet_balances AS (
    SELECT
        ds.date,
        SUM(COALESCE(dwf.foundation_net_flow, 0)) OVER (
            ORDER BY ds.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS foundation_wallet_balance,
        SUM(COALESCE(dwf.team_net_flow, 0)) OVER (
            ORDER BY ds.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS team_vesting_balance
    FROM date_spine ds
    LEFT JOIN {{ ref('agg_tron_daily_wallet_flows') }} dwf ON ds.date = dwf.date
),

coingecko_supply AS (
    SELECT
        date,
        shifted_token_circulating_supply
    FROM {{ ref("fact_coingecko_token_date_adjusted_gold") }}
    WHERE coingecko_id = 'tron'
),

-- Final Step: Combine everything (split into two CTEs to avoid alias forward-references)
base_metrics AS (
    SELECT
        cbm.date,
        cbm.max_supply_to_date,
        0 AS uncreated_tokens,
        cbm.max_supply_to_date AS total_supply,
        cbm.cumulative_burned_trx,
        COALESCE(cwb.foundation_wallet_balance, 0) AS foundation_wallet_balance,
        COALESCE(cwb.team_vesting_balance, 0) AS team_vesting_balance,
        cg.shifted_token_circulating_supply AS coingecko_circulating_supply
    FROM cumulative_block_metrics cbm
    LEFT JOIN cumulative_wallet_balances cwb ON cbm.date = cwb.date
    LEFT JOIN coingecko_supply cg ON cbm.date = cg.date
),

final_combined AS (
    SELECT
        date,
        max_supply_to_date,
        uncreated_tokens,
        total_supply,
        cumulative_burned_trx,
        foundation_wallet_balance,
        total_supply - cumulative_burned_trx - foundation_wallet_balance AS issued_supply,
        team_vesting_balance,
        (total_supply - cumulative_burned_trx - foundation_wallet_balance) - team_vesting_balance AS floating_supply,
        coingecko_circulating_supply
    FROM base_metrics
)

-- Output
SELECT *
FROM final_combined
ORDER BY date
