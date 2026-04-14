{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fundamentals",
    materialized="incremental",
    unique_key=["block_date", "artemis_chain_id"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    cluster_by=["block_date"],
    database="CORE",
    schema="SVM",
    group="svm_core"
) }}

-- CORE.SVM: Daily fundamentals aggregated from fact_svm_transactions
-- Grain: (block_date, artemis_chain_id)
-- Metrics: txn counts, DAU (distinct first signer), fees, compute units, block count

select
    block_date,
    artemis_chain_id,
    chain,
    vm_type,

    count(distinct tx_hash) as txn_count,
    count(distinct case when succeeded = true then tx_hash end) as successful_txn_count,
    count(distinct signers[0]::varchar) as dau,
    sum(fee) as total_fees_native,
    avg(fee) as avg_fee_native,
    sum(units_consumed) as total_units_consumed,
    count(distinct block_number) as block_count

from {{ ref("fact_svm_transactions") }}
where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
group by block_date, artemis_chain_id, chain, vm_type
