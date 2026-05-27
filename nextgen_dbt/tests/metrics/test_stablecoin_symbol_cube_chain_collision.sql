{{ config(
    severity='error',
    tags=['metrics', 'stablecoin', 'phase1']
) }}

{#
    Collision guard for the CHAINLESS EVM symbol-grain transfer-metric cubes
    (issue #5117). Protects BOTH:
      - agg_daily_evm_transfer_metrics_symbol            grain (block_date, contract_address, token_asset_class)
      - agg_daily_evm_transfer_metrics_symbol_transfer_type   grain (block_date, contract_address, labeled_transfer_type)

    Both cubes omit `chain` from the grain and the `metric_hash`, disambiguating
    chain purely via `contract_address`. That is correct ONLY while every active
    stablecoin contract_address in the cube's output scope is unique across chains.
    If the same contract_address is an active stablecoin on >1 chain in scope, the
    cubes silently collapse those chains into one row: GROUP BY (date, contract)
    sums cross-chain volumes/counts together, MAX(token_symbol) hides the ambiguity,
    and delete+insert on a chain-less metric_hash overwrites one chain's slice with
    another's. There is no per-chain row to recover.

    WHY THIS GUARD IS SCOPED TO THE CUBE'S OUTPUT CHAINS (not the full universe):
    the broader EVM active-stablecoin universe ALREADY contains same-address
    cross-chain deployments — as of 2026-05-26, 16 contract_addresses appear on >1
    EVM chain (e.g. 0x4f60…25ad3 on arbitrum/base/celo/ethereum/optimism/polygon;
    FDUSD 0xc5f0…16409 on bsc+ethereum). They do not corrupt the cubes TODAY only
    because the cubes emit metrics_enabled_chains() = ['ethereum'] — a single chain,
    so no collision can occur in output. A guard scoped to the full universe would
    therefore be a perpetual error with no actionable fix (these are legitimate
    deterministic-deployment stablecoins). Scoping to the cube's actual output set
    makes this test fail at exactly the moment a collision would corrupt real rows.

    BEHAVIOR ACROSS THE metrics_enabled_chains() ROLLOUT (see nextgen_dbt/CLAUDE.md
    "Gate-macro lifecycle"):
      - Phase A (ethereum-only): single chain in scope → 0 collision rows → PASS.
      - Phase B (more chains validated + appended): PASS unless a newly-enabled chain
        shares a stablecoin address with an already-enabled chain — then this test
        ERRORs before the corrupted cube data is trusted, forcing the operator to
        either hold the chain back or move to the chain-aware cube design (#5117
        option 2: add chain/artemis_chain_id to the symbol cube grain + metric_hash).
      - Phase C (metrics_enabled_chains() macro removed → all chains): the chain
        filter no longer applies and this test scans the full EVM stablecoin universe,
        ERRORing on the 16 collisions. That is correct: an all-chains chainless symbol
        cube is genuinely broken, so the redesign is a hard prerequisite to shipping it.

    PHASE C COUPLING: this test mirrors the cubes' scope resolution by calling
    metrics_enabled_chains(). When that macro is removed (Phase C), the cubes and this
    test must be updated together — drop the metrics_enabled_chains() fallback here in
    the same PR that removes it from the cubes, leaving the var('only_run_chains', [])
    empty-default → all-chains path (which correctly surfaces the collisions above).

    Scope resolution below is identical to the cubes' gate (runtime var wins, else the
    macro default), so the test's chain set tracks the cubes' output set exactly.
    `fully_backfill_chains` is intentionally NOT consulted: in the cubes it widens the
    date window inside the bridge OR-group but is bounded by the only_run_chains AND-wrap,
    so it never adds chains to the output domain.
#}

{%- set only_run_chains = var('only_run_chains', []) -%}
{%- if only_run_chains | length == 0 -%}
    {%- set only_run_chains = metrics_enabled_chains() -%}
{%- endif -%}

with enabled_stablecoin_universe as (
    select
        chain,
        lower(contract_address) as contract_address
    from {{ ref('gold_protocol_contracts') }}
    where asset_class = 'stablecoin'
      and is_current = true
      and vm_type = 'evm'
      {%- if only_run_chains | length > 0 %}
      and {{ build_chain_in_clause(only_run_chains) }}
      {%- endif %}
),

collisions as (
    select
        contract_address,
        count(distinct chain)                                  as chain_count,
        listagg(distinct chain, ', ') within group (order by chain) as colliding_chains
    from enabled_stablecoin_universe
    group by contract_address
    having count(distinct chain) > 1
)

-- Any row here = a same-address cross-chain stablecoin in the chainless symbol
-- cubes' output scope. The cubes cannot represent it per-chain; redesign with chain
-- in the grain (#5117 option 2) or hold the colliding chain out of metrics scope.
select
    contract_address,
    chain_count,
    colliding_chains
from collisions
order by chain_count desc, contract_address
