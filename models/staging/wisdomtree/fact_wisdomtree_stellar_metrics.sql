{{config(materialized="table",snowflake_warehouse="WISDOMTREE")}}

SELECT
    parquet_raw:date::date AS date
    , parquet_raw:ticker::string AS ticker
    , 'stellar' AS chain
    , NULL AS contract_address
    , parquet_raw:txns::int AS txns
    , parquet_raw:mints_native::float AS mints_native
    , parquet_raw:burns_native::float AS burns_native
    , parquet_raw:transfers_native::float AS transfer_volume_native
    , parquet_raw:balance_native::float AS balance_native
    , parquet_raw:dau::int AS dau
    , parquet_raw:holders::int AS holder_count
FROM {{ source('PROD_LANDING', 'raw_stellar_fact_stellar_wisdomtree_rwas_parquet') }}