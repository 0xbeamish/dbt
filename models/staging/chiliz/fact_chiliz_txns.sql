{{ config(snowflake_warehouse='CHILIZ') }}

{{
    convert_routescan_api_txns_for_chain(chain="chiliz")
}}