{{config( materialized="table")}}

SELECT
    to_date(to_timestamp_ntz(replace(value:day::string, ' UTC', ''))) as date,
    value:elector_balance_ton::float as total_staked_native
FROM {{ source("PROD_LANDING", "raw_ton_staking_data") }},
     lateral flatten(input => source_json)
WHERE value:day IS NOT NULL
qualify row_number() over (partition by to_date(to_timestamp_ntz(replace(value:day::string, ' UTC', ''))) order by extraction_date desc) = 1

