{{
    config(
        materialized="table",
        snowflake_warehouse="DYDX",
        unique_key=["date", "ticker"],
    )
}}

WITH raw_market_data AS (
    SELECT 
        extraction_date,
        DATE_TRUNC('day', extraction_date) as date,
        
        -- Extract market identifier fields
        f.key as ticker,
        f.value:"clobPairId"::STRING as clob_pair_id,
        f.value:"status"::STRING as status,
        f.value:"marketType"::STRING as market_type,
        
        -- Price data
        f.value:"oraclePrice"::FLOAT as oracle_price,
        f.value:"priceChange24H"::FLOAT as price_change_24h,
        
        -- Volume and trading metrics
        f.value:"volume24H"::FLOAT as volume_24h_usd,
        f.value:"trades24H"::INTEGER as trades_24h,
        
        -- Open interest data
        f.value:"openInterest"::FLOAT as open_interest,
        f.value:"baseOpenInterest"::FLOAT as base_open_interest,
        f.value:"openInterestLowerCap"::FLOAT as open_interest_lower_cap,
        f.value:"openInterestUpperCap"::FLOAT as open_interest_upper_cap,
        
        -- Funding rate
        f.value:"nextFundingRate"::FLOAT as next_funding_rate,
        f.value:"defaultFundingRate1H"::FLOAT as default_funding_rate_1h,
        
        -- Margin requirements
        f.value:"initialMarginFraction"::FLOAT as initial_margin_fraction,
        f.value:"maintenanceMarginFraction"::FLOAT as maintenance_margin_fraction,
        
        -- Market parameters
        f.value:"atomicResolution"::INTEGER as atomic_resolution,
        f.value:"quantumConversionExponent"::INTEGER as quantum_conversion_exponent,
        f.value:"tickSize"::FLOAT as tick_size,
        f.value:"stepSize"::FLOAT as step_size,
        f.value:"stepBaseQuantums"::INTEGER as step_base_quantums,
        f.value:"subticksPerTick"::INTEGER as subticks_per_tick,
        
        -- Calculated fields
        f.value:"openInterest"::FLOAT * f.value:"oraclePrice"::FLOAT as open_interest_usd,
        f.value:"baseOpenInterest"::FLOAT * f.value:"oraclePrice"::FLOAT as base_open_interest_usd,
        
        -- Calculate leverage (1 / initial_margin_fraction)
        CASE 
            WHEN f.value:"initialMarginFraction"::FLOAT > 0 
            THEN 1 / f.value:"initialMarginFraction"::FLOAT 
            ELSE NULL 
        END as max_leverage,
        
        -- Funding rate annualized (assuming 8hr funding periods, 3 per day, 365 days)
        f.value:"nextFundingRate"::FLOAT * 3 * 365 * 100 as funding_rate_annualized_pct,
        
        -- Market utilization (if caps are set)
        CASE 
            WHEN f.value:"openInterestUpperCap"::FLOAT > 0 
            THEN (f.value:"openInterest"::FLOAT / f.value:"openInterestUpperCap"::FLOAT) * 100
            ELSE NULL 
        END as market_utilization_pct
        
    FROM {{ source('PROD_LANDING', 'raw_dydx_v4_perpetuals_markets_metadata') }},
    LATERAL FLATTEN(input => PARSE_JSON(SOURCE_JSON):markets) f
)

-- Get the latest data per market per day using max_by
SELECT
    date,
    ticker,
    
    -- Use MAX_BY to get the most recent values for each field within each day
    MAX_BY(clob_pair_id, extraction_date) as clob_pair_id,
    MAX_BY(status, extraction_date) as status,
    MAX_BY(market_type, extraction_date) as market_type,
    
    -- Latest price data for the day
    MAX_BY(oracle_price, extraction_date) as oracle_price,
    MAX_BY(price_change_24h, extraction_date) as price_change_24h,
    
    -- Latest volume and trading metrics for the day
    MAX_BY(volume_24h_usd, extraction_date) as volume_24h_usd,
    MAX_BY(trades_24h, extraction_date) as trades_24h,
    
    -- Latest open interest data for the day
    MAX_BY(open_interest, extraction_date) as open_interest,
    MAX_BY(base_open_interest, extraction_date) as base_open_interest,
    MAX_BY(open_interest_lower_cap, extraction_date) as open_interest_lower_cap,
    MAX_BY(open_interest_upper_cap, extraction_date) as open_interest_upper_cap,
    MAX_BY(open_interest_usd, extraction_date) as open_interest_usd,
    MAX_BY(base_open_interest_usd, extraction_date) as base_open_interest_usd,
    
    -- Latest funding rates for the day
    MAX_BY(next_funding_rate, extraction_date) as next_funding_rate,
    MAX_BY(default_funding_rate_1h, extraction_date) as default_funding_rate_1h,
    MAX_BY(funding_rate_annualized_pct, extraction_date) as funding_rate_annualized_pct,
    
    -- Latest margin requirements for the day
    MAX_BY(initial_margin_fraction, extraction_date) as initial_margin_fraction,
    MAX_BY(maintenance_margin_fraction, extraction_date) as maintenance_margin_fraction,
    MAX_BY(max_leverage, extraction_date) as max_leverage,
    
    -- Latest market parameters for the day
    MAX_BY(atomic_resolution, extraction_date) as atomic_resolution,
    MAX_BY(quantum_conversion_exponent, extraction_date) as quantum_conversion_exponent,
    MAX_BY(tick_size, extraction_date) as tick_size,
    MAX_BY(step_size, extraction_date) as step_size,
    MAX_BY(step_base_quantums, extraction_date) as step_base_quantums,
    MAX_BY(subticks_per_tick, extraction_date) as subticks_per_tick,
    
    -- Latest calculated metrics for the day
    MAX_BY(market_utilization_pct, extraction_date) as market_utilization_pct,
    
    -- Track the latest extraction time for data quality
    MAX(extraction_date) as latest_extraction_date,
    COUNT(*) as intraday_updates_count,
    
    -- Additional aggregations for the day
    AVG(oracle_price) as avg_price_daily,
    MAX(oracle_price) as max_price_daily,
    MIN(oracle_price) as min_price_daily,
    SUM(volume_24h_usd) as total_volume_sampled,
    
    -- Determine if market is actively trading
    CASE 
        WHEN MAX_BY(status, extraction_date) = 'ACTIVE' 
            AND MAX_BY(trades_24h, extraction_date) > 0 
        THEN TRUE 
        ELSE FALSE 
    END as is_active_market
    
FROM raw_market_data
GROUP BY date, ticker
ORDER BY date DESC, ticker
