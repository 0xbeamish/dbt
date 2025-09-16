{{
    config(
        materialized="incremental",
        snowflake_warehouse="PENDLE",
        unique_key=["tx_hash", "event_index"],
    )
}}

{{ get_pendle_yield_fees_for_chain_by_token('ethereum') }}