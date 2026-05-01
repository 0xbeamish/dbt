{{ config(
    tags=['anomaly_truths', 'volume', 'squads'],
    enabled=var('run_anomaly_truths', false),
    severity='error'
) }}

{{ test_volume_no_drop(ref('fact_squads_forward_filled_squads_kamino_balances'), 'date') }}
