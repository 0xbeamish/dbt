{{ config(
    alias="evm_token_breakdown_application",
    materialized="view",
    database="CORE",
    schema="METRICS",
    group="metrics_evm",
    snowflake_warehouse='NEXTGEN_EVM_XS'
) }}

-- Thick-slice breakdown by from/to application — reads vw_evm_token_transfers_labeled
-- directly. Application dims (from_application_id, to_application_id) were dropped from
-- the §1.1 cube grain in the 10 → 5 collapse per plan §"Architecture" thick-slice rule:
-- entity-fan-out breakdowns read the labeled view at query time. Pays EOA double-join
-- cost on read; recommend LARGE warehouse for consumers.
--
-- Supply-impact metrics (mint/burn/release/deposit × usd/native) included per Porter I1
-- for metric-coverage symmetry with vw_evm_token_breakdown_category.

select
    block_date,
    artemis_chain_id,
    from_application_id,
    to_application_id,
    labeled_transfer_type,
    sum(amount_usd) as transfer_volume_usd,
    sum(amount_native)::float as transfer_volume_native,
    count(*) as transfer_count,
    count(distinct transaction_hash) as unique_transactions,
    sum(case when is_supply_increase_mint then amount_usd else 0 end) as mint_volume_usd,
    sum(case when is_supply_increase_mint then amount_native else 0 end)::float as mint_volume_native,
    sum(case when is_supply_decrease_burn then amount_usd else 0 end) as burn_volume_usd,
    sum(case when is_supply_decrease_burn then amount_native else 0 end)::float as burn_volume_native,
    sum(case when is_supply_increase_release then amount_usd else 0 end) as release_volume_usd,
    sum(case when is_supply_increase_release then amount_native else 0 end)::float as release_volume_native,
    sum(case when is_supply_decrease_deposit then amount_usd else 0 end) as deposit_volume_usd,
    sum(case when is_supply_decrease_deposit then amount_native else 0 end)::float as deposit_volume_native
from {{ ref("vw_evm_token_transfers_labeled") }}
where token_asset_class = 'stablecoin'
group by 1, 2, 3, 4, 5
