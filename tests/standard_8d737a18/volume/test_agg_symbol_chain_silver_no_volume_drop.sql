{{ config(
    tags=['anomaly_truths', 'volume', 'standard_8d737a18'],
    enabled=var('run_anomaly_truths', false),
    severity='error'
) }}

{{ test_volume_no_drop(ref('agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18_silver'), 'DATE_DAY') }}
