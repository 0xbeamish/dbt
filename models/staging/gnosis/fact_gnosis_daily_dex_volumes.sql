{{
    config(
        materialized="incremental",
        snowflake_warehouse="GNOSIS",
        unique_key=["date"],
        incremental_strategy="merge"
    )
}}

{{ dune_dex_volumes("gnosis") }}