{{ config(
    alias="agg_comparison_homepage",
    materialized="incremental",
    unique_key=["run_date", "metric", "chain"],
    incremental_strategy="delete+insert",
    on_schema_change="append_new_columns",
    pre_hook="{% if is_incremental() %}delete from {{ this }} where run_date = current_date{% endif %}",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="NEXTGEN_EVM_XL",
    tags=["quality_hub", "comparison"]
) }}

{#
    Phase 1.5 comparison homepage — TT-7 strip feed. Daily incremental; one row per
    (run_date, metric, chain) — 6 rows on ETH per snapshot.

    Columns:
      - latest_status                : status_overall at latest block_date
      - latest_rel_diff_legacy_vs_scrubbed    : primary A↔B rel diff at latest block_date
      - latest_rel_diff_legacy_vs_raw        : diagnostic A↔C rel diff at latest block_date
      - days_in_breach_30d           : trailing 30d count of primary status ∈ {warn, fail}
      - trend                        : Lens V1 §6.7 — Phase 1.5 ships the raw 30d-breach
                                        count + the concrete day count; UX composes
                                        improving/stable/degrading badges from this if
                                        it wants in Phase 2. Phase 1.5: copy the integer.

    Reads from agg_comparison_chain_date — chain-grain. Each metric's per-day status
    is the canonical source of truth for the homepage strip.

    Cross-ref: Lens V1 §3.2 + §4.4 (homepage strip query pattern), master plan §1, §6.
#}

with chain_grain as (
    select
        block_date,
        chain,
        metric,
        parity_status,
        legacy_value,
        nextgen_scrubbed_value,
        nextgen_raw_value,
        external_value,
        abs_diff_legacy_vs_scrubbed,
        rel_diff_legacy_vs_scrubbed,
        status_legacy_vs_scrubbed,
        abs_diff_legacy_vs_raw,
        rel_diff_legacy_vs_raw,
        status_legacy_vs_raw,
        status_overall
    from {{ ref('agg_comparison_chain_date') }}
    where run_date = (select max(run_date) from {{ ref('agg_comparison_chain_date') }})
      and block_date >= dateadd('day', -30, current_date)
),

with_window as (
    select
        cg.*,
        -- Trailing 30d breach count per (metric, chain). Window covers up to 30 days
        -- of the chain-grain cube; the WHERE-filter above already bounds the source rows.
        sum(case when status_overall in ('warn', 'fail') then 1 else 0 end) over (
            partition by metric, chain
        ) as days_in_breach_30d,
        row_number() over (
            partition by metric, chain
            order by block_date desc
        ) as recency_rank
    from chain_grain cg
)

select
    current_date::date              as run_date,
    metric,
    chain,
    parity_status,
    status_overall::varchar         as latest_status,
    rel_diff_legacy_vs_scrubbed              as latest_rel_diff_legacy_vs_scrubbed,
    abs_diff_legacy_vs_scrubbed              as latest_abs_diff_legacy_vs_scrubbed,
    rel_diff_legacy_vs_raw                  as latest_rel_diff_legacy_vs_raw,
    abs_diff_legacy_vs_raw                  as latest_abs_diff_legacy_vs_raw,
    legacy_value                    as latest_legacy_value,
    nextgen_scrubbed_value                    as latest_nextgen_scrubbed_value,
    nextgen_raw_value                   as latest_nextgen_raw_value,
    external_value                  as latest_external_value,
    block_date                      as latest_block_date,
    days_in_breach_30d,
    days_in_breach_30d::varchar     as trend
from with_window
where recency_rank = 1
