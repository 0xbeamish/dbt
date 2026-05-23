{{ config(
    enabled=false,
    severity='error',
    snowflake_warehouse='NEXTGEN_EVM_LARGE'
) }}

-- Phase 1.10 rollup-discipline shadow-parity invariant (entity grain).
--
-- Asserts that this cube's unique_senders / unique_receivers EQUALS a fresh shadow
-- COUNT(DISTINCT) compute against vw_evm_token_transfers_labeled JOIN gold_protocol_contracts
-- at the same entity grain, within the GREATEST(1% relative, 1 absolute) tolerance per
-- Bolton I4 for day-boundary dedup-timing noise across independent pipelines.
--
-- Failure-mode: returns offending grain rows where cube vs shadow drift exceeds the
-- tolerance. The CRITICAL bug class this catches: a future refactor that silently switches
-- the fresh recompute to SUM from the contract-grain sibling. SUM(contract_unique_senders)
-- always overcounts (wallets active in multiple contracts under the same entity
-- double-counted), so the entity value would be > shadow. Detects upstream label /
-- protocol-mapping resolution drift too.
--
-- Why not the original SUM(contract) >= entity inequality? Per Bolton SB1: it passes for
-- both correct and broken implementations. Only a fresh-shadow check distinguishes them.
--
-- enabled=false initially — flips with the cube via the enable-PR.

with shadow as (
    select
        tt.block_date,
        tt.artemis_chain_id,
        e.artemis_protocol_id,
        tt.labeled_transfer_type,
        count(distinct tt.from_address) as shadow_unique_senders,
        count(distinct tt.to_address) as shadow_unique_receivers
    from {{ ref('vw_evm_token_transfers_labeled') }} tt
    join (
        select
            artemis_chain_id,
            lower(contract_address) as contract_address,
            artemis_protocol_id
        from {{ ref('gold_protocol_contracts') }}
        where is_current = true
          and asset_class = 'stablecoin'
          and artemis_protocol_id is not null
    ) e
        on tt.artemis_chain_id = e.artemis_chain_id
       and lower(tt.contract_address) = e.contract_address
    where tt.token_asset_class = 'stablecoin'
      and tt.block_date >= dateadd(day, -8, sysdate()::date)
    group by 1, 2, 3, 4
)

select
    c.block_date,
    c.artemis_chain_id,
    c.artemis_protocol_id,
    c.labeled_transfer_type,
    c.unique_senders,
    s.shadow_unique_senders,
    c.unique_receivers,
    s.shadow_unique_receivers
from {{ ref('agg_daily_evm_transfer_metrics_chain_protocol_transfer_type') }} c
left join shadow s
  on c.block_date = s.block_date
 and c.artemis_chain_id = s.artemis_chain_id
 and c.artemis_protocol_id = s.artemis_protocol_id
 and c.labeled_transfer_type = s.labeled_transfer_type
where abs(c.unique_senders - coalesce(s.shadow_unique_senders, 0)) > greatest(0.01 * coalesce(s.shadow_unique_senders, 0), 1)
   or abs(c.unique_receivers - coalesce(s.shadow_unique_receivers, 0)) > greatest(0.01 * coalesce(s.shadow_unique_receivers, 0), 1)
