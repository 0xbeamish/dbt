{{
    config(
        materialized="incremental",
        snowflake_warehouse="NOVA",
        unique_key=["date"],
        incremental_strategy="merge"
    )
}}

{{ dune_dex_volumes("nova") }}