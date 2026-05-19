{{ config(
    tags=['legacy_comparison', 'metrics_parity', 'stellar', 'chain_rollup'],
    enabled=var('run_stellar_legacy_parity', false),
    snowflake_warehouse='NEXTGEN_TESTING_MEDIUM',
    severity='warn'
) }}

{#
    Stellar chain-rollup parity — total txns (classic + soroban).

    Compares nextgen agg_daily_stellar_chain_metrics.txns against legacy
    STELLAR.CORE.EZ_METRICS (chain_txns = classic_txns + soroban_txns).

    Threshold: 0.1% relative drift. Txn counts should be near-exact between
    the two pipelines — same underlying SDF Hubble source. The 0.1% slack
    absorbs partition-boundary off-by-one.

    Also explicitly checks classic vs soroban split: nextgen's is_soroban
    discriminator (carried through bronze) should match legacy's split per
    PR #4498 review (is_soroban standardization).

    Gate + severity: same as compare_stellar_chain_dau (var-gated, warn).
#}

with nextgen as (
    select
        block_date,
        txns as nextgen_txns,
        classic_txns as nextgen_classic_txns,
        soroban_txns as nextgen_soroban_txns
    from {{ ref('agg_daily_chain_metrics') }}
    where block_date >= dateadd('day', -30, current_date)
      and chain = 'stellar'
),

legacy as (
    select
        date as block_date,
        coalesce(classic_txns, 0) + coalesce(soroban_txns, 0) as legacy_txns,
        coalesce(classic_txns, 0) as legacy_classic_txns,
        coalesce(soroban_txns, 0) as legacy_soroban_txns
    from {{ source('LEGACY_STELLAR_CORE', 'ez_metrics') }}
    where date >= dateadd('day', -30, current_date)
),

joined as (
    select
        n.block_date,
        n.nextgen_txns, l.legacy_txns,
        n.nextgen_classic_txns, l.legacy_classic_txns,
        n.nextgen_soroban_txns, l.legacy_soroban_txns,
        case
            when l.legacy_txns = 0 then null
            else abs(n.nextgen_txns - l.legacy_txns) / l.legacy_txns::float
        end as total_drift,
        case
            when l.legacy_classic_txns = 0 then null
            else abs(n.nextgen_classic_txns - l.legacy_classic_txns) / l.legacy_classic_txns::float
        end as classic_drift,
        case
            when l.legacy_soroban_txns = 0 then null
            else abs(n.nextgen_soroban_txns - l.legacy_soroban_txns) / l.legacy_soroban_txns::float
        end as soroban_drift
    from nextgen n
    inner join legacy l using (block_date)
)

select *
from joined
where total_drift > 0.001
   or classic_drift > 0.001
   or soroban_drift > 0.001
