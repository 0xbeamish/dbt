{{ config(
    tags=['anomaly_truths', 'volume', 'squads'],
    enabled=var('run_anomaly_truths', false),
    severity='error'
) }}

{{ test_volume_no_drop(ref('ez_squads_metrics_by_product'), 'date') }}
