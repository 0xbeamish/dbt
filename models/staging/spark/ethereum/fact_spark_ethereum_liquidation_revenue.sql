{{
    config(
        materialized="incremental",
        snowflake_warehouse="SPARK",
        unique_key=["tx_hash", "event_index"],
    )
}}

{{aave_liquidation_revenue('ethereum', 'spark', '0xC13e21B648A5Ee794902342038FF3aDAB66BE987', 'v3')}}