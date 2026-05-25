{{ config(
    alias="vw_comparison_stablecoin_supply",
    materialized="view"
) }}

{#
    Phase 1.5 comparison view — stablecoin supply per (block_date, chain, contract_address).
    THREE-WAY: legacy + nextgen + external. Long-form: one row per source.

    THIN — quality_hub principle #1 (compare-only, no re-derivation): per Chris tg 3631 audit,
    each source CTE SELECTs from the upstream metrics-mart cube (or LEGACY_PROD / coingecko
    source for the non-nextgen arms). No SUM/COUNT against the labeled view here. The
    re-derivation that lived in the nextgen CTE pre-thinning has been folded into
    `agg_daily_evm_supply_metrics_chain_contract` (Akhil's Phase 2.2 supply cube, post-ART-7631).

    Source dispatch (post wide-cube cutover + post component-enumeration cutover; supply
    has external arm — see Lens V1 §3.3):
      - legacy:           agg_daily_stablecoin_breakdown_with_labels_silver
                          (per-(address, contract, chain, date); SUMmed per contract-day at
                          the source layer — legacy is per-address grain so this rollup is
                          consistent with how legacy publishes "stablecoin_supply" — and
                          already excludes reserves via the stablecoin_metrics_automatic_labels
                          macro, so its value IS circulating-style)
      - nextgen_raw:      agg_daily_evm_supply_metrics_chain_contract.total_supply_usd
                          (full universe — every holder counted, no component exclusions)
      - nextgen_scrubbed: same cube — view-derived circulating_supply via the
                          `circulating_residual` macro (`total - bridged - treasury -
                          premint - peg_stability - wrap_mint`); replaces the prior
                          parity-cube arm
      - external:         vw_coingecko_daily_token_observations_by_chain
                          (peg value = price_usd × circulating_supply at (date, chain, contract))

    Status semantics for source='external' rows: rel_diff_vs_lg comparison vs legacy treats
    legacy as the canonical reference, matching the legacy_vs_raw and external_vs_legacy axes; the cube
    layer pivots and computes the (raw, external) pair as well per Lens V1 §3.2.

    parity_status mirrors metrics_parity_index.yml — pending_phase_2 here; UX renders
    the unratified badge.

    Cross-ref: Lens V1 §3.2 + §4.3 (3-way trace), master plan §1, metrics_parity_index.yml @
        stablecoin_supply (pending_phase_2). Chris tg 3631 audit + Lumbergh tg 3632 violation
        triage + Chris tg 3633 ratify (audit) + tg 3635 (parallel PR).
#}

{%- set warn_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_supply', 'warn_relative') %}
{%- set fail_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_supply', 'fail_relative') %}
{%- set absolute_floor  = read_validation_threshold('comparison', 'metrics.stablecoin_supply', 'absolute_floor') %}
{%- set direction       = read_validation_threshold('comparison', 'metrics.stablecoin_supply', 'direction') %}
{%- set parity_status   = read_validation_threshold('comparison', 'metrics.stablecoin_supply', 'parity_status') %}

with stablecoin_universe as (
    {{ get_stablecoin_contracts('ethereum') }}
),

legacy as (
    select
        date::date                       as block_date,
        'ethereum'                       as chain,
        lower(contract_address)          as contract_address,
        sum(stablecoin_supply)::float    as value
    from {{ source('LEGACY_PROD', 'agg_daily_stablecoin_breakdown_with_labels_silver') }}
    where date >= dateadd('day', -90, current_date)
      and chain = 'ethereum'
      and lower(contract_address) in (select contract_address from stablecoin_universe)
    group by 1, 2, 3
),

nextgen_raw as (
    -- nextgen_raw arm: total_supply_usd (post-2026-05-20: rename of supply_usd_raw).
    -- Full universe — every holder counted, no component exclusions.
    select
        block_date,
        chain,
        lower(contract_address)         as contract_address,
        total_supply_usd::float         as value
    from {{ ref('agg_daily_evm_supply_metrics_chain_contract') }}
    where chain = 'ethereum'
      and block_date >= dateadd('day', -90, current_date)
      and lower(contract_address) in (select contract_address from stablecoin_universe)
),

nextgen_scrubbed as (
    -- nextgen_scrubbed arm: view-derived circulating_supply, the legacy-parity-comparison arm.
    -- Post-2026-05-20 component-enumeration redesign: replaces the prior supply_usd_scrubbed
    -- (Fork C5 umbrella) with explicit subtraction of the 4 named components from total. The
    -- two-filter classification (contract_type + relationship_type) at the cube layer makes the
    -- excluded-from-circulating set explicit (bridged + treasury + premint + peg_stability),
    -- and the residual IS the circulating supply. See
    -- documentation/decisions/2026-05-20-supply-holders-component-enumeration.md.
    select
        block_date,
        chain,
        lower(contract_address)              as contract_address,
        {{ circulating_residual('supply_usd') }}::float as value
    from {{ ref('agg_daily_evm_supply_metrics_chain_contract') }}
    where chain = 'ethereum'
      and block_date >= dateadd('day', -90, current_date)
      and lower(contract_address) in (select contract_address from stablecoin_universe)
),

external_cg as (
    select
        cg.price_date                                       as block_date,
        cg.chain                                            as chain,
        lower(cg.contract_address)                          as contract_address,
        (cg.price_usd * cg.circulating_supply)::float       as value
    from {{ ref('vw_coingecko_daily_token_observations_by_chain') }} cg
    inner join stablecoin_universe u
        on lower(cg.contract_address) = u.contract_address
    where cg.chain = 'ethereum'
      and cg.price_date >= dateadd('day', -90, current_date)
      and cg.circulating_supply is not null
),

paired as (
    select
        coalesce(l.block_date, na.block_date, ns.block_date, e.block_date)                            as block_date,
        coalesce(l.chain, na.chain, ns.chain, e.chain)                                                as chain,
        coalesce(l.contract_address, na.contract_address, ns.contract_address, e.contract_address)    as contract_address,
        l.value  as legacy_value,
        na.value as nextgen_raw_value,
        ns.value as nextgen_scrubbed_value,
        e.value  as external_value
    from legacy l
    full outer join nextgen_raw na
        on  l.block_date       = na.block_date
        and l.chain            = na.chain
        and l.contract_address = na.contract_address
    full outer join nextgen_scrubbed ns
        on  coalesce(l.block_date, na.block_date)             = ns.block_date
        and coalesce(l.chain, na.chain)                       = ns.chain
        and coalesce(l.contract_address, na.contract_address) = ns.contract_address
    full outer join external_cg e
        on  coalesce(l.block_date, na.block_date, ns.block_date)             = e.block_date
        and coalesce(l.chain, na.chain, ns.chain)                            = e.chain
        and coalesce(l.contract_address, na.contract_address, ns.contract_address) = e.contract_address
)

select
    block_date,
    chain,
    contract_address,
    'stablecoin_supply'::varchar    as metric,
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
    'stablecoin_supply'::varchar    as metric,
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

union all

select
    block_date,
    chain,
    contract_address,
    'stablecoin_supply'::varchar    as metric,
    'nextgen_scrubbed'::varchar     as source,
    nextgen_scrubbed_value          as value,
    {{ warn_relative }}::float      as tolerance_relative,
    {{ absolute_floor }}::float     as tolerance_absolute,
    -- Primary migration-validation axis: nextgen_scrubbed (legacy methodology mirror)
    -- vs legacy `_all`. Replaces the prior `parity` arm — same shape, sourced from the
    -- wide cube's `_scrubbed` column instead of a separate parity cube.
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
    'stablecoin_supply'::varchar    as metric,
    'external'::varchar             as source,
    external_value                  as value,
    {{ warn_relative }}::float      as tolerance_relative,
    {{ absolute_floor }}::float     as tolerance_absolute,
    -- NULL semantics: arithmetic propagates NULL through abs() / `-` (JY trace).
    abs(external_value - legacy_value)::float as abs_diff_vs_lg,
    (abs(external_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(external_value)), 0)
    )::float                         as rel_diff_vs_lg,
    '{{ direction }}'::varchar      as direction,
    case
        when legacy_value is null and external_value is null then 'unavailable'
        when legacy_value is null then 'legacy_missing'
        when external_value is null then 'external_missing'
        when abs(external_value - legacy_value) < {{ absolute_floor }} then 'pass'
        when abs(external_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(external_value)), 0)
             >= {{ fail_relative }} then 'fail'
        when abs(external_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(external_value)), 0)
             >= {{ warn_relative }} then 'warn'
        else 'pass'
    end::varchar                    as status,
    '{{ parity_status }}'::varchar  as parity_status
from paired
