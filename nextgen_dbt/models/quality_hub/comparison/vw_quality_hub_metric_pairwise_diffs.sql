{{ config(
    alias="vw_quality_hub_metric_pairwise_diffs",
    materialized="view",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="NEXTGEN_EVM_XL",
    tags=["quality_hub", "comparison", "canonical_observations"]
) }}

{#
    Pairwise comparison edges derived from canonical Quality Hub observations.

    The canonical observation table is long by source. This view generates the
    eligible series-to-series comparison pairs at query time, avoiding hardcoded
    legacy-vs-nextgen-only axes in the storage model.

    Same-source pairs are intentional. They surface methodology deltas such as
    nextgen_filtered vs nextgen_observed and nextgen_circulating vs nextgen_total,
    not just cross-source parity deltas.

    Directional thresholds are only applied when the pair has a clear
    legacy-vs-nextgen orientation. Other pairs remain bidirectional because
    "nextgen below legacy only" has no source-agnostic meaning for
    nextgen-vs-external or same-source methodology comparisons.
#}

with observations_raw as (
    select *
    from {{ ref('agg_quality_hub_metric_observations') }}
    where is_diffable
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

pairs as (
    select
        l.run_date,
        l.block_date,
        l.domain,
        l.grain_type,
        l.aggregate_key_hash,
        l.chain,
        l.contract_address,
        l.symbol,
        l.artemis_protocol_id,
        l.protocol_code,
        l.asset_class,
        l.labeled_transfer_type,
        l.metric,
        l.comparison_group,
        l.unit,
        l.series_label as left_series_label,
        r.series_label as right_series_label,
        l.source as left_source,
        r.source as right_source,
        l.metric_type as left_metric_type,
        r.metric_type as right_metric_type,
        l.value as left_value,
        r.value as right_value,
        coalesce(l.warn_relative, r.warn_relative, l.tolerance_relative, r.tolerance_relative)::float as warn_relative,
        coalesce(l.fail_relative, r.fail_relative)::float as fail_relative,
        coalesce(l.absolute_floor, r.absolute_floor, l.tolerance_absolute, r.tolerance_absolute)::float as absolute_floor,
        coalesce(l.direction, r.direction)::varchar as direction,
        l.parity_status as left_parity_status,
        r.parity_status as right_parity_status,
        greatest(l.loaded_at, r.loaded_at)::timestamp_ntz as loaded_at
    from observations l
    inner join observations r
        on  l.run_date           = r.run_date
        and l.block_date         = r.block_date
        and l.grain_type         = r.grain_type
        and l.aggregate_key_hash = r.aggregate_key_hash
        and l.metric             = r.metric
        and l.comparison_group   = r.comparison_group
        and l.unit               = r.unit
        and l.series_label       < r.series_label
),

with_diffs as (
    select
        *,
        abs(right_value - left_value)::float as abs_diff,
        (
            abs(right_value - left_value)
            / nullif(greatest(abs(left_value), abs(right_value)), 0)
        )::float as rel_diff
    from pairs
),

classified as (
    select
        *,
        case
            when left_value is null or right_value is null then 'info'
            when direction = 'nx_below_lg_only'
              and left_source = 'legacy'
              and right_source = 'nextgen'
              and right_value >= left_value then 'pass'
            when direction = 'nx_below_lg_only'
              and left_source = 'nextgen'
              and right_source = 'legacy'
              and left_value >= right_value then 'pass'
            when abs_diff < absolute_floor then 'pass'
            when fail_relative is not null and rel_diff >= fail_relative then 'fail'
            when warn_relative is not null and rel_diff >= warn_relative then 'warn'
            else 'pass'
        end::varchar as status
    from with_diffs
)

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
    comparison_group,
    unit,
    left_series_label,
    right_series_label,
    left_source,
    right_source,
    left_metric_type,
    right_metric_type,
    left_value,
    right_value,
    abs_diff,
    rel_diff,
    warn_relative,
    fail_relative,
    absolute_floor,
    direction,
    left_parity_status,
    right_parity_status,
    status,
    case
        when status = 'info' then 0
        when status = 'pass' then 1
        when status = 'warn' then 2
        when status = 'fail' then 3
    end::int as status_rank,
    loaded_at
from classified
