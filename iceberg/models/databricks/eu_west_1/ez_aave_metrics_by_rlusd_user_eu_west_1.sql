{{
    config(
        materialized='incremental_unity_catalog_delete_insert',
        alias='ez_aave_metrics_by_rlusd_user',
        database="ARTEMIS_ICEBERG_UNITY_CATALOG_EU_WEST_1",
        schema="prod",
        snowflake_warehouse='ICEBERG_SHARING',
        incremental_key='DATE',
        backfill_date='2020-01-01',
    )
}}

select
    date
    , pool
    , user_address
    , balance_raw::string as balance_raw
    , balance_native
    , balance_usd
from RESULTS.EZ_METRICS_BY_DIMENSION.ez_aave_metrics_by_rlusd_user
