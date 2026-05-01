{{ config(
    tags=['anomaly_truths', 'presence', 'squads'],
    enabled=var('run_anomaly_truths', false),
    severity='error'
) }}

{{ test_dim_presence(ref('dim_squads_drift_user_mapping')) }}
