{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "event_index"],
        snowflake_warehouse="PENDLE",
    )
}}

{{get_pendle_reward_fees_for_chain_by_token('arbitrum')}}