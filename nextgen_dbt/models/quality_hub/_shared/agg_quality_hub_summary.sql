{{ config(
    alias="agg_quality_hub_summary",
    materialized="incremental",
    unique_key=["run_date", "module", "signal_key", "grain_keys_hash"],
    incremental_strategy="delete+insert",
    on_schema_change="append_new_columns",
    pre_hook="{% if is_incremental() %}delete from {{ this }} where run_date = current_date{% endif %}",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="NEXTGEN_EVM_XL",
    tags=["quality_hub"]
) }}

{#
    Quality Hub summary — UNION roll-up across module summaries that share the
    generic signal-grain shape. Current scope: external_pegs module only.

    Scope note: this model does NOT roll up agg_comparison_homepage (the legacy-vs-nextgen
    parity comparison strip). The two have incompatible schemas:
      - this model: (run_date, module, signal_key, grain_keys, grain_keys_hash,
                     value, threshold_warn, threshold_fail, status)
      - agg_comparison_homepage: (run_date, metric, chain, parity_status,
                                  latest_status, rel_diff_*, days_in_breach_30d, trend)
    Comparison-UI consumers read agg_comparison_homepage directly. Extending this
    model to include the comparison lane would require a normalization layer that
    projects the metric-specific shape into the generic signal shape.

    Grain: (run_date, module, signal_key, grain_keys_hash, value, threshold_warn,
    threshold_fail, status).
    Modules union together — adding a module = adding a CTE branch.

    Cross-ref: Lens B §1.4 + master plan §1.4.
#}

with migration as (
    -- migration_validation_summary retired alongside the parity cube layer; the
    -- legacy_vs_parity drift signal it carried is superseded by the wide cube's
    -- nextgen_scrubbed vs legacy comparison in agg_comparison_chain_*_date.
    select
        cast(null as date)             as run_date,
        'migration_validation'::varchar as module,
        cast(null as varchar)          as signal_key,
        cast(null as object)           as grain_keys,
        cast(null as varchar)          as grain_keys_hash,
        cast(null as float)            as value,
        cast(null as float)            as threshold_warn,
        cast(null as float)            as threshold_fail,
        cast(null as varchar)          as status
    where false
),

pegs as (
    select
        run_date,
        'external_pegs'::varchar as module,
        signal_key,
        grain_keys,
        grain_keys_hash,
        value,
        threshold_warn,
        threshold_fail,
        status
    from {{ ref('agg_external_peg_summary') }}
    {% if is_incremental() %}
    where run_date >= dateadd('day', -7, current_date)
    {% endif %}
)

select * from migration
union all
select * from pegs
