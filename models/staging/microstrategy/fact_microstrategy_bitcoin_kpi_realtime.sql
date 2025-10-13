{{ config(materialized="table",
tags=["dat_fundamental_metrics"]) }}

with parsed_data as (
    select 
        -- Parse the JSON and extract the results object
        parse_json(source_json):"results" as btc_results,
        parse_json(source_json):"timestamp"::string as json_timestamp,
        extraction_date,
        source_url
    from {{ source("PROD_LANDING", "raw_microstrategy_bitcoin_kpi_data") }}
),

structured_data as (
    select 
        -- String fields with commas - remove commas and convert to numbers
        replace(btc_results:"btcGainQtd"::string, ',', '')::float as btc_gain_qtd,
        replace(btc_results:"btcGainYTD"::string, ',', '')::float as btc_gain_ytd,
        replace(btc_results:"btcHoldings"::string, ',', '')::float as btc_holdings,
        replace(btc_results:"btcNav"::string, ',', '')::float as btc_nav,
        replace(btc_results:"btcNavVarVal"::string, ',', '')::float as btc_nav_var_val,
        replace(btc_results:"prevBtcNav"::string, ',', '')::float as prev_btc_nav,
        replace(btc_results:"latestPriceString"::string, ',', '')::float as latest_price_formatted,
        replace(btc_results:"prevDayPriceString"::string, ',', '')::float as prev_day_price_formatted,
        replace(btc_results:"priceVarVal"::string, ',', '')::float as price_var_val,
        
        -- Numeric fields (already numbers)
        btc_results:"btcNavNumber"::float as btc_nav_number,
        btc_results:"debtByBN"::int as debt_by_bn,
        btc_results:"debtPrefByBN"::int as debt_pref_by_bn,
        btc_results:"latestPrice"::float as latest_btc_price,
        btc_results:"prefByBN"::int as pref_by_bn,
        btc_results:"prevDayPrice"::float as prev_day_btc_price,
        
        -- Percentage field
        btc_results:"priceVarPerc"::float as price_var_perc,
        
        -- Boolean field
        btc_results:"btcNavNeg"::boolean as btc_nav_negative,
        
        -- Timestamp conversion
        to_timestamp(json_timestamp) as data_timestamp,
        date_trunc('day', to_timestamp(json_timestamp)) as data_date,
        
        -- Metadata
        extraction_date,
        source_url
    from parsed_data
),

latest_data as (
    select *
    from structured_data
    qualify row_number() over (
        partition by data_date 
        order by extraction_date desc
    ) = 1
)

select * from latest_data
order by data_date desc, extraction_date desc
