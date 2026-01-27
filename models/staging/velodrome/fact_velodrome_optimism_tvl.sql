{{
    config(
        materialized="table",
        unique_key="unique_id",
        snowflake_warehouse="OPTIMISM_TVL_WH"
    )
}}

/*
Velodrome TVL on Optimism
- Uses forward_filled_address_balances macro to track pool balances
- Pools identified from V1 and V2 factory events
- Expected TVL: ~$31M (Optimism only, vs ~$47M total across all chains)
*/

{{ forward_filled_address_balances(
    artemis_application_id="velodrome",
    type="pool",
    chain="optimism"
)}}
