{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "event_index"],
    )
}}

{{
    fact_uniswap_v2_fork_swap_events(
        "0x8909Dc15e40173Ff4699343b6eB8132c65e18eC6",
        "base",
    )
}}
