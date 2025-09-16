{{
    config(
        materialized="incremental",
        snowflake_warehouse="PENDLE",
        unique_key = ["date", "chain"]
    )
}}

{{ get_pendle_daus_txns_for_chain('ethereum') }}