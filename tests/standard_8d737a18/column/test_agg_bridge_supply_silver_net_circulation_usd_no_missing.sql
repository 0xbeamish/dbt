{{ config(
    tags=['anomaly_truths', 'column', 'standard_8d737a18'],
    enabled=var('run_anomaly_truths', false),
    severity='error'
) }}

{{ test_column_no_missing_when_expected(
    ref('agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver'),
    'DATE',
    'NET_CIRCULATION_USD'
) }}
