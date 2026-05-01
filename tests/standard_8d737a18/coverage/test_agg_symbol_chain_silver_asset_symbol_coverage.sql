{{ config(
    tags=['anomaly_truths', 'coverage', 'standard_8d737a18'],
    enabled=var('run_anomaly_truths', false),
    severity='error'
) }}

{{ test_dim_coverage(
    ref('agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18_silver'),
    'DATE_DAY',
    'ASSET_SYMBOL'
) }}
