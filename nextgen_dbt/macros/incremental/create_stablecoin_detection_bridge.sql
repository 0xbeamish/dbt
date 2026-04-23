{#
    Stablecoin Detection Bridge: materializes stablecoin contract addresses into a
    session temp table.

    "Contract address" here = the token's on-chain identifier. On Solana this is the
    SPL mint account (Base58). On EVM it is the token contract address (hex). The
    column is named `contract_address` in both cases to align vocabulary across VMs.

    Both CTE and pred filter reference this table via SQL subquery — making it
    the single source of truth for "which stablecoin contracts need historical backfill."

    WHY THIS EXISTS (same rationale as create_detected_events_bridge):
      dbt's config() is a no-op at run time. incremental_predicates are locked
      at parse time when detected_contracts = []. This temp table bridges the gap:
      created at execute time, referenced via SQL subquery at query time.

    COMBINES TWO SOURCES:
      - manual_backfill_contracts: from fully_backfill_contracts var (user-specified)
      - detected_contracts: from execute-time dim detection (auto-discovered)

    Always creates the table (empty if no contracts) so downstream subqueries
    never hit a missing table during incremental runs.

    Usage (in model execute block, after detection):
        {{ create_stablecoin_detection_bridge(
            '_sc_detected_contracts',
            fully_backfill_contracts,
            detected_contracts
        ) }}
#}

{% macro create_stablecoin_detection_bridge(table_name, manual_backfill_contracts, detected_contracts) %}
    {#-
        CASE NORMALIZATION: all contract addresses are lowercased on insert.

        Auto-detected contracts come from gold_protocol_contracts, which is
        already lowercased (tracked in #3873). Manual backfill contracts come
        from the `fully_backfill_contracts` var and may be typed in their
        canonical Base58 (mixed-case) form — common when operators copy-paste
        from block explorers.

        The bronze CTE/pred filters compare `lower(t.mint) IN (bridge)`, so
        the bridge must hold lowercased addresses or canonical-case manual
        backfills would silently skip. Lowercasing here is safe for EVM too
        (hex is case-insensitive) in case this macro is ever reused.
    -#}
    {% set all_contracts = manual_backfill_contracts + (detected_contracts | list) %}
    {% if all_contracts | length > 0 %}
        {% set values_list = [] %}
        {% for addr in all_contracts %}
            {% do values_list.append("('" ~ addr | lower | replace("'", "''") ~ "')") %}
        {% endfor %}
        {% do run_query(
            "CREATE OR REPLACE TEMPORARY TABLE " ~ table_name
            ~ " AS SELECT column1::VARCHAR AS contract_address"
            ~ " FROM VALUES " ~ values_list | join(", ")
        ) %}
    {% else %}
        {% do run_query(
            "CREATE OR REPLACE TEMPORARY TABLE " ~ table_name
            ~ " (contract_address VARCHAR)"
        ) %}
    {% endif %}
{% endmacro %}
