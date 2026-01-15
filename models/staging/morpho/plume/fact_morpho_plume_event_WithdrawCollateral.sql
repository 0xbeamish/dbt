{{ 
    config(
        materialized="incremental",
        snowflake_warehouse="MORPHO",
        unique_key=["transaction_hash","event_index"],
    )
}}

{{morpho_event_WithdrawCollateral('plume', '0x42b18785CE0Aed7BF7Ca43a39471ED4C0A3e0bB5', 'morpho')}}