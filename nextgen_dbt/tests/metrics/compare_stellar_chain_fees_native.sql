{{ config(
    tags=['legacy_comparison', 'metrics_parity', 'stellar', 'chain_rollup'],
    enabled=var('run_stellar_legacy_parity', false),
    snowflake_warehouse='NEXTGEN_TESTING_MEDIUM',
    severity='warn'
) }}

{#
    Stellar chain-rollup parity — native fees (XLM stroops semantics).

    Compares nextgen agg_daily_stellar_chain_metrics.fees_native against
    legacy STELLAR.CORE.EZ_METRICS.fees_native.

    Nextgen computes SUM(fee_charged + COALESCE(resource_fee, 0)) over
    fact_stellar_transactions — classic txns contribute fee_charged only;
    Soroban txns contribute fee_charged (inclusion) + resource_fee
    (execution). Legacy uses the same Stellar fee semantics from
    ez_stellar_metrics's upstream PROD_LANDING source.

    Threshold: 0.5% relative drift. Tighter than DAU because fees are pure
    sum-aggregations with no DISTINCT semantics — drift sources are
    partition-boundary rows and possibly Soroban resource_fee
    null-handling.

    fees_usd parity intentionally not in this test. Nextgen cube emits
    only fees_native (XLM coingecko join deferred to slice 6 consumer
    layer); legacy emits fees * price inline. Comparing fees_usd would
    test the coingecko join, not the chain-rollup itself.

    Gate + severity: same as compare_stellar_chain_dau.
#}

with nextgen as (
    select block_date, fees_native as nextgen_fees_native
    from {{ ref('agg_daily_chain_metrics') }}
    where block_date >= dateadd('day', -30, current_date)
      and chain = 'stellar'
),

legacy as (
    select date as block_date, fees_native as legacy_fees_native
    from {{ source('LEGACY_STELLAR_CORE', 'ez_metrics') }}
    where date >= dateadd('day', -30, current_date)
),

joined as (
    select
        n.block_date,
        n.nextgen_fees_native,
        l.legacy_fees_native,
        abs(n.nextgen_fees_native - l.legacy_fees_native) as abs_diff,
        case
            when l.legacy_fees_native = 0 then null
            else abs(n.nextgen_fees_native - l.legacy_fees_native) / l.legacy_fees_native::float
        end as relative_drift
    from nextgen n
    inner join legacy l using (block_date)
)

select *
from joined
where relative_drift > 0.005
