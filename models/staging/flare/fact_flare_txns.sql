{{ config(snowflake_warehouse='FLARE') }}

{{
    convert_routescan_api_txns_for_chain(chain="flare")
}}