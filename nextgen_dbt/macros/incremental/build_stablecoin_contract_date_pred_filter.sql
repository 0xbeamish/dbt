{% macro build_stablecoin_contract_date_pred_filter(
    lookback_days,
    detected_contracts_table,
    fully_backfill_chains=[],
    only_run_chains=[],
    start_date=none,
    end_date=none,
    date_column='block_date',
    target_has_chain_column=true
) %}
    {#-
        Metrics-mart Phase 1.4 — asset_class reclassification detection bridge pred filter.
        Ratified in documentation/plans/2026-04-22-metrics-mart-v1.md §1.4.

        Extends Phase 1.0's build_chain_date_range_pred_filter with an OR clause on the
        session temp table populated by run_stablecoin_detection() — contracts newly
        classified as stablecoin in gold_protocol_contracts since the last successful run.

        ROLE IN MERGE:
          incremental_predicates append to the MERGE's MATCH clause. Without the bridge OR,
          detected contracts' historical dates (outside the lookback window) cannot MATCH
          target rows — staging row for (chain='ethereum', block_date='2024-01-01',
          contract='0xabc...') would INSERT a duplicate instead of updating the existing row.
          The bridge clause widens the MATCH scope to cover those historical dates.

          Paired with the CTE filter widening (OR lower(contract_address) IN bridge) in the
          consuming model's SELECT — without that, staging doesn't contain historical rows for
          the detected contracts, so there's nothing to merge even with the predicate open.

        BRIDGE TABLE:
          detected_contracts_table references a session temp table created by
          create_stablecoin_detection_bridge() in the model's execute block. Both CTE and
          pred filter reference the same table — single source of truth.
          The subquery is a static SQL string in the manifest (parse-safe); Snowflake
          evaluates it at MERGE time when the temp table exists.

        IMPORTANT: uses return() instead of printing output to avoid recursion in config
        blocks. Same pattern as build_chain_date_range_pred_filter.

        When the delegated base resolves to 1=1 (full-refresh / unbounded), the bridge OR
        would be redundant — returns 1=1 as-is.

        H1 deprecation (2026-04-28): the prior `chains=` parameter was renamed to two
        first-class fleet vars: `fully_backfill_chains` (OR-clause "force-backfill") and
        `only_run_chains` (AND-clause partition-pruning). Forwarded straight through to
        build_chain_date_range_pred_filter. Both already plumbed in NextgenDbtConfig +
        _NEXTGEN_LIST_VAR_FLAGS — no gokustats companion PR required.

        Args:
            lookback_days: Number of days to look back (delegates +1 safety buffer), or
                           none for full-refresh (returns 1=1).
            detected_contracts_table: Name of session temp table with contract_address
                                      column (e.g., '_sc_detected_contracts').
            fully_backfill_chains: List of chain names — OR-clause force-backfill semantics.
            only_run_chains: List of chain names — AND-clause partition-pruning semantics.
            start_date: ISO 'YYYY-MM-DD' lower bound (Mode C).
            end_date: ISO 'YYYY-MM-DD' upper bound (Mode C).
            date_column: Column to filter on (default 'block_date').
            target_has_chain_column: bool — defaults True. Forwarded to
                                      build_chain_date_range_pred_filter. Set to False
                                      on the 2 chainless symbol-grain cubes
                                      (daily_transfer_metrics_symbol[_transfer_type]) whose
                                      grain drops chain at GROUP BY because contract_address
                                      uniquely identifies a token cross-chain. The bridge
                                      contract_address OR-clause is unaffected — it works on
                                      both chain-bearing and chainless grains.

        Returns:
            SQL predicate string with dbt_internal_dest prefix, OR-extended with the
            bridge subquery. Or 1=1 when the base resolves to 1=1.

        Usage:
            {{ config(
                materialized='incremental',
                incremental_predicates=[
                    build_stablecoin_contract_date_pred_filter(
                        lookback_days, '_sc_detected_contracts',
                        fully_backfill_chains=fully_backfill_chains,
                        only_run_chains=only_run_chains,
                        start_date=backfill_start_date,
                        end_date=backfill_end_date
                    )
                ]
            ) }}

        Example Output (Mode A, lookback_days=7, no chain vars):
            ((dbt_internal_dest.block_date >= dateadd(day, -8, sysdate()::date))
             OR dbt_internal_dest.contract_address IN
                (SELECT contract_address FROM _sc_detected_contracts))

        Example Output (Mode C, bounded range + only_run_chains partition prune):
            ((dbt_internal_dest.block_date BETWEEN '2024-01-01' AND '2024-07-01')
             AND LOWER(dbt_internal_dest.chain) IN ('ethereum')
             OR dbt_internal_dest.contract_address IN
                (SELECT contract_address FROM _sc_detected_contracts))

        Mode C chain-scope caveat (Porter N3, PR #3942): SQL precedence parses Mode C's
        bridge OR as ((date_range AND chain_filter) OR bridge), so the bridge OR is NOT
        chain-scoped. Bridge contracts get deleted and re-inserted on ALL chains, not just
        the Mode C chain shard. Re-insert is safe (the CTE filter + labeled view cover all
        chains), but the DELETE scope is wider than an operator expects in a chain-scoped
        Mode C backfill. Rare enough that parenthesizing to force (date_range AND chain_filter)
        AND (date_range OR bridge) would be over-engineering — Mode C + detection-enabled
        runs are an unusual combination. Documented so a future Mode C operator isn't
        surprised by bridge-wide DELETE activity.

        Example Output (full-refresh): 1=1
    -#}

    {%- set base = build_chain_date_range_pred_filter(
        lookback_days,
        fully_backfill_chains=fully_backfill_chains,
        only_run_chains=only_run_chains,
        start_date=start_date,
        end_date=end_date,
        date_column=date_column,
        target_has_chain_column=target_has_chain_column
    ) -%}

    {%- if base == "1=1" -%}
        {#- Full-refresh / unbounded path — 1=1 already matches every target row; the bridge
            OR is redundant. Return 1=1 verbatim to keep the MERGE plan clean. -#}
        {%- do return("1=1") -%}
    {%- else -%}
        {%- set bridge_clause = "dbt_internal_dest.contract_address IN (SELECT contract_address FROM " ~ detected_contracts_table ~ ")" -%}
        {%- do return("(" ~ base ~ " OR " ~ bridge_clause ~ ")") -%}
    {%- endif -%}
{% endmacro %}
