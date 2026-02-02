{{
    config(
        materialized="incremental",
        unique_key="day",
        incremental_strategy="delete+insert",
        snowflake_warehouse="QUICKSWAP"
    )
}}

-- ============================================================================
-- PERFORMANCE OPTIMIZATION: Consolidated table scans + Incremental
-- Before: 3x ez_decoded_event_logs, 2x ez_token_transfers, 3x ez_prices_hourly
-- After:  1x ez_decoded_event_logs, 1x ez_token_transfers, 1x ez_prices_hourly
-- Incremental: Only scans recent data, unions with existing, recalculates cumulative
-- ============================================================================

{% set lookback_days = 7 %}

-- Pattern 3: Pre-filter price table once (was joined 3 times to full table)
WITH dquick_prices AS (
    SELECT
        hour,
        price
    FROM {{ source('POLYGON_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
    WHERE lower(token_address) = '0xb5c064f955d8e7f38fe0460c556a72987494ee17'
    {% if is_incremental() %}
        AND hour >= (SELECT MAX(day) - INTERVAL '{{ lookback_days }} days' FROM {{ this }})
    {% endif %}
),

-- Pattern 1: Single scan of ez_decoded_event_logs with CASE categorization
-- Consolidates: farming_rewards, quickswap_staking_rewards, quick_transfers
all_events AS (
    SELECT
        block_timestamp,
        DATE_TRUNC('day', block_timestamp) AS day,
        DATE_TRUNC('hour', block_timestamp) AS hour,
        decoded_log,
        CASE
            -- Farming rewards: RewardClaimed/FarmEnded from farming contracts
            WHEN lower(contract_address) IN (
                '0x8a26436e41d0b5fc4c6ed36c1976fafbe173444e',
                '0x9923f42a02a82da63ee0dbbc5f8e311e3dd8a1f8'
            ) AND event_name IN ('RewardClaimed', 'FarmEnded')
              AND lower(decoded_log:"rewardAddress") IN (
                '0x958d208cdf087843e9ad98d23823d32e17d723a1',
                '0xf28164a485b0b2c90639e47b0f377b4a438a16b1',
                '0xb5c064f955d8e7f38fe0460c556a72987494ee17'
              ) THEN 'farming'
            -- Staking rewards: LogOnReward from staking contracts
            WHEN lower(contract_address) IN (
                '0x158b99ae660d4511e4c52799e1c47613ca47a78a',
                '0xc35f556c8ac05fb484a703ee96a2f997f8cac957',
                '0xfa3deafecd0fad0b083ab050cf30e1d541720680',
                '0xc84ec966b4e6473249d64763366212d175b5c2bd',
                '0x9ba5ce366f99f2c10a38ed35159c60cc558ca626',
                '0xb6985ce301e6c6c4766b4479ddc152d4ed0f2d3',
                '0xae361ab6c12e9c8aff711d3ddc178be6da2a7472',
                '0x5554edcaf47189894315d845d5b19eeb14d79048',
                '0x780e2496141f97dd48ed8cb296f5c0828f1cb317',
                '0x7636e51d352cf89a7a05ae7b66f8841c368080ff',
                '0x88f54579fbb2a33c33342709a4b2a9a07da94ee2'
            ) AND event_name = 'LogOnReward' THEN 'staking'
            -- Quick transfers: Transfer events from distributor
            WHEN lower(contract_address) = '0xb5c064f955d8e7f38fe0460c556a72987494ee17'
              AND event_name = 'Transfer'
              AND lower(decoded_log:"from") = '0x3a381497813208508689d78c90ec9fb115d5640d' THEN 'quick_transfer'
        END AS event_type
    FROM {{ source('POLYGON_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE (
        -- Farming contracts
        (lower(contract_address) IN (
            '0x8a26436e41d0b5fc4c6ed36c1976fafbe173444e',
            '0x9923f42a02a82da63ee0dbbc5f8e311e3dd8a1f8'
        ) AND event_name IN ('RewardClaimed', 'FarmEnded'))
        OR
        -- Staking contracts
        (lower(contract_address) IN (
            '0x158b99ae660d4511e4c52799e1c47613ca47a78a',
            '0xc35f556c8ac05fb484a703ee96a2f997f8cac957',
            '0xfa3deafecd0fad0b083ab050cf30e1d541720680',
            '0xc84ec966b4e6473249d64763366212d175b5c2bd',
            '0x9ba5ce366f99f2c10a38ed35159c60cc558ca626',
            '0xb6985ce301e6c6c4766b4479ddc152d4ed0f2d3',
            '0xae361ab6c12e9c8aff711d3ddc178be6da2a7472',
            '0x5554edcaf47189894315d845d5b19eeb14d79048',
            '0x780e2496141f97dd48ed8cb296f5c0828f1cb317',
            '0x7636e51d352cf89a7a05ae7b66f8841c368080ff',
            '0x88f54579fbb2a33c33342709a4b2a9a07da94ee2'
        ) AND event_name = 'LogOnReward')
        OR
        -- Transfer events from distributor
        (lower(contract_address) = '0xb5c064f955d8e7f38fe0460c556a72987494ee17'
         AND event_name = 'Transfer')
    )
    {% if is_incremental() %}
        AND block_timestamp >= (SELECT MAX(day) - INTERVAL '{{ lookback_days }} days' FROM {{ this }})
    {% endif %}
),

-- Pattern 2: Single scan of ez_token_transfers with CASE categorization
-- Consolidates: burn_data, buyback_data
all_transfers AS (
    SELECT
        DATE_TRUNC('day', block_timestamp) AS day,
        amount_usd,
        CASE
            WHEN lower(to_address) = '0x000000000000000000000000000000000000dead' THEN 'burn'
            WHEN lower(from_address) IN (
                '0xbd098db9ad3dbaf2bdaf581340b2662d9a3ca8d2',
                '0x584255c0ee2b9dd653ed4c9ed95db64ba500e842'
            ) AND lower(to_address) IN (
                '0x958d208cdf087843e9ad98d23823d32e17d723a1',
                '0xb5c064f955d8e7f38fe0460c556a72987494ee17'
            ) THEN 'buyback'
        END AS transfer_type
    FROM {{ source('POLYGON_FLIPSIDE', 'ez_token_transfers') }}
    WHERE lower(contract_address) = '0xb5c064f955d8e7f38fe0460c556a72987494ee17'
      AND (
          lower(to_address) = '0x000000000000000000000000000000000000dead'
          OR (
              lower(from_address) IN (
                  '0xbd098db9ad3dbaf2bdaf581340b2662d9a3ca8d2',
                  '0x584255c0ee2b9dd653ed4c9ed95db64ba500e842'
              )
              AND lower(to_address) IN (
                  '0x958d208cdf087843e9ad98d23823d32e17d723a1',
                  '0xb5c064f955d8e7f38fe0460c556a72987494ee17'
              )
          )
      )
    {% if is_incremental() %}
        AND block_timestamp >= (SELECT MAX(day) - INTERVAL '{{ lookback_days }} days' FROM {{ this }})
    {% endif %}
),

-- Extract farming rewards from consolidated events
farming_rewards AS (
    SELECT
        day,
        block_timestamp,
        TRY_CAST(decoded_log:"reward"::string AS NUMBER) AS reward,
        TRY_CAST(decoded_log:"bonusReward"::string AS NUMBER) AS bonus_reward
    FROM all_events
    WHERE event_type = 'farming'
),

combined_rewards AS (
    SELECT
        day,
        block_timestamp,
        COALESCE(reward, 0) + COALESCE(bonus_reward, 0) AS total_reward
    FROM farming_rewards
),

-- Join to pre-filtered price CTE instead of full table
usd_rewards_raw AS (
    SELECT
        cr.day,
        cr.total_reward / 1e18 AS dquick_tokens,
        dp.price AS raw_price_usd,
        (cr.total_reward / 1e18) * dp.price AS reward_usd
    FROM combined_rewards cr
    LEFT JOIN dquick_prices dp
        ON dp.hour = DATE_TRUNC('hour', cr.block_timestamp)
),

burn_data AS (
    SELECT
        day,
        SUM(amount_usd) AS daily_usd_burned
    FROM all_transfers
    WHERE transfer_type = 'burn'
    GROUP BY 1
),

buyback_data AS (
    SELECT
        day,
        SUM(amount_usd) AS daily_usd_buyback
    FROM all_transfers
    WHERE transfer_type = 'buyback'
    GROUP BY 1
),

daily_rewards AS (
    SELECT
        u.day,
        ROUND(COALESCE(SUM(u.dquick_tokens), 0), 4) AS total_dquick_tokens,
        AVG(u.raw_price_usd) AS avg_price_raw,
        ROUND(COALESCE(SUM(u.reward_usd), 0), 2) AS total_usd_reward
    FROM usd_rewards_raw u
    GROUP BY u.day
),

-- Note: Forward-fill happens in final_with_cumulative CTE, not here
-- This CTE just passes through raw daily aggregates
daily_rewards_agg AS (
    SELECT
        day,
        total_dquick_tokens,
        avg_price_raw AS avg_price_usd,
        total_usd_reward
    FROM daily_rewards
),

burn_buyback_combined AS (
    SELECT
        COALESCE(bu.day, bb.day) AS day,
        COALESCE(bu.daily_usd_burned, 0) AS daily_usd_burned,
        COALESCE(bb.daily_usd_buyback, 0) AS daily_usd_buyback
    FROM burn_data bu
    FULL OUTER JOIN buyback_data bb ON bu.day = bb.day
),

-- Extract staking rewards from consolidated events, join to pre-filtered prices
quickswap_staking_rewards AS (
    SELECT
        DATE(ae.block_timestamp) AS date,
        SUM(ae.decoded_log:"amount"::FLOAT / 1e18) AS rewards,
        SUM((ae.decoded_log:"amount"::FLOAT / 1e18) * dp.price) AS token_incentives
    FROM all_events ae
    JOIN dquick_prices dp
        ON dp.hour = ae.hour
    WHERE ae.event_type = 'staking'
    GROUP BY date
),

-- Extract quick transfers from consolidated events, join to pre-filtered prices
quick_transfers AS (
    SELECT
        DATE(ae.block_timestamp) AS date,
        SUM((ae.decoded_log:"amount"::FLOAT / 1e18) * dp.price) AS quick_amount_usd
    FROM all_events ae
    JOIN dquick_prices dp
        ON dp.hour = ae.hour
    WHERE ae.event_type = 'quick_transfer'
    GROUP BY date
),

quickswap_combined AS (
    SELECT
        qsr.date,
        qsr.rewards,
        qsr.token_incentives + COALESCE(qt.quick_amount_usd, 0) AS total_quickswap_token_incentives
    FROM quickswap_staking_rewards qsr
    LEFT JOIN quick_transfers qt ON qsr.date = qt.date
),

-- Calculate daily metrics for new data
new_daily_data AS (
    SELECT
        COALESCE(COALESCE(f.day, b.day), qc.date) AS day,
        COALESCE(f.total_dquick_tokens, 0) AS total_dquick_tokens,
        f.avg_price_usd,
        COALESCE(f.total_usd_reward, 0) AS farming_usd_reward,
        COALESCE(b.daily_usd_burned, 0) AS daily_usd_burned,
        COALESCE(b.daily_usd_buyback, 0) AS daily_usd_buyback,
        COALESCE(qc.rewards, 0) AS quickswap_rewards_tokens,
        COALESCE(qc.total_quickswap_token_incentives, 0) AS quickswap_staking_usd,
        COALESCE(f.total_usd_reward, 0) + COALESCE(b.daily_usd_burned, 0) + COALESCE(b.daily_usd_buyback, 0) + COALESCE(qc.total_quickswap_token_incentives, 0) AS total_daily_token_incentive
    FROM daily_rewards_agg f
    FULL OUTER JOIN burn_buyback_combined b ON f.day = b.day
    FULL OUTER JOIN quickswap_combined qc ON COALESCE(f.day, b.day) = qc.date
    WHERE COALESCE(COALESCE(f.day, b.day), qc.date) IS NOT NULL
),

{% if is_incremental() %}
-- Get existing data before the lookback window
existing_data AS (
    SELECT
        day,
        total_dquick_tokens,
        avg_price_usd,
        farming_usd_reward,
        daily_usd_burned,
        daily_usd_buyback,
        quickswap_rewards_tokens,
        quickswap_staking_usd,
        total_daily_token_incentive
    FROM {{ this }}
    WHERE day < (SELECT MAX(day) - INTERVAL '{{ lookback_days }} days' FROM {{ this }})
),

-- Combine existing + new data
combined_data AS (
    SELECT * FROM existing_data
    UNION ALL
    SELECT * FROM new_daily_data
),
{% else %}
combined_data AS (
    SELECT * FROM new_daily_data
),
{% endif %}

-- Forward fill prices and calculate cumulative columns on full dataset
final_with_cumulative AS (
    SELECT
        day,
        total_dquick_tokens,
        ROUND(LAST_VALUE(avg_price_usd IGNORE NULLS) OVER (
            ORDER BY day
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ), 6) AS avg_price_usd,
        farming_usd_reward,
        ROUND(SUM(farming_usd_reward) OVER (ORDER BY day), 2) AS cumulative_farming_reward,
        daily_usd_burned,
        SUM(daily_usd_burned) OVER (ORDER BY day) AS cumulative_usd_burned,
        daily_usd_buyback,
        SUM(daily_usd_buyback) OVER (ORDER BY day) AS cumulative_usd_buyback,
        quickswap_rewards_tokens,
        quickswap_staking_usd,
        total_daily_token_incentive,
        SUM(total_daily_token_incentive) OVER (ORDER BY day) AS cumulative_token_incentive
    FROM combined_data
)

SELECT * FROM final_with_cumulative
ORDER BY day
