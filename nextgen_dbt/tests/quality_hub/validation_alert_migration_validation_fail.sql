{{ config(
    tags=['validation_alert', 'quality_hub', 'migration_validation'],
    severity='warn',
    snowflake_warehouse='ANALYTICS_XL'
) }}

-- Singular test — fails when any migration_validation signal is in 'fail' status on the
-- latest run_date. Tagged validation_alert; elementary's existing Slack runner picks up
-- failing rows and routes to #data-alerts (per Lens B §2.2 + Bolton §Q5 reuse).
--
-- severity='warn' during Phase 1 wave-up — flip to 'error' once threshold values are
-- ratified empirically against Joanna's parity-history probe.

select
    run_date,
    signal_key,
    grain_keys,
    value,
    threshold_warn,
    threshold_fail,
    status
from {{ ref('agg_migration_validation_summary') }}
where run_date = current_date
  and status = 'fail'
