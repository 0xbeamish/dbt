{{ config(
    tags=['anomaly_truths', 'volume', 'squads'],
    enabled=var('run_anomaly_truths', false),
    severity='error'
) }}

{{ test_volume_no_drop(ref('fact_squads_jupiter_trades'), 'block_timestamp') }}
