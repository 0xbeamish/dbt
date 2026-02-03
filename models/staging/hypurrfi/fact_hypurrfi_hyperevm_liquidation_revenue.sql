{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "event_index"],
        snowflake_warehouse="HYPURRFI"
    )
}}

{{ aave_liquidation_revenue("hyperevm", "hypurrfi", "0xceCcE0EB9DD2Ef7996e01e25DD70e461F918A14b", version="v3") }}
