{{
    config(
        materialized="table",
        snowflake_warehouse="SQUADS",
        database="squads",
        schema="core",
        alias="ez_metrics_by_token"
    )
}}
select
    date
    , token
    , converted_usdc_supply
from {{ref("fact_squads_converted_supply_by_token")}}
where date < to_date(sysdate())