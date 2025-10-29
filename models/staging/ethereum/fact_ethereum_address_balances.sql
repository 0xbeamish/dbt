-- This table only works for newer tokens that follow the standard ERC20 mint burn transfer patterns.
-- For tokens like USDT it the data is incomplete.
{{ 
    config(
        snowflake_warehouse="BALANCES_LG", 
        materialized="incremental", 
        unique_key=["block_timestamp", "block_number", "contract_address", "address"],
        incremental_predicates = ["DBT_INTERNAL_DEST.address_prefix = DBT_INTERNAL_SOURCE.address_prefix"]
    )
}}

{{ evm_address_balances("ethereum") }}