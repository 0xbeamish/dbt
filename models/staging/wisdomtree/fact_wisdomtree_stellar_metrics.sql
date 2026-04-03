{{config(materialized="table",snowflake_warehouse="WISDOMTREE")}}

SELECT
    date
    , ticker
    , 'stellar' AS chain
    , contract_address
    , txns
    , mints_native
    , burns_native
    , transfers_native AS transfer_volume_native
    , balance_native
    , dau
    , holders AS holder_count
FROM {{ ref('fact_stellar_wisdomtree_rwas_fundamental_data') }}
