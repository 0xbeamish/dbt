{{ config(
    alias="vw_current_balances",
    materialized="view",
    database="GOLD",
    schema="MOVEVM",
    snowflake_warehouse='NEXTGEN_MOVEVM_LARGE',
    group="movevm_core"
) }}

-- Current balance per (chain, address, contract) — latest known state
--
-- One row per position: the most recent balance from fact_movevm_address_balances.
-- Reads from the enriched view so consumers get decimals, pricing, token identity,
-- and reserve detection alongside raw balance data.
--
-- Use for: wallet portfolio queries, current holder counts, API endpoints
-- that need "what does this address hold right now?"
--
-- Pricing note: balance_usd uses the price from the LAST ACTIVITY DATE,
-- not today's price. For mark-to-market, join vw_coingecko_daily_token_observations_by_chain at
-- the target date separately.

select *
from {{ ref("vw_movevm_address_balances_enriched") }}
qualify row_number() over (
    partition by artemis_chain_id, address, contract_address
    order by block_date desc
) = 1
