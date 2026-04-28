{% macro build_chain_in_clause(chains, chain_column='chain', table_alias=none) %}
    {#-
        Helper macro: emit `LOWER(<prefix><chain_column>) IN ('chain1', 'chain2', ...)` for
        an inline chain-membership predicate. Used by the metrics-mart cube CTEs to apply
        only_run_chains AND-clause restrictions and fully_backfill_chains OR-clause widening
        consistently with the predicate-side semantic from `build_chain_date_range_pred_filter`.

        Path A discipline (Chris ratify msg 902 — synthesis §B1 / §D1):
          - LOWER() on the column matches the chain-name normalization the labeled views
            already use (Bronze guarantees lowercase chain names; the wrap is defensive).
          - Names are lowercased on emit too, so callers passing 'Ethereum' or 'ETHEREUM' resolve
            consistently.
          - chain_column override supports rare aliased usage (the chain dim in some views
            is named `artemis_chain_id` rather than `chain` — caller specifies).

        IMPORTANT: this macro EMITS a SQL fragment. It does NOT enclose the fragment in
        outer parens — the caller decides composition (AND-wrap for only_run_chains, OR-wrap
        for fully_backfill_chains). Returning unwrapped lets the caller compose with bridge
        OR clauses without precedence traps; see the cube CTEs for the standard composition
        pattern.

        Args:
            chains: list[str] — chain names. Empty list returns an empty string (caller
                                guards with `{% if chains|length > 0 %}` before invoking).
            chain_column: str — column name in the source table holding chain identity.
                                Defaults to 'chain' (matches the labeled views + cube grain).
            table_alias: str | none — optional table alias to prefix (e.g., 'tt' → 'tt.chain').
                                       Defaults to none (bare column reference).

        Returns:
            SQL fragment: `LOWER(<prefix><chain_column>) IN ('chain1', 'chain2', ...)`
            (caller wraps in AND/OR composition as appropriate).

        Examples:
            {{ build_chain_in_clause(['ethereum']) }}
              → LOWER(chain) IN ('ethereum')

            {{ build_chain_in_clause(['Ethereum', 'POLYGON'], chain_column='artemis_chain_id') }}
              → LOWER(artemis_chain_id) IN ('ethereum', 'polygon')

            {{ build_chain_in_clause(['ethereum'], table_alias='tt') }}
              → LOWER(tt.chain) IN ('ethereum')

        Usage in cube CTEs:
            -- only_run_chains as AND-wrap OUTSIDE the bridge OR-group:
            where (
                {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
                {% if is_incremental() -%}
                or contract_address in (select contract_address from _sc_detected_contracts)
                {%- endif %}
                {% if fully_backfill_chains|length > 0 -%}
                or {{ build_chain_in_clause(fully_backfill_chains) }}
                {%- endif %}
            )
              and token_asset_class = 'stablecoin'
              {% if only_run_chains|length > 0 -%}
              and {{ build_chain_in_clause(only_run_chains) }}
              {%- endif %}
    -#}
    {%- if chains is not none and chains|length > 0 -%}
        {%- set prefix = (table_alias ~ ".") if table_alias else "" -%}
        {%- set chain_names = [] -%}
        {%- for chain in chains -%}
            {%- do chain_names.append("'" ~ chain|lower ~ "'") -%}
        {%- endfor -%}
        LOWER({{ prefix }}{{ chain_column }}) IN ({{ chain_names|join(", ") }})
    {%- endif -%}
{% endmacro %}
