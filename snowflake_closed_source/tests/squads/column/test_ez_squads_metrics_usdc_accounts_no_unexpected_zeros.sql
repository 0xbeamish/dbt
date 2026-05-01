{{ config(
    tags=['anomaly_truths', 'column', 'squads'],
    enabled=var('run_anomaly_truths', false),
    severity='error'
) }}

{{ test_column_no_zeros_when_expected_nonzero(
    ref('ez_squads_metrics'),
    'date',
    'usdc_accounts',
    where_extra='usdc_accounts is not null'
) }}
