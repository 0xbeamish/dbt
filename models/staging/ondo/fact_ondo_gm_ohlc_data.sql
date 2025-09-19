{{ 
    config(
        materialized="incremental",
        incremental_strategy="merge",
        snowflake_warehouse="ONDO",
        unique_key=["symbol", "timestamp"],
        merge_exclude_columns=["extraction_date"],
    )
}}

WITH json_parsed AS (
    SELECT 
        PARSE_JSON(source_json) AS source_json
        , extraction_date 
        , source_url
    FROM {{ source("PROD_LANDING", "raw_ondo_gm_ohlc_data") }}
    {% if is_incremental() %}
        WHERE extraction_date > (SELECT MAX(this.extraction_date) FROM {{ this }} as this)
    {% endif %}
)

SELECT 
    l.source_json:"primaryMarket":"symbol"::VARCHAR AS symbol
    , f.value:"open"::FLOAT AS open 
    , f.value:"high"::FLOAT AS high 
    , f.value:"low"::FLOAT AS low 
    , f.value:"close"::FLOAT AS close
    , TO_TIMESTAMP_NTZ(f.value:"timestamp"::VARCHAR) AS timestamp
    , l.extraction_date
FROM json_parsed l,
LATERAL FLATTEN(input => source_json:"primaryMarket":"data") f
QUALIFY ROW_NUMBER() OVER (PARTITION BY l.source_json:"primaryMarket":"symbol"::VARCHAR, f.value:"timestamp"::VARCHAR ORDER BY l.extraction_date DESC) = 1
