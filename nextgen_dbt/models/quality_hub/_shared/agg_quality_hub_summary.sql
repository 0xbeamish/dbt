{{ config(
    alias="agg_quality_hub_summary",
    materialized="incremental",
    unique_key=["run_date", "module", "signal_key", "grain_keys_hash"],
    incremental_strategy="delete+insert",
    on_schema_change="append_new_columns",
    pre_hook="{% if is_incremental() %}delete from {{ this }} where run_date = current_date{% endif %}",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="ANALYTICS_XL",
    tags=["quality_hub"]
) }}

{#
    Quality Hub summary — UNION roll-up across all module summaries. Single feed for
    the hub-app homepage tile-row.

    Grain: (run_date, module, signal_key, grain_keys_hash, value, threshold_*, status).
    Modules union together — adding a module = adding a CTE branch.

    Cross-ref: Lens B §1.4 + master plan §1.4.
#}

with migration as (
    select
        run_date,
        'migration_validation'::varchar as module,
        signal_key,
        grain_keys,
        grain_keys_hash,
        value,
        threshold_warn,
        threshold_fail,
        status
    from {{ ref('agg_migration_validation_summary') }}
    {% if is_incremental() %}
    where run_date >= dateadd('day', -7, current_date)
    {% endif %}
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
