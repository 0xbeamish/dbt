{{ config(
    tags=['anomaly_truths', 'volume', 'squads'],
    enabled=var('run_anomaly_truths', false),
    severity='error'
) }}

{{ test_volume_no_drop(ref('fact_squads_usdc_accounts_by_product'), 'date') }}
