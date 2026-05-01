{{ config(
    tags=['anomaly_truths', 'freshness', 'standard_8d737a18'],
    enabled=var('run_anomaly_truths', false),
    severity='error'
) }}

select
    max(DATE_DAY) as latest_date_day,
    current_date - max(DATE_DAY) as days_stale
from {{ ref('fact_hyperevm_stablecoin_transfers_standard_8d737a18') }}
having current_date - max(DATE_DAY) > 2 or count(*) = 0
