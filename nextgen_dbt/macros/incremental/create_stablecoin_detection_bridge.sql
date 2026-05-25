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
        CASE: addresses are stored as-is (canonical case).

        Auto-detected contracts come from gold_protocol_contracts.contract_address,
        which preserves original case for case-sensitive VMs (SVM/XRPL/TVM/Stellar)
        and lowercases EVM addresses (already lowercase at dim bronze). Manual
        backfill contracts from `fully_backfill_contracts` should be provided in
        canonical case (original Base58 for Solana, lowercase hex for EVM).

        Consumer CTE/pred filters use plain `IN (bridge)` — no lower() on either
        side — so bridge case must match the fact table's contract_address column.
        EVM fact tables store lowercase addresses; EVM dim addresses are lowercase →
        no change. SVM fact tables preserve original Base58 case; SVM dim addresses
        now preserve original case (fixed in bronze_protocol_contracts.sql,
        closes #3873) → bridge must also store original case.
    -#}
    {% set all_contracts = manual_backfill_contracts + (detected_contracts | list) %}
    {% if all_contracts | length > 0 %}
        {% set values_list = [] %}
        {% for addr in all_contracts %}
            {% do values_list.append("('" ~ addr | replace("'", "''") ~ "')") %}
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
