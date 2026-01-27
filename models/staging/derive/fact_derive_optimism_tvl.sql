{{
    config(
        materialized="table",
        unique_key="unique_id",
        snowflake_warehouse="OPTIMISM_TVL_WH"
    )
}}

/*
Derive (formerly Lyra) TVL on Optimism
- Uses forward_filled_address_balances macro to track vault balances
- 15 vault addresses: 8 current + 7 legacy
- Target TVL: ~$22M (Optimism only, vs ~$71M total across all chains)
*/

{{ forward_filled_address_balances(
    artemis_application_id="derive",
    type="pool",
    chain="optimism"
)}}
