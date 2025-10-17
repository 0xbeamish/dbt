{{
    config(
        materialized="incremental",
        snowflake_warehouse="KAIA",
        unique_key=["date"],
        incremental_strategy="merge"
    )
}}

{{ dune_dex_volumes("kaia") }}