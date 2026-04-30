{{ config(snowflake_warehouse='FLARE') }}

{{
    convert_routescan_api_fees_native_for_chain(chain="flare")
}}