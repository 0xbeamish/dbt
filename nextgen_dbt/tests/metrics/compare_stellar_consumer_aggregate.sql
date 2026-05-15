{# Hardcoded disabled per Bolton I2 / Joanna I2 — non-EVM chain, macro reads EVM-only
   sources. Re-enable when non-EVM cube coverage lands per follow-up issue #4091. #}
{{
    config(
        tags=['legacy_comparison', 'legacy_comparison_stablecoins', 'metrics_parity', 'consumer_aggregate', 'stellar'],
        enabled=false,
        snowflake_warehouse='NEXTGEN_EVM_MEDIUM',
        severity='warn'
    )
}}

{#
    Phase 0 #3 (synthesis §C4 / Joanna validation §C7) — consumer-aggregate parity test.

    DISABLED FOR NON-EVM CHAINS (Bolton I2 / Joanna I2): the macro
    `compare_consumer_aggregate` reads `agg_daily_evm_token_transfer_metrics` and
    `vw_evm_token_transfers_labeled`, both EVM-only sources. For stellar (non-EVM) the
    queries would either return zero rows (silent pass — looks like parity but no actual
    comparison happening) or fire systematic warns against EVM-shaped data this chain
    doesn't have. Hardcoded `enabled=false` here makes the coverage gap explicit rather
    than silent. Re-enable once non-EVM cube coverage lands — tracked at issue #4091.

    Tolerances per Joanna §A3 (when re-enabled):
      - volume: rel > 0.1% AND abs > $1B
      - count:  rel > 0.1% AND abs > 1k
      - dau:    rel > 0.1% AND abs > 100

    Slack triage: nextgen_dbt/documentation/operations/parity_failures_slack_triage.md.
#}

{{ compare_consumer_aggregate('stellar') }}
