{{
    config(
        snowflake_warehouse="COMMON",
        database="RESULTS",
        schema="EZ_METRICS",
        materialized='view'
    )
}}


select
    *
from {{source("GEO", "dim_geo_labels")}}