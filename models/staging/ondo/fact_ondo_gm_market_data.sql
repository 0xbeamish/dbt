{{ 
    config(
        materialized="incremental",
        incremental_strategy="merge",
        snowflake_warehouse="ONDO",
        unique_key=["symbol", "timestamp"]
    )
}}

SELECT 
    s.value:"primaryMarket":"symbol"::VARCHAR AS symbol
    , TO_TIMESTAMP_NTZ(s.value:"timestamp"::VARCHAR) AS timestamp
    , s.value:"primaryMarket":"price"::FLOAT AS price
    , s.value:"primaryMarket":"priceChange24h"::FLOAT AS price_change_24h
    , s.value:"primaryMarket":"priceChangePct24h"::FLOAT AS price_change_pct_24h
    , s.value:"primaryMarket":"priceHistory24h"::ARRAY AS price_history_24h
    , s.value:"primaryMarket":"sharesMultiplier"::FLOAT AS shares_multiplier
    , s.value:"primaryMarket":"totalHolders"::INT AS total_holders
    , s.value:"underlyingMarket":"ticker"::VARCHAR AS underlying_ticker
    , s.value:"underlyingMarket":"averageVolume"::INT AS underlying_avg_volume
    , s.value:"underlyingMarket":"marketCap"::INT AS underlying_market_cap
    , s.value:"underlyingMarket":"price"::FLOAT AS underlying_price
    , s.value:"underlyingMarket":"priceHigh52w"::FLOAT AS underlying_52w_high
    , s.value:"underlyingMarket":"priceLow52w"::FLOAT AS underlying_52w_low
    , s.value:"underlyingMarket":"sharesOutstanding"::INT AS underlying_shares_outstanding
    , s.value:"underlyingMarket":"volume"::INT AS underlying_volume
FROM {{ source("PROD_LANDING", "raw_ondo_gm_market_data") }} md,
LATERAL FLATTEN(input => md.source_json) s
WHERE 1=1
{% if is_incremental() %}
    AND TO_TIMESTAMP_NTZ(s.value:"timestamp"::VARCHAR) > (SELECT MAX(this.timestamp) FROM {{ this }} as this)
{% endif %}
