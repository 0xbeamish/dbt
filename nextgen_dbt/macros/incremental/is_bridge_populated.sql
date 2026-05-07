{% macro is_bridge_populated(bridge_table_name) %}
    {#-
        Probe a session-scoped detection bridge table for whether it has rows.

        Drop-in primitive for any consumer of the `run_*_detection` macro family
        that needs to gate a source-CTE OR-clause on bridge state. The OR-clause
        emission must be gated because Snowflake cannot constant-fold a subquery
        against a session temp table, so an unconditional `OR col IN (SELECT ...)`
        defeats partition pruning even when the bridge is empty (PR #4308 root
        cause — ~9 TB scanned vs ~50 GB).

        Returns:
        - `false` during parse / non-execute (no bridge to read; no SQL emission
          benefit from probing).
        - `true` during execute when COUNT(*) > 0.
        - `false` during execute when COUNT(*) explicitly returns 0.
        - `true` during execute when the count probe FAILS (run_query returned
          None or unexpected shape) — fail-safe to preserve the OR-clause in the
          consumer source-CTE.

        Why fail-safe to true on probe failure (closes #4363):

        DELETE-side `incremental_predicates` is parse-time-locked and includes the
        bridge subquery unconditionally — so on detection-day, DELETE reaches
        historical rows for newly-detected contracts. If the source-CTE OR-clause
        is dropped due to a transient probe failure, INSERT misses those same
        historical rows → DELETE-without-INSERT → silent data loss for newly-
        detected contracts.

        Defaulting to `true` on probe failure trades scan cost (slow run) for
        correctness (no row loss). The original PR #4308 shape defaulted to
        `false`, which had the silent-data-loss exposure.

        Args:
            bridge_table_name: Name of the session-scoped temp table populated
                by a `run_*_detection` macro. Examples:
                - `_sc_tt_detected_contracts` (solana_stablecoin_token_transfers)
                - `_sc_ab_detected_contracts` (solana_stablecoin_address_balances)

        Returns:
            Boolean.

        Cross-refs:
        - PR #4308 — original gate pattern (this macro extracts the inlined Jinja).
        - Issue #4358 — extraction request.
        - Issue #4363 — default-invert request.
        - Sibling DELETE-side macro: `build_svm_stablecoin_pred_filter` — emits
          the unconditional bridge subquery for `incremental_predicates`. The
          source-CTE gate (this macro) and the DELETE-side predicate together
          maintain the contract-list agreement on detection-day vs steady-state.
    -#}

    {%- if not execute -%}
        {%- do return(false) -%}
    {%- endif -%}

    {%- set count_query -%}
        SELECT COUNT(*) AS n FROM {{ bridge_table_name }}
    {%- endset -%}

    {%- set count_result = run_query(count_query) -%}

    {#- Confirmed-empty branch: probe succeeded AND value is 0 → drop the OR-clause. -#}
    {%- if count_result and (count_result.columns[0].values()[0] | int) == 0 -%}
        {%- do return(false) -%}
    {%- endif -%}

    {#- All other branches (probe succeeded with value > 0; probe returned None /
        unexpected shape): preserve the OR-clause. Fail-safe to correctness. -#}
    {%- do return(true) -%}

{% endmacro %}
