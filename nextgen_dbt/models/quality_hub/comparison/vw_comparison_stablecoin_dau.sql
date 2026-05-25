{{ config(
    alias="vw_comparison_stablecoin_dau",
    materialized="view"
) }}

{#
    Phase 1.5 comparison view — stablecoin DAU (distinct senders) per
    (block_date, chain, contract_address). Long-form: one row per source.

    Source dispatch (dbt#4469 three-way contract):
      - legacy:           fact_ethereum_stablecoin_metrics_all (per-(address, contract,
                          date); COUNT(DISTINCT from_address) per contract-day mirrors
                          parity_index legacy DAU query).
      - nextgen_scrubbed: agg_daily_evm_transfer_metrics_chain_contract_address_transfer_type cube, COUNT(DISTINCT
                          from_address) filtered to labeled_transfer_type NOT IN
                          ('mint','burn') — mirrors the legacy `_all` arm DAU (which
                          drops mint/burn transitively via upstream volume-zeroing).
      - nextgen_raw:      same cube, COUNT(DISTINCT from_address) with no filters.

    Cube grain (per Samir's forward-fill audit §3): the cube is materialized at
    (block_date, chain, contract_address, from_address, labeled_transfer_type). The
    from_address dimension is what lets COUNT(DISTINCT) collapse correctly across
    transfer-types — a sender that appears under both `transfer` and `mint` on the
    same day contributes 1 to DAU, not 2. The non-additivity of COUNT(DISTINCT) is
    handled inside the GROUP BY, not by pre-aggregation.

    Historical (#4515 / #4516): the parity arm here and the parity cube previously
    consumed `apply_legacy_methodology_filters`, which applied the strict p2p filter
    chain (self-transfer + intra-CEX/MM exclusion) universally — dropping rows that
    legacy `_all` keeps and producing material drift on high-volume contracts. The
    fix split that macro into per-branch siblings: `legacy_all_filter` (this view +
    DAU's all-semantic) and `legacy_p2p_filter` (for `_p2p`-semantic consumers).

    Methodology — DAU aggregation does NOT exclude mint/burn senders here. Reason:
    legacy fact_ethereum_stablecoin_metrics_all has no labeled_transfer_type column,
    so its COUNT(DISTINCT from_address) is taken across all transfer rows including
    mint/burn. Parity requires apples-to-apples; nextgen mirrors legacy's universe.
    (Per parity_index NOTE on stablecoin_dau metric.)

    Status semantics + parity_status — see vw_comparison_stablecoin_transfer_volume_all.
    parity_status is parity_warn (ratified comparison band).

    Cross-ref: Lens V1 §3.2, master plan §1 + §3 + §8 lock #3, metrics_parity_index.yml @
        stablecoin_dau (parity_warn), `legacy_all_filter` macro (post-#4516 per-branch sibling).
#}

{%- set warn_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_dau', 'warn_relative') %}
{%- set fail_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_dau', 'fail_relative') %}
{%- set absolute_floor  = read_validation_threshold('comparison', 'metrics.stablecoin_dau', 'absolute_floor') %}
{%- set direction       = read_validation_threshold('comparison', 'metrics.stablecoin_dau', 'direction') %}
{%- set parity_status   = read_validation_threshold('comparison', 'metrics.stablecoin_dau', 'parity_status') %}

{# DAU is per-(date, contract). The address-grain cube
   agg_daily_evm_transfer_metrics_chain_contract_address_transfer_type carries from_address in its grain, so
   COUNT(DISTINCT from_address) at (block_date, contract_address) collapses
   correctly across labeled_transfer_type — the cube is the canonical materialized
   source. Re-pointing here aligns with the cube-as-source-of-truth pattern (#4559)
   and replaces a prior inline labeled-view re-derivation that did not fit the
   comparison cube's run budget. #}
with stablecoin_universe as (
    {{ get_stablecoin_contracts('ethereum') }}
),

legacy as (
    select
        date::date                          as block_date,
        'ethereum'                          as chain,
        lower(contract_address)             as contract_address,
        count(distinct from_address)::float as value
    from {{ source('LEGACY_PROD', 'fact_ethereum_stablecoin_metrics_all') }}
    where date >= dateadd('day', -90, current_date)
      and lower(contract_address) in (select contract_address from stablecoin_universe)
    group by 1, 2, 3
),

nextgen_scrubbed as (
    -- Legacy `_all` arm DAU semantic — STRICT-A: count distinct senders excluding
    -- mint/burn rows entirely. Mirrors legacy fact_<chain>_stablecoin_metrics_all
    -- DAU (which drops mint/burn transitively via upstream volume-zeroing).
    --
    -- The COALESCE(transfer_volume_usd, transfer_volume_native) > 0 filter mirrors
    -- the `legacy_all_filter` macro's defensive shape — kept for filter-shape
    -- symmetry with the prior labeled-view derivation this CTE replaced. See the
    -- re-point PR body for the byte-equivalence verification against the prior
    -- labeled-view shape across three sampled contracts.
    select
        am.block_date,
        am.chain,
        lower(am.contract_address)          as contract_address,
        count(distinct case when coalesce(am.transfer_volume_usd, am.transfer_volume_native) > 0
                             and am.labeled_transfer_type not in ('mint','burn')
                            then am.from_address end)::float as value
    from {{ ref('agg_daily_evm_transfer_metrics_chain_contract_address_transfer_type') }} am
    where am.chain = 'ethereum'
      and am.block_date >= dateadd('day', -90, current_date)
      and lower(am.contract_address) in (select contract_address from stablecoin_universe)
    group by 1, 2, 3
),

nextgen_raw as (
    -- Raw flow: every from_address that appeared on a stablecoin transfer at any
    -- labeled_transfer_type. No filters.
    select
        am.block_date,
        am.chain,
        lower(am.contract_address)          as contract_address,
        count(distinct am.from_address)::float as value
    from {{ ref('agg_daily_evm_transfer_metrics_chain_contract_address_transfer_type') }} am
    where am.chain = 'ethereum'
      and am.block_date >= dateadd('day', -90, current_date)
      and lower(am.contract_address) in (select contract_address from stablecoin_universe)
    group by 1, 2, 3
),

keys as (
    select block_date, chain, contract_address from legacy
    union
    select block_date, chain, contract_address from nextgen_scrubbed
    union
    select block_date, chain, contract_address from nextgen_raw
),

paired as (
    select
        k.block_date,
        k.chain,
        k.contract_address,
        l.value  as legacy_value,
        ns.value as nextgen_scrubbed_value,
        nr.value as nextgen_raw_value
    from keys k
    left join legacy l
        on  k.block_date       = l.block_date
        and k.chain            = l.chain
        and k.contract_address = l.contract_address
    left join nextgen_scrubbed ns
        on  k.block_date       = ns.block_date
        and k.chain            = ns.chain
        and k.contract_address = ns.contract_address
    left join nextgen_raw nr
        on  k.block_date       = nr.block_date
        and k.chain            = nr.chain
        and k.contract_address = nr.contract_address
)

select
    block_date,
    chain,
    contract_address,
    'stablecoin_dau'::varchar       as metric,
    'legacy'::varchar               as source,
    legacy_value                    as value,
    {{ warn_relative }}::float      as tolerance_relative,
    {{ absolute_floor }}::float     as tolerance_absolute,
    0::float                        as abs_diff_vs_lg,
    0::float                        as rel_diff_vs_lg,
    '{{ direction }}'::varchar      as direction,
    case when legacy_value is null then 'unavailable' else 'pass' end::varchar as status,
    '{{ parity_status }}'::varchar  as parity_status
from paired

union all

select
    block_date,
    chain,
    contract_address,
    'stablecoin_dau'::varchar       as metric,
    'nextgen_scrubbed'::varchar     as source,
    nextgen_scrubbed_value          as value,
    {{ warn_relative }}::float      as tolerance_relative,
    {{ absolute_floor }}::float     as tolerance_absolute,
    abs(nextgen_scrubbed_value - legacy_value)::float as abs_diff_vs_lg,
    (abs(nextgen_scrubbed_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(nextgen_scrubbed_value)), 0)
    )::float                         as rel_diff_vs_lg,
    '{{ direction }}'::varchar      as direction,
    case
        when legacy_value is null and nextgen_scrubbed_value is null then 'unavailable'
        when legacy_value is null then 'legacy_missing'
        when nextgen_scrubbed_value is null then 'parity_missing'
        when abs(nextgen_scrubbed_value - legacy_value) < {{ absolute_floor }} then 'pass'
        when abs(nextgen_scrubbed_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(nextgen_scrubbed_value)), 0)
             >= {{ fail_relative }} then 'fail'
        when abs(nextgen_scrubbed_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(nextgen_scrubbed_value)), 0)
             >= {{ warn_relative }} then 'warn'
        else 'pass'
    end::varchar                    as status,
    '{{ parity_status }}'::varchar  as parity_status
from paired

union all

select
    block_date,
    chain,
    contract_address,
    'stablecoin_dau'::varchar       as metric,
    'nextgen_raw'::varchar          as source,
    nextgen_raw_value               as value,
    {{ warn_relative }}::float      as tolerance_relative,
    {{ absolute_floor }}::float     as tolerance_absolute,
    abs(nextgen_raw_value - legacy_value)::float as abs_diff_vs_lg,
    (abs(nextgen_raw_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(nextgen_raw_value)), 0)
    )::float                         as rel_diff_vs_lg,
    '{{ direction }}'::varchar      as direction,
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
    end::varchar                    as status,
    '{{ parity_status }}'::varchar  as parity_status
from paired
