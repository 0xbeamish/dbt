{{
    config(
        tags=['legacy_comparison', 'legacy_comparison_stablecoins', 'metrics_parity', 'avalanche'],
        enabled=var('run_legacy_comparison', false),
        snowflake_warehouse='NEXTGEN_EVM_MEDIUM',
        severity='warn'
    )
}}

{#
    Per plan §1.7 step 3: each chain file instantiates three branch calls (all / p2p / artemis).
    Returns failure rows where any of the 5 metrics (transfer_volume_usd, transfer_count,
    unique_senders, mint_volume_usd, burn_volume_usd) diverge beyond branch-specific tolerance.

    Tolerances per branch + metric live in the macro body. Severity stays warn during
    legacy dual-run; flips to error at legacy decommission per §1.7 step 7.

    Slack triage: when this test fires in the weekly Dagster run, the failure rows feed
    nextgen_dbt/documentation/operations/parity_failures_slack_triage.md (template + escalation).
#}

({{ compare_stablecoin_volume_for_branch('avalanche', 'all') }})
union all
({{ compare_stablecoin_volume_for_branch('avalanche', 'p2p') }})
union all
({{ compare_stablecoin_volume_for_branch('avalanche', 'artemis') }})
