{{ config(
    enabled=false,
    severity='error',
    snowflake_warehouse='NEXTGEN_EVM_LARGE'
) }}

-- Phase 1.9 rollup-discipline shadow-parity invariant per Bolton SB1.
-- See rollup_shadow_parity_weekly_token_transfer_metrics for the full rationale.
-- Monthly variant — 92-day shadow window mirrors the cube's 3-month lookback.
-- enabled=false initially — flips with the cube via the enable-PR.

with shadow as (
    select
        date_trunc('month', block_date)::date as month_start_date,
        artemis_chain_id,
        contract_address,
        token_symbol,
        token_asset_class,
        labeled_transfer_type,
        count(distinct from_address) as shadow_unique_senders,
        count(distinct to_address) as shadow_unique_receivers
    from {{ ref('vw_evm_token_transfers_labeled') }}
    where token_asset_class = 'stablecoin'
      and block_date >= dateadd(day, -92, sysdate()::date)  -- align to cube CTE filter, #3993
    group by 1, 2, 3, 4, 5, 6
)

select
    c.month_start_date,
    c.artemis_chain_id,
    c.contract_address,
    c.token_symbol,
    c.token_asset_class,
    c.labeled_transfer_type,
    c.unique_senders,
    s.shadow_unique_senders,
    c.unique_receivers,
    s.shadow_unique_receivers
from {{ ref('agg_monthly_evm_transfer_metrics_chain_contract_transfer_type') }} c
left join shadow s
  on c.month_start_date = s.month_start_date
 and c.artemis_chain_id = s.artemis_chain_id
 and c.contract_address = s.contract_address
 and c.token_symbol = s.token_symbol
 and c.token_asset_class = s.token_asset_class
 and c.labeled_transfer_type = s.labeled_transfer_type
where abs(c.unique_senders - coalesce(s.shadow_unique_senders, 0)) > greatest(0.01 * coalesce(s.shadow_unique_senders, 0), 1)
   or abs(c.unique_receivers - coalesce(s.shadow_unique_receivers, 0)) > greatest(0.01 * coalesce(s.shadow_unique_receivers, 0), 1)
