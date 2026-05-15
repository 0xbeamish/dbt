{#
    Supply Chain Ranges Bridge — parse-time-invoked macro for the supply-cube family.

    Creates a session temp table `_supply_chain_ranges` carrying (chain, min_dt, max_dt)
    per chain over the stablecoin universe in `vw_evm_address_balances_enriched`. The
    supply cubes' `build_supply_date_spine` macro CROSS JOINs against this bridge to
    emit a per-chain-anchored date spine — each chain's spine starts at its earliest
    activity date and ends at the latest, replacing the previous hardcoded 2017-01-01
    floor and avoiding the None-leak failure mode that surfaced at Phase 1 ops on
    2026-05-14 (see commit message + PR body for full context).

    Architecture per Chris D2 lock tg 3805+3806: forward-fill date-axis bounds are
    derived per-chain from the upstream-anchored data, not from a hardcoded global
    floor. Each chain rolls out independently as its data lands; spine emits no
    out-of-range rows for chains that haven't started yet.

    INVOCATION PATTERN — parse-time Jinja block (mirrors create_stablecoin_detection_bridge):

      Call from a `{% if needs_model_build() %}` block at the TOP of the model SQL,
      BEFORE the `config()` block. Uses run_query() to execute the CREATE TABLE at
      Phase 1b (Jinja rendering against Snowflake), so the temp table exists when
      the model's main SELECT runs.

      Pre-hook is NOT used because `{{ ref(...) }}` inside pre-hook strings is rendered
      with the model's own relation context (resolves to the calling model, not the
      target ref) — see Samir's investigation in the Phase 1 hotfix PR body. Top-of-file
      Jinja blocks resolve ref() correctly because they run in parse-time context.

    EMPTY-TABLE-ALWAYS DISCIPLINE (mirrors create_stablecoin_detection_bridge):
    The CREATE OR REPLACE always materializes the table — if there are no stablecoin
    rows in the enriched view (very-early-rollout state or future asset-class
    rename), the table is empty rather than missing. Downstream CROSS JOIN against
    empty bridge yields empty spine → 0-row cube run, which is the right
    safe-degrade behavior.

    only_run_chains scope:
    The bridge is restricted to chains in `only_run_chains` (if set) so the spine
    only multiplexes across the run's target surface. Mirrors the chain-scope
    conventions already in use across the metrics-mart cubes (per
    nextgen_dbt/CLAUDE.md "Chain-Scope Conventions").

    Usage (top of model SQL, before config()):

        {% if needs_model_build() %}
          {{ create_supply_chain_ranges_bridge('_supply_chain_ranges') }}
        {% endif %}

        {{ config(...) }}

        with enriched_intervals as (...),
             date_spine as ({{ build_supply_date_spine(...) }}),
             stablecoin_balances as (
                 ... inner join enriched_intervals ei
                     on ds.chain = ei.chain
                    and ds.snapshot_date >= ei.valid_from
                    and ds.snapshot_date <  ei.valid_to_exclusive
             ),
             ...

    Performance:
    The CTAS reads a clustered-view aggregate of (chain, MIN/MAX block_date) —
    metadata-cheap on Snowflake (~seconds even on the full table). Cost-side
    review (Slydell Round 3) expects negligible incremental cost vs the previous
    spine generation.
#}

{% macro create_supply_chain_ranges_bridge(table_name='_supply_chain_ranges') %}
    {#- only_run_chains scope: restrict the bridge to chains in the run's target
        surface. Mirrors the bridge-restriction pattern in create_stablecoin_detection_bridge
        (chains feeding the detection bridge are scoped the same way). -#}
    {%- set only_run_chains = var('only_run_chains', []) -%}
    {%- set chain_filter = "" -%}
    {%- if only_run_chains | length > 0 -%}
        {%- set chain_filter = " AND " ~ build_chain_in_clause(only_run_chains) -%}
    {%- endif -%}
    {%- set bridge_query -%}
        CREATE OR REPLACE TEMPORARY TABLE {{ table_name }} AS
        SELECT
            chain,
            MIN(block_date) AS min_dt,
            MAX(block_date) AS max_dt
        FROM {{ ref('vw_evm_address_balances_enriched') }}
        WHERE token_asset_class = 'stablecoin'{{ chain_filter }}
        GROUP BY chain
    {%- endset -%}
    {%- do run_query(bridge_query) -%}
{% endmacro %}
