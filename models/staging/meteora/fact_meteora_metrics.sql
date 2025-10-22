{{
    config(
        materialized="table",
        snowflake_warehouse="METEORA",
    )
}}

WITH tvl_agg AS (
    SELECT 
        date, 
        SUM(tvl) AS tvl
    FROM {{ ref('fact_meteora_amm_tvl') }}
    GROUP BY date
),
fees_agg AS (
    SELECT 
        date, 
        SUM(total_fee_usd) AS total_fee_usd,
        SUM(protocol_fee_usd) AS protocol_fee_usd,
        SUM(partner_fee_usd) AS partner_fee_usd,
        SUM(lp_fee_usd) AS lp_fee_usd,
        SUM(referral_fee_usd) AS referral_fee_usd
    FROM {{ ref('fact_meteora_dammv2_fees') }}
    GROUP BY date
),
amm_metrics AS (
    SELECT
        v1.date AS date,
        'AMM' AS type,
        v1.unique_traders AS dau,
        v1.number_of_swaps AS spot_txns,
        v1.trading_volume AS spot_volume,
        v1.trading_volume AS volume,
        tvl_agg.tvl AS tvl,
        NULL AS coins_minted,
        NULL AS graduated_tokens,
        NULL AS aggregated_fdmc_usd,
        NULL AS launchpad_txns,
        NULL AS launchpad_volumes,
        v1.fees + fees_agg.total_fee_usd AS fees,
        NULL AS trading_fees,
        v1.fees * 0.20 + fees_agg.protocol_fee_usd AS protocol_fees,
        fees_agg.partner_fee_usd AS partner_fees,
        fees_agg.lp_fee_usd + v1.fees * 0.80 AS lp_fees,
        fees_agg.referral_fee_usd AS referral_fees
    FROM {{ ref('fact_meteora_amm_metrics') }} v1
    LEFT JOIN tvl_agg USING (date)
    LEFT JOIN fees_agg USING (date)
),
dbc_metrics AS (
    SELECT
        date,
        'DBC' AS type,
        dau,                        
        NULL AS spot_txns,          
        NULL AS spot_volume,         
        spot_volume AS volume,      
        NULL AS tvl,               
        coins_minted,             
        graduated_tokens,        
        aggregated_fdmc_usd,        
        spot_txns AS launchpad_txns, 
        spot_volume AS launchpad_volumes, 
        fees,                      
        trading_fees,             
        protocol_fees,        
        NULL AS partner_fees,       
        NULL AS lp_fees,           
        referral_fees                
    FROM {{ ref('fact_meteora_dbc_metrics') }}
),
dlmm_metrics AS (
    SELECT
        date,
        'DLMM' AS type,
        unique_traders AS dau,
        number_of_swaps AS spot_txns,
        trading_volume AS spot_volume,
        trading_volume AS volume,
        tvl,
        NULL AS coins_minted,
        NULL AS graduated_tokens,
        NULL AS aggregated_fdmc_usd,
        NULL AS launchpad_txns,
        NULL AS launchpad_volumes,
        dlmm_spot_fees AS fees,
        NULL AS trading_fees,
        dlmm_spot_fees * 0.05 AS protocol_fees,
        NULL AS partner_fees,
        dlmm_spot_fees * 0.95 AS lp_fees,
        NULL AS referral_fees
    FROM {{ ref('fact_meteora_dlmm_metrics') }}
),
date_spine AS (
    SELECT date
    FROM {{ ref('dim_date_spine') }}
    WHERE date BETWEEN '2023-10-03' AND TO_DATE(SYSDATE())
),
unified_metrics AS (
    SELECT * FROM amm_metrics
    UNION ALL
    SELECT * FROM dbc_metrics
    UNION ALL
    SELECT * FROM dlmm_metrics
)
SELECT
    ds.date,
    um.type,
    SUM(um.dau) AS dau,
    SUM(um.spot_txns) AS spot_txns,
    SUM(um.spot_volume) AS spot_volume,
    SUM(um.volume) AS volume,
    SUM(um.tvl) AS tvl,
    SUM(um.coins_minted) AS coins_minted,
    SUM(um.graduated_tokens) AS graduated_tokens,
    SUM(um.aggregated_fdmc_usd) AS aggregated_fdmc_usd,
    SUM(um.launchpad_txns) AS launchpad_txns,
    SUM(um.launchpad_volumes) AS launchpad_volumes,
    SUM(um.fees) AS fees,
    SUM(um.trading_fees) AS trading_fees,
    SUM(um.protocol_fees) AS protocol_fees,
    SUM(um.partner_fees) AS partner_fees,
    SUM(um.lp_fees) AS lp_fees,
    SUM(um.referral_fees) AS referral_fees
FROM date_spine ds
LEFT JOIN unified_metrics um
  ON ds.date = um.date
WHERE um.type IS NOT NULL
GROUP BY ds.date, um.type
ORDER BY ds.date, um.type