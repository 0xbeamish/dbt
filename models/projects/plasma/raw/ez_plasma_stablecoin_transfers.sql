{{
    config(
        materialized="view",
        snowflake_warehouse="PLASMA",
        database="plasma",
        schema="raw",
        alias="ez_stablecoin_transfers",
    )
}}

select
    *
from {{ref("fact_plasma_stablecoin_transfers")}}