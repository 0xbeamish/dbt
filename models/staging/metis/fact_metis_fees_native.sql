{{ config(snowflake_warehouse='METIS') }}

{{
    convert_routescan_api_fees_native_for_chain(chain="metis")
}}