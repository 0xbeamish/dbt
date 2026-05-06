{{ config(
    tags=['anomaly_testing', 'volume', 'standard_8d737a18'],
    enabled=var('run_anomaly_testing', false),
    severity='error'
) }}

{{ test_volume_no_drop(ref('fact_hyperevm_stablecoin_transfers_standard_8d737a18'), 'DATE_DAY') }}
