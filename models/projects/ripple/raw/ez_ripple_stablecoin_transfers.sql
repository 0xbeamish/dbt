{{
    config(
        materialized="view",
        snowflake_warehouse="RIPPLE",
        database="ripple",
        schema="raw",
        alias="ez_stablecoin_transfers",
    )
}}

select
    *
from {{ref("fact_ripple_stablecoin_transfers")}}