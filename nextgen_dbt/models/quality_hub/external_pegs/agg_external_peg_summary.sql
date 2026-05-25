{{ config(
    alias="agg_external_peg_summary",
    materialized="incremental",
    unique_key=["run_date", "signal_key", "grain_keys_hash"],
    incremental_strategy="delete+insert",
    on_schema_change="append_new_columns",
    pre_hook="{% if is_incremental() %}delete from {{ this }} where run_date = current_date{% endif %}",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="NEXTGEN_EVM_XL",
    tags=["quality_hub", "external_pegs"]
) }}

{#
    External peg summary — daily roll-up. One row per signal-day-grain.

    Resolution at QUERY TIME (master plan §11 A1 + Lens B §2.4): the per-metric view
    fans out across all configured sources via UNION ALL; here we QUALIFY ROW_NUMBER
    OVER (priority_rank ASC) to pick the primary source per (run_date, metric, chain,
    contract_address). Phase 1 has only one source per metric so this is a no-op for
    selection but makes the multi-source pattern available for Phase 2 additions.

    `has_disagreement` flags rows where two configured sources differ by >
    disagreement_warn / disagreement_fail (per metric in validation_thresholds.yml).
    Phase 1 has only one source for the one Phase 1 metric, so `has_disagreement`
    is always false — column ships now to keep the contract stable.

    Cross-ref: Lens B §2.4, master plan §11 A1.
#}

with all_sources as (
    -- Phase 1: one metric, one source. UNION ALL is a one-arm union; future metrics
    -- + sources extend this CTE without touching downstream resolution logic.
    select
        block_date,
        'stablecoin_supply'   as metric,
        chain,
        contract_address,
        source,
        peg_value_usd         as peg_value,
        hub_value_usd         as hub_value,
        abs_diff,
        rel_diff
    from {{ ref('vw_external_peg_stablecoin_supply') }}
    where block_date >= dateadd('day', -30, current_date)
),

ranked as (
    -- Phase 1 only ships the stablecoin_supply metric — `rank_source_priority` is metric-scoped,
    -- so the ranked CTE filters to that one metric. When Phase 2 adds more metrics, this needs
    -- to dispatch the priority rank PER metric (e.g. via build_threshold_case_expr-style or by
    -- splitting into per-metric ranked CTEs and union-ing them). Don't add a second metric to
    -- `all_sources` without updating this CTE — silent drop otherwise.
    select
        *,
        {{ rank_source_priority('stablecoin_supply', 'source') }} as priority_rank
    from all_sources
    where metric = 'stablecoin_supply'
),

primary_per_grain as (
    select
        *
    from ranked
    qualify row_number() over (
        partition by block_date, metric, chain, contract_address
        order by priority_rank asc nulls last
    ) = 1
),

disagreement as (
    select
        block_date,
        metric,
        chain,
        contract_address,
        coalesce(max(rel_diff), 0) - coalesce(min(rel_diff), 0) as source_spread,
        count(distinct source) as source_count
    from all_sources
    where peg_value is not null
    group by 1, 2, 3, 4
),

-- Materialise per-row thresholds once so the macro CASE expression isn't re-emitted
-- (and re-evaluated by Snowflake) downstream.
with_thresholds as (
    select
        p.*,
        {{ build_threshold_case_expr('external_pegs', 'metrics', 'warn_relative', 'p.metric') }}                  as threshold_warn,
        {{ build_threshold_case_expr('external_pegs', 'metrics', 'fail_relative', 'p.metric') }}                  as threshold_fail,
        {{ build_threshold_case_expr('external_pegs', 'metrics', 'disagreement_fail_relative', 'p.metric') }}     as disagreement_fail_threshold
    from primary_per_grain p
)

select
    current_date  as run_date,
    'external_pegs.' || t.metric as signal_key,
    object_construct(
        'metric', t.metric,
        'chain', t.chain,
        'contract_address', t.contract_address
    ) as grain_keys,
    sha1(concat_ws('|', t.metric, t.chain, t.contract_address)) as grain_keys_hash,
    t.source       as primary_source,
    t.metric,
    t.chain,
    t.contract_address,
    t.peg_value    as primary_value,
    t.hub_value,
    t.abs_diff,
    t.rel_diff     as value,
    t.threshold_warn,
    t.threshold_fail,
    case
        when t.rel_diff is null               then 'info'
        when t.rel_diff >= t.threshold_fail   then 'fail'
        when t.rel_diff >= t.threshold_warn   then 'warn'
        else 'pass'
    end as status,
    coalesce(d.source_spread > t.disagreement_fail_threshold, false) as has_disagreement
from with_thresholds t
left join disagreement d
    on  t.block_date = d.block_date
    and t.metric = d.metric
    and t.chain = d.chain
    and t.contract_address = d.contract_address
