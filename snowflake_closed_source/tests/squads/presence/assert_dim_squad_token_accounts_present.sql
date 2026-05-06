{{ config(
    tags=['anomaly_testing', 'presence', 'squads'],
    enabled=var('run_anomaly_testing', false),
    severity='error'
) }}

{{ test_dim_presence(ref('dim_squad_token_accounts')) }}
