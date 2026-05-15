{{
    config(
        tags=['legacy_comparison', 'legacy_comparison_stablecoins', 'metrics_parity', 'stellar', 'pending_nextgen_mart'],
        enabled=false,
        snowflake_warehouse='NEXTGEN_EVM_MEDIUM',
        severity='warn'
    )
}}

{#
    Per plan §1.7 step 1: stellar is a chain in the legacy stablecoin universe but does NOT
    have a nextgen mart target yet (chain is not in evm_chains_config / not in
    agg_daily_evm_token_transfer_metrics or vw_evm_token_transfers_labeled). Test scaffolded with
    enabled=false; flip to var-gated when the nextgen sibling cube ships.

    Tracking issue: §1.7 acceptance criterion ("at least 10 of the 16 newly-added chains" —
    chains without a nextgen mart target stay yellow until their sibling lands). Re-enable
    pattern when ready: change enabled=false → enabled=var('run_legacy_comparison', false).

    The macro body works for any chain present in the cube + labeled view; enabling this test
    once the chain ships in nextgen is a one-line edit.
#}

({{ compare_stablecoin_volume_for_branch('stellar', 'all') }})
union all
({{ compare_stablecoin_volume_for_branch('stellar', 'p2p') }})
union all
({{ compare_stablecoin_volume_for_branch('stellar', 'artemis') }})
