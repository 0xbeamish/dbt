{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "event_index"],
        snowflake_warehouse="TYDRO"
    )
}}

{{ aave_liquidation_revenue("ink", "tydro", "0x2816cf15F6d2A220E789aA011D5EE4eB6c47FEbA", version="v3") }}
