{#
    Run SVM stablecoin detection: watermark lookup + dim-change detection +
    dim-rebuild / 10K-cap safety guards + detection logging + bridge creation.

    Extracted from bronze_solana_token_transfers and bronze_solana_address_balances
    to eliminate ~90 lines of duplicated Jinja per consumer. Mirrors EVM's
    detection macro encapsulation.

    Args:
        consumer_model:     Name used to look up the per-consumer watermark in
                            CORE.REGISTRY.metadata_recency (e.g.,
                            'solana_token_transfers', 'solana_address_balances').
        bridge_table_name:  Session temp table name that bridges detection into
                            the pred filter (e.g., '_sc_tt_detected_contracts').
        log_header:         Label for the detection summary log block (e.g.,
                            'SOLANA TOKEN TRANSFERS').

    Behavior:
        - Gated by var('enable_stablecoin_detection'). When false, detection
          queries are skipped and an empty bridge is created so manual
          backfill via `fully_backfill_contracts` still flows through.
        - Safety guards: skips detection if >50% of stablecoin dim entries
          changed (dim rebuild) or >10K contracts changed (requires manual
          intervention).
        - Always creates the bridge temp table (empty or populated) so pred
          filter subqueries don't fail on missing table.

    Must be called inside an {% if is_incremental() and execute %} block.
#}

{% macro run_svm_stablecoin_detection(consumer_model, bridge_table_name, log_header) %}
    {%- set enable_stablecoin_detection = var('enable_stablecoin_detection', false) -%}
    {%- set fully_backfill_contracts = var('fully_backfill_contracts', []) -%}
    {#- only_run_chains scope (Slydell ITEM B / bounce msg 948): the bridge table feeds
        both the CTE OR-clause AND the DELETE OR-clause. SQL precedence parses the DELETE
        as `((date_range AND chain_filter) OR bridge)` — bridge OR is NOT chain-scoped at
        the predicate layer. Fix at single-source-of-truth here, so every cube consuming
        the bridge gets correct semantics for free; no per-cube edit needed. Mirrors
        core/evm precedent in fact_evm_token_transfers.sql:110-118.

        Uses `build_chain_in_clause` so chain-filter shape matches cube CTE + predicate
        macros (LOWER(chain) wrap + lowercased input values per CLAUDE.md §"Chain-Scope
        Conventions"). Unit-tested via test_build_chain_in_clause.sql. -#}
    {%- set only_run_chains = var('only_run_chains', []) -%}
    {%- set chain_filter = "" -%}
    {%- if only_run_chains | length > 0 -%}
        {%- set chain_filter = " AND " ~ build_chain_in_clause(only_run_chains) -%}
    {%- endif -%}
    {%- set detected_contracts = [] -%}
    {%- set detection_skipped_reason = none -%}
    {%- set detected_count = 0 -%}
    {%- set total_dim_count = 0 -%}
    {%- set synced_through = '1970-01-01' -%}

    {%- if enable_stablecoin_detection -%}
        {%- set recency_relation = adapter.get_relation(
            database='CORE', schema='REGISTRY', identifier='metadata_recency'
        ) -%}

        {%- if recency_relation is not none -%}
            {#- Recency watermark MIN() must be chain-scoped: per-chain rows exist (some at
                1970-01-01 epoch). MIN()ing across all chains during an only_run_chains
                run pulls the epoch from non-target chains and over-detects. -#}
            {%- set recency_query -%}
                SELECT COALESCE(MIN(synced_through_ts), '1970-01-01'::TIMESTAMP_NTZ)
                FROM CORE.REGISTRY.metadata_recency
                WHERE dimension_name = 'stablecoin_contracts'
                  AND consumer_model = '{{ consumer_model }}'
                  {%- if only_run_chains | length > 0 %}
                  AND {{ build_chain_in_clause(only_run_chains) }}
                  {%- endif %}
            {%- endset -%}
            {%- set recency_result = run_query(recency_query) -%}
            {%- if recency_result | length > 0 -%}
                {%- set synced_through = recency_result.columns[0].values()[0] -%}
            {%- endif -%}
        {%- endif -%}

        {%- if synced_through != '1970-01-01' and synced_through | string != '1970-01-01 00:00:00' -%}
            {%- set stablecoin_filter = "asset_class = 'stablecoin' AND is_current = TRUE" -%}
            {%- set detection_check_query -%}
                SELECT
                    COUNT(*) as detected_count,
                    (SELECT COUNT(*) FROM {{ ref('gold_protocol_contracts') }} WHERE {{ stablecoin_filter }}{{ chain_filter }}) as total_dim_count
                FROM {{ ref('gold_protocol_contracts') }}
                WHERE {{ stablecoin_filter }}{{ chain_filter }}
                  AND effective_start_ts > '{{ synced_through }}'::TIMESTAMP_NTZ
            {%- endset -%}
            {%- set check_result = run_query(detection_check_query) -%}
            {%- set detected_count = check_result.columns[0].values()[0] | int -%}
            {%- set total_dim_count = check_result.columns[1].values()[0] | int -%}

            {%- if detected_count == 0 -%}
                {# Nothing to detect #}
            {%- elif total_dim_count > 0 and detected_count > total_dim_count * 0.5 -%}
                {%- set detection_skipped_reason = 'dim_rebuild' -%}
            {%- elif detected_count > 10000 -%}
                {%- set detection_skipped_reason = 'too_many' -%}
            {%- else -%}
                {%- set new_contracts_query -%}
                    SELECT contract_address
                    FROM {{ ref('gold_protocol_contracts') }}
                    WHERE {{ stablecoin_filter }}{{ chain_filter }}
                      AND effective_start_ts > '{{ synced_through }}'::TIMESTAMP_NTZ
                {%- endset -%}
                {%- set new_contracts_result = run_query(new_contracts_query) -%}
                {%- if new_contracts_result | length > 0 -%}
                    {%- for addr in new_contracts_result.columns[0].values() -%}
                        {%- do detected_contracts.append(addr) -%}
                    {%- endfor -%}
                {%- endif -%}
            {%- endif -%}
        {%- endif -%}
    {%- endif -%}

    {# --- Detection logging --- #}
    {{ log("", info=true) }}
    {{ log("============================================================", info=true) }}
    {{ log(log_header ~ ": Stablecoin Detection Summary", info=true) }}
    {{ log("============================================================", info=true) }}
    {%- if enable_stablecoin_detection %}
    {%- if detection_skipped_reason == 'dim_rebuild' %}
    {{ log("  DETECTION SKIPPED: " ~ detected_count ~ "/" ~ total_dim_count ~ " dim rows changed — dim rebuild detected.", info=true) }}
    {%- elif detection_skipped_reason == 'too_many' %}
    {{ log("  DETECTION SKIPPED: " ~ detected_count ~ " contracts detected (safety cap = 10K). Manual intervention needed.", info=true) }}
    {%- elif detected_contracts | length > 0 %}
    {{ log("  DETECTED CONTRACTS: " ~ detected_contracts | length ~ " new contract(s) since " ~ synced_through, info=true) }}
    {%- for addr in detected_contracts %}
    {{ log("    - " ~ addr, info=true) }}
    {%- endfor %}
    {%- else %}
    {{ log("  Stablecoin detection: None (synced through: " ~ synced_through ~ ")", info=true) }}
    {%- endif %}
    {%- else %}
    {{ log("  Stablecoin detection: DISABLED", info=true) }}
    {%- endif %}
    {%- if fully_backfill_contracts | length > 0 %}
    {{ log("  MANUAL BACKFILL CONTRACTS: " ~ fully_backfill_contracts | join(", "), info=true) }}
    {%- endif %}
    {{ log("============================================================", info=true) }}
    {{ log("", info=true) }}

    {{ create_stablecoin_detection_bridge(bridge_table_name, fully_backfill_contracts, detected_contracts) }}
{% endmacro %}
