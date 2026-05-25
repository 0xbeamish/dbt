{{ config(
    alias="vw_comparison_stablecoin_fees",
    materialized="view",
    snowflake_warehouse="NEXTGEN_EVM_XL",
    tags=["quality_hub", "comparison"]
) }}

{#
    Migration-validation comparison view — stablecoin fees (chain-grain).

    Source dispatch:
      - legacy:      fact_ethereum_stablecoin_fees.stablecoin_fees (chain-date grain)
      - nextgen_raw: agg_daily_evm_fees_metrics_chain_asset_class.fees_usd (chain-date grain)

    Grain: (block_date, chain) — NO contract_address.

    Gas fees are an attribute of the whole transaction, not of the token contract,
    so the natural grain is (chain, date). The legacy source
    (fact_ethereum_stablecoin_fees) is also at chain-date grain, matching the nextgen
    cube exactly.

    **Standalone — Option C (per Phase 4 precedent tg 6036 + issue #4958).**
    This view is NOT pivoted into agg_comparison_chain_contract_date SSOT.
    The SSOT unique_key is (block_date, chain, contract_address, metric); fees has
    no contract_address column, so SSOT inclusion would require a sentinel value
    (e.g. contract_address='CHAIN_LEVEL') that conflates the contract dimension and
    commits future SSOT pivots to a coupling they'd have to unwind — same rationale
    as Phase 4 (chain×transfer_type). SSOT-design follow-up tracked at issue #4958.

    **No _scrubbed variant.** Gas fees are aggregated at the transaction level across
    all stablecoin transactions. There is no mint/burn carve-out concept applicable
    to gas costs (mint/burn transactions still incur gas), so the _raw / _scrubbed
    flavor distinction that exists for transfer-volume cubes does not apply here.
    nextgen_raw IS the canonical nextgen signal for fees.

    parity_status: pending_phase_2 — mirrors metrics_parity_index.yml stablecoin_fees_usd.
    Comparison metric: stablecoin_fees (fees_usd total, Ethereum only, 90-day trailing).

    Legacy column mapping (from metrics_parity_index.yml parity spec):
      stablecoin_fees → fees_usd    (total USD gas fees on stablecoin txs)
    avg/median fee metrics are tracked in the parity index but omitted from this
    view; add companion views when avg/median parity is actively monitored.

    Lookback: 90-day trailing — consistent with other comparison views.
#}

{%- set warn_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_fees', 'warn_relative') %}
{%- set fail_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_fees', 'fail_relative') %}
{%- set absolute_floor  = read_validation_threshold('comparison', 'metrics.stablecoin_fees', 'absolute_floor') %}
{%- set direction       = read_validation_threshold('comparison', 'metrics.stablecoin_fees', 'direction') %}
{%- set parity_status   = read_validation_threshold('comparison', 'metrics.stablecoin_fees', 'parity_status') %}

with legacy as (
    select
        date::date             as block_date,
        'ethereum'             as chain,
        stablecoin_fees::float as value
    from {{ source('LEGACY_PROD', 'fact_ethereum_stablecoin_fees') }}
    where date >= dateadd('day', -90, current_date)
),

nextgen_raw as (
    select
        block_date,
        chain,
        fees_usd::float        as value
    from {{ ref('agg_daily_evm_fees_metrics_chain_asset_class') }}
    where chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and block_date >= dateadd('day', -90, current_date)
),

keys as (
    select block_date, chain from legacy
    union
    select block_date, chain from nextgen_raw
),

paired as (
    select
        k.block_date,
        k.chain,
        l.value  as legacy_value,
        nr.value as nextgen_raw_value
    from keys k
    left join legacy l
        on  k.block_date = l.block_date
        and k.chain      = l.chain
    left join nextgen_raw nr
        on  k.block_date = nr.block_date
        and k.chain      = nr.chain
)

select
    block_date,
    chain,
    'stablecoin_fees'::varchar  as metric,
    'legacy'::varchar           as source,
    legacy_value                as value,
    {{ warn_relative }}::float  as tolerance_relative,
    {{ absolute_floor }}::float as tolerance_absolute,
    0::float                    as abs_diff_vs_lg,
    0::float                    as rel_diff_vs_lg,
    '{{ direction }}'::varchar  as direction,
    case when legacy_value is null then 'unavailable' else 'pass' end::varchar as status,
    '{{ parity_status }}'::varchar as parity_status
from paired

union all

select
    block_date,
    chain,
    'stablecoin_fees'::varchar  as metric,
    'nextgen_raw'::varchar      as source,
    nextgen_raw_value           as value,
    {{ warn_relative }}::float  as tolerance_relative,
    {{ absolute_floor }}::float as tolerance_absolute,
    abs(nextgen_raw_value - legacy_value)::float as abs_diff_vs_lg,
    (abs(nextgen_raw_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(nextgen_raw_value)), 0)
    )::float                    as rel_diff_vs_lg,
    '{{ direction }}'::varchar  as direction,
    case
        when legacy_value is null and nextgen_raw_value is null then 'unavailable'
        when legacy_value is null then 'legacy_missing'
        when nextgen_raw_value is null then 'parity_missing'
        when abs(nextgen_raw_value - legacy_value) < {{ absolute_floor }} then 'pass'
        when abs(nextgen_raw_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(nextgen_raw_value)), 0)
             >= {{ fail_relative }} then 'fail'
        when abs(nextgen_raw_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(nextgen_raw_value)), 0)
             >= {{ warn_relative }} then 'warn'
        else 'pass'
    end::varchar                as status,
    '{{ parity_status }}'::varchar as parity_status
from paired
