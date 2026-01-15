{{ 
    config(
        materialized="incremental",
        snowflake_warehouse="MORPHO",
        unique_key=["transaction_hash","event_index"],
    )
}}

{{morpho_event_WithdrawCollateral('worldchain', '0xE741BC7c34758b4caE05062794E8Ae24978AF432', 'morpho')}}