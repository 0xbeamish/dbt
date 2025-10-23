{{config(materialized="table",snowflake_warehouse="WISDOMTREE")}}

{{wisdomtree_evm_rwa_fundamental_data('avalanche')}}