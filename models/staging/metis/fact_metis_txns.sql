{{ config(snowflake_warehouse='METIS') }}

{{
    convert_routescan_api_txns_for_chain(chain="metis")
}}