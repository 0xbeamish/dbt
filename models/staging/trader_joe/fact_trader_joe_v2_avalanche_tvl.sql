{{
    config(
        materialized="incremental",
        unique_key='unique_id',
        snowflake_warehouse="TRADER_JOE",
    )
}}

-- Calculates daily TVL for Trader Joe V2 Liquidity Book pools on Avalanche
-- Uses vault balance tracking (forward_filled_address_balances) since Flipside doesn't decode LB events
-- Covers V2.0, V2.1, and V2.2 LBPair contracts

{{ forward_filled_address_balances('avalanche', 'trader_joe', 'spot_pool') }}
