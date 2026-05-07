{{ config(
    tags=['validation_alert', 'quality_hub', 'external_pegs'],
    severity='warn',
    snowflake_warehouse='ANALYTICS_XL'
) }}

-- Singular test — fails when any external_pegs signal is in 'fail' status on the latest
-- run_date. Same wiring as the migration_validation sibling: tagged validation_alert,
-- elementary's existing Slack runner routes failing rows to #data-alerts.

select
    run_date,
    signal_key,
    grain_keys,
    primary_source,
    primary_value,
    hub_value,
    rel_diff as value,
    threshold_warn,
    threshold_fail,
    status,
    has_disagreement
from {{ ref('agg_external_peg_summary') }}
where run_date = current_date
  and status = 'fail'
