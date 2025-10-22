{{
    config(
        materialized="incremental",
        snowflake_warehouse="OPTIMISM",
        unique_key=["tx_hash", "index"],
        incremental_predicates = [
            "DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -5, sysdate())"
        ]
    )
}}

{{ get_token_transfer_filtered('optimism') }}
