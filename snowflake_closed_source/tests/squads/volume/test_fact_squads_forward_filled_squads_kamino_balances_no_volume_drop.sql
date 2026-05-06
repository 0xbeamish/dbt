{{ config(
    tags=['anomaly_testing', 'volume', 'squads'],
    enabled=var('run_anomaly_testing', false),
    severity='error'
) }}

{{ test_volume_no_drop(ref('fact_squads_forward_filled_squads_kamino_balances'), 'date') }}
