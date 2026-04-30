{{
    config(
        materialized="table",
        snowflake_warehouse="SQUADS",
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION'
    )
}}
select
    date
    , token
    , converted_usdc_supply
from {{ref("fact_squads_converted_supply_by_token")}}
where date < to_date(sysdate())