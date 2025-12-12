{{
    config(
        materialized="table",
        snowflake_warehouse="ETHEREUM",
        enabled=false,
    )
}}

-- IMPORTANT NOTE: it is important that this model not be run again. It createes a snapshot of Flipside's ez_balance_deltas table, which they are deprecating on 2025-12-11
-- We need to store a copy of this table in order to be able to recreate downstream models in the future. The core reason being that their new ez_balances_erc20/native_daily
-- tables begin in 2025-06-10. By storing a snapshot of Flispide's old table we have the flexibility to recreate things in the future.

SELECT * FROM ethereum_flipside.core.ez_balance_deltas