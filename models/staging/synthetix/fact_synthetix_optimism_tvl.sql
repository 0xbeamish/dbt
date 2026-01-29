{{
    config(
        materialized="incremental",
        unique_key="unique_id",
        incremental_strategy="merge",
        snowflake_warehouse="SYNTHETIX"
    )
}}

{{forward_filled_address_balances('optimism', 'synthetix', 'pool')}}
