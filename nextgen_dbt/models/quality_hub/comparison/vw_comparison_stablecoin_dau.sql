{{ config(
    alias="vw_comparison_stablecoin_dau",
    materialized="view"
) }}

{#
    Phase 1.5 comparison view — stablecoin DAU (distinct senders) per
    (block_date, chain, contract_address). Long-form: one row per source.

    Source dispatch (dbt#4469 three-way contract):
      - legacy:  fact_ethereum_stablecoin_metrics_all
                 (per-(address, contract, date); COUNT(DISTINCT from_address) per
                  contract-day mirrors parity_index legacy DAU query)
      - parity:  vw_evm_token_transfers_labeled filtered through `legacy_all_filter`
                 macro before COUNT(DISTINCT), mirroring the parity cube's legacy-
                 methodology path. Cube can't serve distinct counts due to non-
                 additivity of COUNT(DISTINCT) across labeled_transfer_type rows, so
                 the macro emits `stablecoin_transfers_clean` directly into this view's
                 CTE chain. Same per-branch macro feeds the parity cube + this view —
                 byte-identical compiled SQL for the Phase 1+2 filter chain.
      - nextgen: vw_evm_token_transfers_labeled raw new-flow path, no legacy-methodology
                 macro. Intentional methodology differences live here.

    Pre-2026-05-13 (#4515): both the parity arm here and the parity cube consumed
    `apply_legacy_methodology_filters` which applied the strict p2p filter chain
    (self-transfer + intra-CEX/MM exclusion) universally. That dropped rows legacy
    `_all` keeps, producing -12.8% drift on USDC, -14% on USDT. Fix in #4516: per-
    branch macro family — `legacy_all_filter` (this view + DAU's all-semantic) and
    `legacy_p2p_filter` (for `_p2p`-semantic consumers).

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

{# DAU is per-(date, contract) — chain-grain wide cube collapses contract_address, so
   we re-derive DAU from the labeled view directly with inline filters.
   - nextgen_scrubbed: legacy `_all` arm filter set (COALESCE-to-1 + amount > 0 via
     CASE) — replaces the retired parity cube path.
   - nextgen_all: raw labeled view, no filters (matches the prior `nextgen` arm shape). #}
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
    -- DAU (which drops mint/burn transitively via upstream volume-zeroing). The
    -- mint/burn carve-out matches the chain-grain transfer-volume_scrubbed shape.
    select
        ttl.block_date,
        ttl.chain,
        lower(ttl.contract_address)         as contract_address,
        count(distinct case when coalesce(ttl.amount_usd, ttl.amount_native) > 0
                             and ttl.labeled_transfer_type not in ('mint','burn')
                            then ttl.from_address end)::float as value
    from {{ ref('vw_evm_token_transfers_labeled') }} ttl
    where ttl.chain = 'ethereum'
      and ttl.token_asset_class = 'stablecoin'
      and ttl.block_date >= dateadd('day', -90, current_date)
      and lower(ttl.contract_address) in (select contract_address from stablecoin_universe)
    group by 1, 2, 3
),

nextgen_all as (
    -- Raw flow: every from_address that appeared on a stablecoin transfer.
    select
        ttl.block_date,
        ttl.chain,
        lower(ttl.contract_address)         as contract_address,
        count(distinct ttl.from_address)::float as value
    from {{ ref('vw_evm_token_transfers_labeled') }} ttl
    where ttl.chain = 'ethereum'
      and ttl.token_asset_class = 'stablecoin'
      and ttl.block_date >= dateadd('day', -90, current_date)
      and lower(ttl.contract_address) in (select contract_address from stablecoin_universe)
    group by 1, 2, 3
),

keys as (
    select block_date, chain, contract_address from legacy
    union
    select block_date, chain, contract_address from nextgen_scrubbed
    union
    select block_date, chain, contract_address from nextgen_all
),

paired as (
    select
        k.block_date,
        k.chain,
        k.contract_address,
        l.value  as legacy_value,
        ns.value as nextgen_scrubbed_value,
        na.value as nextgen_raw_value
    from keys k
    left join legacy l
        on  k.block_date       = l.block_date
        and k.chain            = l.chain
        and k.contract_address = l.contract_address
    left join nextgen_scrubbed ns
        on  k.block_date       = ns.block_date
        and k.chain            = ns.chain
        and k.contract_address = ns.contract_address
    left join nextgen_all na
        on  k.block_date       = na.block_date
        and k.chain            = na.chain
        and k.contract_address = na.contract_address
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
    case when legacy_value is null then 'info' else 'pass' end::varchar as status,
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
        when legacy_value is null or nextgen_scrubbed_value is null then 'info'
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
        when legacy_value is null or nextgen_raw_value is null then 'info'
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
