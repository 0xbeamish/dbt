{{
    config(
        materialized="table",
        snowflake_warehouse="JUPITER",
        unique_key=["date", "mint"],
    )
}}

WITH raw_perp_data AS (
    SELECT 
        extraction_date,
        DATE_TRUNC('day', extraction_date) as date,
        value:"mint"::STRING as mint,
        value:"pubkey"::STRING as pubkey,
        value:"symbol"::STRING as symbol,
        value:"name"::STRING as name,
        
        -- Token amounts
        value:"aumTokenAmount"::NUMBER as aum_token_amount,
        value:"aumTokenAmountFormatted"::FLOAT as aum_token_amount_formatted,
        value:"locked"::NUMBER as locked,
        value:"owned"::NUMBER as owned,
        
        -- USD values
        value:"aumUsd"::NUMBER as aum_usd,
        value:"aumUsdFormatted"::FLOAT as aum_usd_formatted,
        value:"guaranteedUsd"::NUMBER as guaranteed_usd,
        
        -- Staking data
        value:"totalStakedAmountLamports"::NUMBER as total_staked_amount_lamports,
        value:"totalStakedAmountUsd"::NUMBER as total_staked_amount_usd,
        value:"totalStakedAmountUsdFormatted"::FLOAT as total_staked_amount_usd_formatted,
        
        -- Weightage percentages
        value:"currentWeightagePct"::FLOAT as current_weightage_pct,
        value:"targetWeightagePct"::FLOAT as target_weightage_pct,
        value:"utilizationPct"::FLOAT as utilization_pct,
        
        -- Short position data
        value:"globalShortAveragePrice"::NUMBER as global_short_average_price,
        value:"globalShortSizes"::NUMBER as global_short_sizes,
        value:"shortPnlDelta"::NUMBER as short_pnl_delta,
        value:"shortTradersHasProfit"::BOOLEAN as short_traders_has_profit,
        
        -- Calculated fields
        (value:"aumUsdFormatted"::FLOAT * value:"utilizationPct"::FLOAT) / 100 as open_interest_usd,
        value:"aumUsdFormatted"::FLOAT - (value:"guaranteedUsd"::NUMBER / 1e6) as available_liquidity_usd,
        (value:"guaranteedUsd"::NUMBER / NULLIF(value:"aumUsd"::NUMBER, 0)) * 100 as guaranteed_utilization_pct
        
    FROM {{ source('PROD_LANDING', 'raw_jupiter_open_interest') }},
    LATERAL FLATTEN(input => PARSE_JSON(SOURCE_JSON)) f
)

-- Get the latest data per market per day using max_by
SELECT
    date,
    mint,
    
    -- Use MAX_BY to get the most recent values for each field within each day
    MAX_BY(pubkey, extraction_date) as pubkey,
    MAX_BY(symbol, extraction_date) as symbol,
    MAX_BY(name, extraction_date) as name,
    
    -- Latest token amounts for the day
    MAX_BY(aum_token_amount, extraction_date) as aum_token_amount,
    MAX_BY(aum_token_amount_formatted, extraction_date) as aum_token_amount_formatted,
    MAX_BY(locked, extraction_date) as locked_amount,
    MAX_BY(owned, extraction_date) as owned_amount,
    
    -- Latest USD values for the day
    MAX_BY(aum_usd, extraction_date) as aum_usd,
    MAX_BY(aum_usd_formatted, extraction_date) as aum_usd_formatted,
    MAX_BY(guaranteed_usd, extraction_date) as guaranteed_usd,
    
    -- Latest staking data for the day
    MAX_BY(total_staked_amount_lamports, extraction_date) as total_staked_amount_lamports,
    MAX_BY(total_staked_amount_usd, extraction_date) as total_staked_amount_usd,
    MAX_BY(total_staked_amount_usd_formatted, extraction_date) as total_staked_amount_usd_formatted,
    
    -- Latest percentages for the day
    MAX_BY(current_weightage_pct, extraction_date) as current_weightage_pct,
    MAX_BY(target_weightage_pct, extraction_date) as target_weightage_pct,
    MAX_BY(utilization_pct, extraction_date) as utilization_pct,
    
    -- Latest short position data for the day
    MAX_BY(global_short_average_price, extraction_date) as global_short_average_price,
    MAX_BY(global_short_sizes, extraction_date) as global_short_sizes,
    MAX_BY(short_pnl_delta, extraction_date) as short_pnl_delta,
    MAX_BY(short_traders_has_profit, extraction_date) as short_traders_has_profit,
    
    -- Latest calculated fields for the day
    MAX_BY(open_interest_usd, extraction_date) as open_interest_usd,
    MAX_BY(available_liquidity_usd, extraction_date) as available_liquidity_usd,
    MAX_BY(guaranteed_utilization_pct, extraction_date) as guaranteed_utilization_pct,
    
    -- Track the latest extraction time for data quality
    MAX(extraction_date) as latest_extraction_date,
    COUNT(*) as intraday_updates_count
    
FROM raw_perp_data
GROUP BY date, mint
ORDER BY date DESC, symbol
