{{ config(materialized="table", tags=["dat_fundamental_metrics"]) }}

with parsed_data as (
    select 
        -- Parse the JSON array and extract the first (and only) element
        parse_json(source_json)[0] as kpi_data,
        extraction_date,
        source_url
    from {{ source("PROD_LANDING", "raw_microstrategy_kpi_data") }}
),

structured_data as (
    select 
        -- Numeric fields (already numbers)
        kpi_data:"annualizedVolatility"::int as annualized_volatility,
        kpi_data:"debtByMc"::float as debt_by_mc,
        kpi_data:"debtPrefByMC"::float as debt_pref_by_mc,
        kpi_data:"historicVolatility"::float as historic_volatility,
        kpi_data:"prefByMc"::float as pref_by_mc,
        kpi_data:"price"::float as stock_price,
        
        -- String fields with commas - remove commas and convert to numbers
        replace(kpi_data:"averageVolume"::string, ',', '')::float as average_volume,
        replace(kpi_data:"averageVolumeVariance"::string, ',', '')::float as average_volume_variance,
        replace(kpi_data:"bse"::string, ',', '')::float as bse,
        replace(kpi_data:"dailyVolume"::string, ',', '')::float as daily_volume,
        replace(kpi_data:"debt"::string, ',', '')::float as debt,
        replace(kpi_data:"entVal"::string, ',', '')::float as enterprise_value,
        replace(kpi_data:"marketCap"::string, ',', '')::float as market_cap,
        replace(kpi_data:"marketCapVarVal"::string, ',', '')::float as market_cap_var_val,
        replace(kpi_data:"oneYear"::string, ',', '')::float as one_year_return,
        replace(kpi_data:"pref"::string, ',', '')::float as preferred_shares,
        replace(kpi_data:"prevEntVal"::string, ',', '')::float as prev_enterprise_value,
        replace(kpi_data:"priceVarVal"::string, ',', '')::float as stock_price_var_val,
        replace(kpi_data:"threeMonth"::string, ',', '')::float as three_month_return,
        
        -- Percentage fields (already decimals as strings)
        kpi_data:"averageVolumePerc"::float as average_volume_perc,
        kpi_data:"entValPerc"::float as enterprise_value_perc,
        kpi_data:"marketCapVarPerc"::float as market_cap_var_perc,
        kpi_data:"priceVarPerc"::float as stock_price_var_perc,
        
        -- Boolean fields
        kpi_data:"averageVolumeNeg"::boolean as average_volume_negative,
        kpi_data:"marketCapNeg"::boolean as market_cap_negative,
        kpi_data:"negative"::boolean as is_negative,
        
        -- String fields
        kpi_data:"company"::string as company_ticker,
        kpi_data:"timeStamp"::string as timestamp_display,
        
        -- Timestamp conversion
        to_timestamp(kpi_data:"timeStampUtc"::string) as data_timestamp,
        date_trunc('day', to_timestamp(kpi_data:"timeStampUtc"::string)) as data_date,
        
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

