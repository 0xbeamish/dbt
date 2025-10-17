-- fact_etherfi_steth_rebase_revenue

{{
    config(
        materialized="incremental",
        unique_key=["transaction_hash", "event_index"],
        snowflake_warehouse="ETHERFI",
    )
}}

WITH etherfi_steth_holdings AS (
  SELECT 
    date,
    SUM(
      CASE 
        WHEN balance_type = 'direct_steth' 
        THEN TRY_CAST(balance_raw AS NUMBER(38,0)) / 1e18
        
        WHEN balance_type LIKE '%wsteth%' 
        THEN (TRY_CAST(balance_raw AS NUMBER(38,0)) * TRY_CAST(wsteth_exchange_rate AS NUMBER(38,0))) / (1e9 * 1e18)
        
        ELSE 0
      END
    ) as total_steth_holdings
  FROM {{ ref('fact_etherfi_steth_holdings_data') }}
  GROUP BY date
)

SELECT 
    e.block_timestamp,
    e.transaction_hash,
    e.event_index,
    e.block_number,
    lower('0xae7ab96520DE3A18E5e111B5EaAb095312D7fE84') as contract_address, -- stETH
    'STAKING_REWARDS' as fee_source,
    'stETH Staking Rewards' as revenue_source,
    'protocol_revenue' as revenue_type,
    COALESCE(
        h.total_steth_holdings * 1e18 * 
        (
          -- Exchange rate after rebase
          (TRY_CAST(e.decoded_log:postTotalEther::string AS NUMBER) / NULLIF(TRY_CAST(e.decoded_log:postTotalShares::string AS NUMBER), 0)) -
          -- Exchange rate before rebase  
          (TRY_CAST(e.decoded_log:preTotalEther::string AS NUMBER) / NULLIF(TRY_CAST(e.decoded_log:preTotalShares::string AS NUMBER), 0))
        ) * 0.025,  -- Protocol keeps ~2.5% of stETH rebasing rewards
        0
    ) as amount_raw,
    COALESCE(
        h.total_steth_holdings * 
        (
          -- Exchange rate after rebase
          (TRY_CAST(e.decoded_log:postTotalEther::string AS NUMBER) / NULLIF(TRY_CAST(e.decoded_log:postTotalShares::string AS NUMBER), 0)) -
          -- Exchange rate before rebase  
          (TRY_CAST(e.decoded_log:preTotalEther::string AS NUMBER) / NULLIF(TRY_CAST(e.decoded_log:preTotalShares::string AS NUMBER), 0))
        ) * 0.025,  -- Protocol keeps ~2.5% of stETH rebasing rewards
        0
    ) as amount_native,
    COALESCE(
        h.total_steth_holdings * 
        (
          -- Exchange rate after rebase
          (TRY_CAST(e.decoded_log:postTotalEther::string AS NUMBER) / NULLIF(TRY_CAST(e.decoded_log:postTotalShares::string AS NUMBER), 0)) -
          -- Exchange rate before rebase  
          (TRY_CAST(e.decoded_log:preTotalEther::string AS NUMBER) / NULLIF(TRY_CAST(e.decoded_log:preTotalShares::string AS NUMBER), 0))
        ) * 0.025 * COALESCE(p.price, 0),  -- Protocol keeps ~2.5% of stETH rebasing rewards
        0
    ) as amount_usd
FROM {{ ref('fact_ethereum_decoded_events') }} e
LEFT JOIN etherfi_steth_holdings h ON h.date = DATE(e.block_timestamp)
LEFT JOIN {{ source("ETHEREUM_FLIPSIDE_PRICE", "ez_prices_hourly") }} p 
    ON lower(p.token_address) = lower('0xae7ab96520DE3A18E5e111B5EaAb095312D7fE84') 
    AND p.hour = DATE_TRUNC('hour', e.block_timestamp)
WHERE 
    lower(e.contract_address) = lower('0xae7ab96520DE3A18E5e111B5EaAb095312D7fE84') -- stETH
    AND e.event_name = 'TokenRebased'
    AND e.decoded_log_status = true
    AND e.block_timestamp >= '2024-03-13'
    AND h.total_steth_holdings IS NOT NULL -- Only process rebase events where we have holdings data
    AND h.total_steth_holdings > 0
    
    {% if is_incremental() %}
    AND e.block_timestamp > (SELECT MAX(block_timestamp) FROM {{ this }})
    {% endif %}