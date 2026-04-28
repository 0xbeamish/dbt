{{
    config(
        tags=['legacy_comparison', 'metrics_parity', 'universe_drift'],
        enabled=var('run_legacy_comparison', false),
        snowflake_warehouse='NEXTGEN_EVM_MEDIUM',
        severity='warn'
    )
}}

{#
    Per plan §1.7 step 6 (Bolton SA4): universe-drift diagnostic, additive to the per-chain
    parity suite.

    Compares the nextgen stablecoin contract set (gold_protocol_contracts WHERE
    asset_class='stablecoin' AND is_current=TRUE) against the legacy staging set (contracts
    referenced in fact_<chain>_stablecoin_metrics_all over the lookback window). Reports
    (chain, set_origin, contract_address) for contracts in only one of the two sets.

    Expected state: small symmetric differences — dim lags legacy by ~1 week when a
    stablecoin deprecates; dim leads legacy by ~1 week when a new one lists. Large or
    asymmetric drift signals a universe-alignment problem that the numeric parity tests would
    silently attribute to numeric drift (a contract present in legacy but missing from the
    nextgen universe makes nextgen volumes look 100% off, when the real cause is dim drift).

    Gates the §1.7 cutover (Bolton §5c) — universe drift must be bounded before legacy
    decommission is approved.

    Lookback: 7 days — wider than the per-chain numeric tests (3-day) because dim updates
    propagate on the SCD2 cadence, not the daily-build cadence.
#}

{#- only_run_chains filter (Chris ratify msg 921, dispatch item 1; bounce msg 948 ITEM A
    Bolton): when the var is set, BOTH legacy and nextgen sides scope to the named chains.
    Symmetric scoping is critical — without filtering nextgen_stablecoin_universe below,
    the FULL OUTER JOIN produces ~50-100 false-positive `nextgen_only` rows per non-target
    chain (every stablecoin contract on those chains appears unmatched), drowning the
    intended ETH signal. Same canonical pattern as the per-cube chain-scope vars from
    Path A — see CLAUDE.md §"Chain-Scope Conventions". -#}
{%- set only_run_chains = var('only_run_chains', []) %}

with nextgen_stablecoin_universe as (
    select
        chain,
        lower(contract_address) as contract_address
    from {{ ref('gold_protocol_contracts') }}
    where asset_class = 'stablecoin'
      and is_current = true
      {%- if only_run_chains|length > 0 %}
      and {{ build_chain_in_clause(only_run_chains) }}
      {%- endif %}
),

{#- One UNION ALL per chain that has fact_<chain>_stablecoin_metrics_all in legacy_sources.yml.
    Hard-coded chain list: matches the §1.7 26-chain coverage. New legacy chains appended here
    in lockstep with the per-chain test files.

    only_run_chains scope is applied symmetrically to both nextgen + legacy sides — see
    the comment block at the top of this file. Filter chains are lowercased to match the
    literal-list comparison shape. -#}
{%- set legacy_chains = [
    'arbitrum', 'avalanche', 'base', 'bsc', 'celo', 'ethereum', 'hyperevm', 'kaia',
    'linea', 'monad', 'optimism', 'plasma', 'polygon', 'sei', 'sonic', 'tempo',
    'aptos', 'katana', 'mantle', 'near', 'ripple', 'solana', 'stellar', 'sui', 'ton', 'tron'
] %}
{%- if only_run_chains|length > 0 %}
    {%- set legacy_chains = legacy_chains | select('in', only_run_chains | map('lower') | list) | list %}
{%- endif %}

legacy_stablecoin_universe as (
    {%- if legacy_chains|length == 0 %}
    -- only_run_chains filter resolved to empty intersection with the legacy chain list.
    -- Emit a 0-row sentinel so the CTE shape stays valid; the FULL OUTER JOIN below treats
    -- this as "legacy contributes no rows" and the drift report degenerates to nextgen-only.
    select cast(null as varchar) as chain, cast(null as varchar) as contract_address
    where 1=0
    {%- else %}
    {%- for chain in legacy_chains %}
    select
        '{{ chain }}' as chain,
        lower(contract_address) as contract_address
    from {{ source('LEGACY_PROD', 'fact_' ~ chain ~ '_stablecoin_metrics_all') }}
    where date >= dateadd(day, -7, current_date())
      and date < current_date()
    group by 1, 2
    {%- if not loop.last %}
    union all
    {%- endif %}
    {%- endfor %}
    {%- endif %}
),

drift as (
    select
        coalesce(n.chain, l.chain) as chain,
        coalesce(n.contract_address, l.contract_address) as contract_address,
        case
            when n.contract_address is null then 'legacy_only'
            when l.contract_address is null then 'nextgen_only'
        end as set_origin
    from (select distinct chain, contract_address from nextgen_stablecoin_universe) n
    full outer join (select distinct chain, contract_address from legacy_stablecoin_universe) l
        on n.chain = l.chain
        and n.contract_address = l.contract_address
    where n.contract_address is null or l.contract_address is null
)

select
    chain,
    set_origin,
    contract_address
from drift
order by chain, set_origin, contract_address
