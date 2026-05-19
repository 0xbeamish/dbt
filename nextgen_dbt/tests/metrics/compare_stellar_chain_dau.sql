{{ config(
    tags=['legacy_comparison', 'metrics_parity', 'stellar', 'chain_rollup'],
    enabled=var('run_stellar_legacy_parity', false),
    snowflake_warehouse='NEXTGEN_TESTING_MEDIUM',
    severity='warn'
) }}

{#
    Stellar chain-rollup parity — DAU.

    Compares nextgen agg_daily_stellar_chain_metrics.dau against legacy
    STELLAR.CORE.EZ_METRICS.chain_dau for matching block_dates.

    Gate: var('run_stellar_legacy_parity', false). Flip to true after both
    sides have prod-populated data for the test window (slice 4 federation
    landed + slice 5 cubes materialized). Severity=warn so drift surfaces
    but doesn't block CI — slice 7 sunset gate is "14 consecutive days of
    green parity", which is monitored separately.

    Threshold: 0.5% relative drift. DAU counts can diverge legitimately at
    the partition boundary (legacy COUNT(DISTINCT from_address) windows are
    BQ-side; nextgen is SF-side over federated facts) — the 0.5% tolerance
    absorbs single-row boundary effects on 100k+ DAU days.

    Lookback: 30 days. Returning rows = parity violations.
#}

with nextgen as (
    select block_date, dau as nextgen_dau
    from {{ ref('agg_daily_chain_metrics') }}
    where block_date >= dateadd('day', -30, current_date)
      and chain = 'stellar'
),

legacy as (
    {# G2 (reviewer): pick ONE canonical legacy column instead of
       coalesce(dau, chain_dau). ez_stellar_metrics emits `dau` as the
       direct chain-DAU contract (legacy/projects/stellar/core/ez_stellar_metrics.sql
       line 76); `chain_dau` is the aliased duplicate. Read `dau` directly. #}
    select
        date as block_date,
        coalesce(dau, 0) as legacy_dau
    from {{ source('LEGACY_STELLAR_CORE', 'ez_metrics') }}
    where date >= dateadd('day', -30, current_date)
),

joined as (
    select
        n.block_date,
        n.nextgen_dau,
        l.legacy_dau,
        abs(n.nextgen_dau - l.legacy_dau) as abs_diff,
        case
            when l.legacy_dau = 0 then null
            else abs(n.nextgen_dau - l.legacy_dau) / l.legacy_dau::float
        end as relative_drift
    from nextgen n
    inner join legacy l using (block_date)
)

select *
from joined
where relative_drift > 0.005
