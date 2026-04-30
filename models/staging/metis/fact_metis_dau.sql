{{ config(snowflake_warehouse='METIS') }}

{{
    convert_routescan_api_daus_for_chain(chain="metis")
}}