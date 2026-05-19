{{ config(
    tags=['legacy_comparison', 'metrics_parity', 'stellar', 'chain_rollup'],
    enabled=var('run_stellar_legacy_parity', false),
    snowflake_warehouse='NEXTGEN_TESTING_MEDIUM',
    severity='warn'
) }}

{#
    Stellar chain-rollup parity — ledger close count.

    Compares nextgen agg_daily_stellar_chain_metrics.ledgers_closed against
    legacy STELLAR.CORE.EZ_METRICS.ledgers_closed.

    Stellar closes ledgers every ~5–6s, so a healthy day is ~15,000
    ledgers. Both pipelines read from the same SDF Hubble history_ledgers
    source, so this should be near-exact.

    Threshold: off-by-1 only at the partition boundary (one ledger
    spanning the date boundary). Returning rows where abs_diff > 1.

    Gate + severity: same as compare_stellar_chain_dau.
#}

with nextgen as (
    select block_date, ledgers_closed as nextgen_ledgers_closed
    from {{ ref('agg_daily_chain_metrics') }}
    where block_date >= dateadd('day', -30, current_date)
      and chain = 'stellar'
),

legacy as (
    select date as block_date, ledgers_closed as legacy_ledgers_closed
    from {{ source('LEGACY_STELLAR_CORE', 'ez_metrics') }}
    where date >= dateadd('day', -30, current_date)
),

joined as (
    select
        n.block_date,
        n.nextgen_ledgers_closed,
        l.legacy_ledgers_closed,
        abs(n.nextgen_ledgers_closed - l.legacy_ledgers_closed) as abs_diff
    from nextgen n
    inner join legacy l using (block_date)
)

select *
from joined
where abs_diff > 1
