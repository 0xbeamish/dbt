{{
    config(
        tags=['legacy_comparison', 'legacy_comparison_stablecoins', 'metrics_parity', 'consumer_aggregate', 'avalanche'],
        enabled=var('run_legacy_comparison', false),
        snowflake_warehouse='NEXTGEN_EVM_MEDIUM',
        severity='warn'
    )
}}

{#
    Phase 0 #3 (synthesis §C4 / Joanna validation §C7) — consumer-aggregate parity test.

    Compares the nextgen mart against the chain-grain legacy aggregate that production
    consumers actually read (Akhil catalog adapter at
    gokustats-back-end/artemis/catalog/adapters/total.py:138 + Stablecoin Breakdown view at
    gokustats-back-end/artemis/core/stablecoins/utils.py:32). See the macro
    `compare_consumer_aggregate` for source-selection rationale and the all-branch
    semantic (mint/burn excluded, sender-only DAU per Bolton I1 + Joanna I1 review).

    Catches the gap Joanna identified: existing compare_avalanche_stablecoin_volume.sql tests
    target the per-address fact, but consumer flows read the chain-grain aggregate.
    Fact-level parity passing does NOT guarantee consumer-aggregate numbers match.

    Tolerances per Joanna §A3:
      - volume: rel > 0.1% AND abs > $1B (ETH-scale absolute floor)
      - count:  rel > 0.1% AND abs > 1k
      - dau:    rel > 0.1% AND abs > 100

    Branch: 'all' only — legacy aggregate has p2p / artemis variants but consumer flows read
    the all-branch columns; existing compare_avalanche_stablecoin_volume.sql covers p2p /
    artemis at fact level.

    Severity stays warn during dual-run; flips to error at legacy decommission.
    Slack triage: nextgen_dbt/documentation/operations/parity_failures_slack_triage.md.
#}

{{ compare_consumer_aggregate('avalanche') }}
