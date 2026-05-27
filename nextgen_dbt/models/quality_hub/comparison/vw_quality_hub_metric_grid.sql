{{ config(
    alias="vw_quality_hub_metric_grid",
    materialized="view",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="NEXTGEN_EVM_XL",
    tags=["quality_hub", "comparison", "canonical_observations", "serving_view"]
) }}

{#
    Wide serving view for screenshot-style Quality Hub grids.

    This view is intentionally wide because it is a UI/API serving surface. The
    canonical storage remains `agg_quality_hub_metric_observations`.
#}

with observations_raw as (
    select *
    from {{ ref('agg_quality_hub_metric_observations') }}
),

protocol_enrichment as (
    select
        chain,
        lower(contract_address) as contract_address,
        token_symbol,
        protocol_code,
        artemis_protocol_id,
        asset_class
    from {{ ref('gold_protocol_contracts') }}
    where is_current = true
),

observations as (
    select
        o.* exclude (symbol, artemis_protocol_id),
        coalesce(o.symbol, pc.token_symbol) as symbol,
        coalesce(o.artemis_protocol_id, pc.artemis_protocol_id) as artemis_protocol_id,
        pc.protocol_code,
        pc.asset_class
    from observations_raw o
    left join protocol_enrichment pc
        on o.chain = pc.chain
       and lower(o.contract_address) = pc.contract_address
),

pivoted as (
    select
        run_date,
        block_date,
        domain,
        grain_type,
        aggregate_key_hash,
        chain,
        contract_address,
        symbol,
        artemis_protocol_id,
        protocol_code,
        asset_class,
        labeled_transfer_type,
        metric,
        unit,
        max(case when series_label = 'legacy_filtered'       then value end) as value_legacy_filtered,
        max(case when series_label = 'legacy_circulating'    then value end) as value_legacy_circulating,
        max(case when series_label = 'legacy_observed'       then value end) as value_legacy_observed,
        max(case when series_label = 'nextgen_filtered'      then value end) as value_nextgen_filtered,
        max(case when series_label = 'nextgen_observed'      then value end) as value_nextgen_observed,
        max(case when series_label = 'nextgen_circulating'   then value end) as value_nextgen_circulating,
        max(case when series_label = 'nextgen_total'         then value end) as value_nextgen_total,
        max(case when series_label = 'coingecko_reported'    then value end) as value_coingecko_reported,
        max(case when series_label = 'dune_reported'         then value end) as value_dune_reported,
        max(case when series_label = 'defillama_reported'    then value end) as value_defillama_reported,
        max(case parity_status
            when 'parity_drift_known' then 5
            when 'pending_phase_2' then 4
            when 'parity_warn' then 3
            when 'nextgen_only' then 2
            when 'external_only' then 1
            else 0
        end) as parity_status_rank
    from observations
    group by 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14
),

ranked_pairwise as (
    select
        run_date,
        block_date,
        grain_type,
        aggregate_key_hash,
        metric,
        unit,
        status as worst_pairwise_status,
        rel_diff as worst_pairwise_rel_diff,
        abs_diff as worst_pairwise_abs_diff,
        left_series_label || '_vs_' || right_series_label as worst_pairwise_label,
        row_number() over (
            partition by run_date, block_date, grain_type, aggregate_key_hash, metric, unit
            order by status_rank desc, rel_diff desc nulls last, abs_diff desc nulls last
        ) as pairwise_rank
    from {{ ref('vw_quality_hub_metric_pairwise_diffs') }}
)

select
    p.run_date,
    p.block_date,
    p.domain,
    p.grain_type,
    p.aggregate_key_hash,
    p.chain,
    p.contract_address,
    p.symbol,
    p.artemis_protocol_id,
    p.protocol_code,
    p.asset_class,
    p.labeled_transfer_type,
    p.metric,
    p.unit,
    p.value_legacy_filtered,
    p.value_legacy_circulating,
    p.value_legacy_observed,
    p.value_nextgen_filtered,
    p.value_nextgen_observed,
    p.value_nextgen_circulating,
    p.value_nextgen_total,
    p.value_coingecko_reported,
    p.value_dune_reported,
    p.value_defillama_reported,
    rp.worst_pairwise_status,
    rp.worst_pairwise_rel_diff,
    rp.worst_pairwise_abs_diff,
    rp.worst_pairwise_label,
    case p.parity_status_rank
        when 5 then 'parity_drift_known'
        when 4 then 'pending_phase_2'
        when 3 then 'parity_warn'
        when 2 then 'nextgen_only'
        when 1 then 'external_only'
    end::varchar as parity_status
from pivoted p
left join ranked_pairwise rp
    on  p.run_date           = rp.run_date
    and p.block_date         = rp.block_date
    and p.grain_type         = rp.grain_type
    and p.aggregate_key_hash = rp.aggregate_key_hash
    and p.metric             = rp.metric
    and p.unit               = rp.unit
    and rp.pairwise_rank     = 1
