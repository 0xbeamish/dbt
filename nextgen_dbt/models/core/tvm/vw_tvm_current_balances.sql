{# Disabled: depends on vw_tvm_address_balances_enriched which is disabled.
   Re-enable together with the address-balances chain (issue #4809). #}
{{ config(
    enabled=false,
    alias="vw_current_balances",
    materialized="view",
    database="GOLD",
    schema="TVM",
    snowflake_warehouse='NEXTGEN_TON_LARGE',
    group="tvm_core"
) }}

-- GOLD.TVM: Current balance per (chain, address, contract) — latest known state
--
-- One row per position: the most recent balance from
-- fact_tvm_address_balances. Uses the enriched view to include token
-- identity, reserve detection, and pricing alongside native balance data.
--
-- Equivalent to legacy ton.prod_core.dim_ton_current_balances (which
-- runs MAX_BY(balance_token, block_timestamp) per (address, contract)).
-- The block_date grain difference is intentional — the EVM template
-- collapses per-event to per-day at base, then takes the latest day's
-- row here.
--
-- Use for: wallet portfolio queries, current jetton holder counts, API
-- endpoints that need "what does this address hold right now?"
--
-- Pricing note: balance_usd uses the price from the LAST ACTIVITY DATE,
-- not today's price. For mark-to-market (current prices), join
-- daily_token_prices_by_chain at the target date separately.

select *
from {{ ref("vw_tvm_address_balances_enriched") }}
qualify row_number() over (
    partition by artemis_chain_id, address, contract_address
    order by block_date desc
) = 1
