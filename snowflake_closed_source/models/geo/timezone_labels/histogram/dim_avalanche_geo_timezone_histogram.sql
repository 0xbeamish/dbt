{{
    config(
        materialized="incremental",
        unique_key=["address", "chain"],
        snowflake_warehouse="TIMEZONE",
    )
}}
{{ timezone_histogram("avalanche") }}
