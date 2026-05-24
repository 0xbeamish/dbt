{{ config(
    enabled=false,
    severity='error',
    snowflake_warehouse='NEXTGEN_EVM_LARGE'
) }}

-- Phase 1.9 rollup-discipline shadow-parity invariant per Bolton SB1.
--
-- Asserts that this rollup cube's unique_senders / unique_receivers EQUALS a fresh
-- shadow COUNT(DISTINCT) compute against vw_evm_token_transfers_labeled at the same
-- rollup grain, within the GREATEST(1% relative, 1 absolute) tolerance per Bolton I4
-- for day-boundary dedup-timing noise across independent pipelines.
--
-- Failure-mode: returns offending grain rows where rollup vs shadow drift exceeds the
-- tolerance. The CRITICAL bug class this catches: a future refactor that silently
-- replaces the fresh-recompute with SUM from the daily sibling. SUM(daily_unique_senders)
-- always overcounts (wallets active on multiple days double-counted), so the rollup
-- value would be > shadow. Detects upstream label-resolution drift too.
--
-- Why not the original SUM(daily) >= rollup inequality? Per Bolton SB1: it passes for
-- both correct and broken implementations. Only a fresh-shadow check distinguishes them.
--
-- enabled=false initially — flips with the cube via the enable-PR.
--
-- Shadow window matches the production cube's build_date_cte_filter exactly
-- (raw dateadd, no date_trunc wrap) per #3993 — the prior date_trunc wrapper
-- snapped the start back to a Monday and gave the shadow up to 6 extra days
-- the cube did not see, producing spurious partial-week divergences.

with shadow as (
    select
        date_trunc('week', block_date)::date as week_start_date,
        artemis_chain_id,
        contract_address,
        token_symbol,
        token_asset_class,
        labeled_transfer_type,
        count(distinct from_address) as shadow_unique_senders,
        count(distinct to_address) as shadow_unique_receivers
    from {{ ref('vw_evm_token_transfers_labeled') }}
    where token_asset_class = 'stablecoin'
      and block_date >= dateadd(day, -49, sysdate()::date)
    group by 1, 2, 3, 4, 5, 6
)

select
    c.week_start_date,
    c.artemis_chain_id,
    c.contract_address,
    c.token_symbol,
    c.token_asset_class,
    c.labeled_transfer_type,
    c.unique_senders,
    s.shadow_unique_senders,
    c.unique_receivers,
    s.shadow_unique_receivers
from {{ ref('agg_weekly_evm_transfer_metrics_chain_contract_transfer_type') }} c
left join shadow s
  on c.week_start_date = s.week_start_date
 and c.artemis_chain_id = s.artemis_chain_id
 and c.contract_address = s.contract_address
 and c.token_symbol = s.token_symbol
 and c.token_asset_class = s.token_asset_class
 and c.labeled_transfer_type = s.labeled_transfer_type
where abs(c.unique_senders - coalesce(s.shadow_unique_senders, 0)) > greatest(0.01 * coalesce(s.shadow_unique_senders, 0), 1)
   or abs(c.unique_receivers - coalesce(s.shadow_unique_receivers, 0)) > greatest(0.01 * coalesce(s.shadow_unique_receivers, 0), 1)
