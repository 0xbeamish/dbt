{% macro test_incremental_pred_cte_buffer_parity(lookback_days=3, fully_backfill_chains=[], detected_events_table=none, only_run_chains=[]) %}
    {#-
        Test to verify SAFETY BUFFER pattern between PREDICATE and CTE filter macros.

        Safety Design:
        - Predicates (target): Use lookback_days + 1 (wider window)
        - CTE filters (source): Use exact lookback_days
        - Result: Target window is 1 day wider, ensuring edge records can match

        Usage:
            # Basic test (default lookback_days=3)
            dbt run-operation test_incremental_pred_cte_buffer_parity

            # Custom lookback days
            dbt run-operation test_incremental_pred_cte_buffer_parity --args '{"lookback_days": 7}'

            # With backfill chains
            dbt run-operation test_incremental_pred_cte_buffer_parity --args '{"lookback_days": 3, "fully_backfill_chains": ["ethereum"]}'

            # With only_run_chains (partition pruning)
            dbt run-operation test_incremental_pred_cte_buffer_parity --args '{"lookback_days": 3, "only_run_chains": ["ethereum", "kaia"]}'

            # With detected-events bridge table
            dbt run-operation test_incremental_pred_cte_buffer_parity --args '{"lookback_days": 3, "fully_backfill_chains": ["ethereum"], "detected_events_table": "_unit_detected_events"}'
    -#}

    {% if execute %}
        {{ log("", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("FILTER SAFETY BUFFER TEST", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}
        {{ log("INPUTS:", info=true) }}
        {{ log("  lookback_days: " ~ lookback_days, info=true) }}
        {{ log("  fully_backfill_chains: " ~ (fully_backfill_chains|tojson if fully_backfill_chains|length > 0 else "[]"), info=true) }}
        {{ log("  only_run_chains: " ~ (only_run_chains|tojson if only_run_chains|length > 0 else "[] (all enabled chains)"), info=true) }}
        {{ log("  detected_events_table: " ~ (detected_events_table if detected_events_table is not none else "none"), info=true) }}
        {{ log("", info=true) }}
        {{ log("EXPECTED BUFFERS:", info=true) }}
        {{ log("  Predicate (target): -" ~ (lookback_days + 1) ~ " days (lookback + 1)", info=true) }}
        {{ log("  CTE filter (source): -" ~ lookback_days ~ " days (exact lookback)", info=true) }}
        {{ log("", info=true) }}
        
        {# Track test results #}
        {% set results = [] %}
        
        {{ log("=" * 80, info=true) }}
        {{ log("TEST 1: build_chain_date_pred_filter vs build_chain_date_cte_filter", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}
        
        {# Call ACTUAL macros #}
        {% set pred_result = build_chain_date_pred_filter(lookback_days, fully_backfill_chains, only_run_chains) %}
        {% set cte_result = build_chain_date_cte_filter(lookback_days, fully_backfill_chains) %}
        
        {{ log("PREDICATE (build_chain_date_pred_filter):", info=true) }}
        {{ log("  " ~ pred_result, info=true) }}
        {{ log("", info=true) }}
        
        {{ log("CTE FILTER (build_chain_date_cte_filter):", info=true) }}
        {{ log("  " ~ cte_result | trim, info=true) }}
        {{ log("", info=true) }}
        
        {# Verify safety buffer pattern: pred = +1, cte = exact #}
        {% set pred_expected = "-" ~ (lookback_days + 1) %}
        {% set cte_expected = "-" ~ lookback_days %}
        {% set pred_has_correct_buffer = pred_expected in pred_result %}
        {% set cte_has_correct_buffer = cte_expected in cte_result and pred_expected not in cte_result %}
        {% set pred_has_backfill = fully_backfill_chains[0]|lower in pred_result|lower if fully_backfill_chains|length > 0 else true %}
        {% set cte_has_backfill = fully_backfill_chains[0]|lower in cte_result|lower if fully_backfill_chains|length > 0 else true %}
        
        {{ log("SAFETY BUFFER VERIFICATION:", info=true) }}
        {{ log("  Predicate buffer (" ~ pred_expected ~ " days):", info=true) }}
        {{ log("    " ~ ("✅" if pred_has_correct_buffer else "❌"), info=true) }}
        {{ log("  CTE filter buffer (" ~ cte_expected ~ " days):", info=true) }}
        {{ log("    " ~ ("✅" if cte_has_correct_buffer else "❌"), info=true) }}
        {% if fully_backfill_chains|length > 0 %}
        {{ log("  Backfill chain clause (direct chain name filter):", info=true) }}
        {{ log("    PRED: " ~ ("✅" if pred_has_backfill else "❌"), info=true) }}
        {{ log("    CTE:  " ~ ("✅" if cte_has_backfill else "❌"), info=true) }}
        {% endif %}
        {{ log("", info=true) }}
        
        {# Check safety buffer pattern #}
        {% set test_passed = pred_has_correct_buffer and cte_has_correct_buffer and pred_has_backfill and cte_has_backfill %}
        {% if test_passed %}
            {{ log("✅ SAFETY BUFFER: Predicate is 1 day wider than CTE filter", info=true) }}
            {% if fully_backfill_chains|length > 0 %}
            {{ log("  NOTE: Both use direct chain name filtering (no ID mapping needed)", info=true) }}
            {% endif %}
            {% do results.append({"test": "chain_date", "passed": true}) %}
        {% else %}
            {{ log("❌ MISMATCH: Safety buffer pattern not met", info=true) }}
            {% do results.append({"test": "chain_date", "passed": false}) %}
        {% endif %}
        {{ log("", info=true) }}
        
        {{ log("=" * 80, info=true) }}
        {{ log("TEST 2: build_chain_event_date_pred_filter vs build_chain_event_date_cte_filter", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}
        
        {# Call ACTUAL macros with the current bridge-table event contract. #}
        {% set event_pred_result = build_chain_event_date_pred_filter(
            lookback_days,
            fully_backfill_chains,
            only_run_chains,
            detected_events_table=detected_events_table
        ) %}
        {% set event_cte_result = build_chain_event_date_cte_filter(
            lookback_days,
            fully_backfill_chains,
            only_run_chains=only_run_chains,
            detected_events_table=detected_events_table
        ) %}
        
        {{ log("PREDICATE (build_chain_event_date_pred_filter):", info=true) }}
        {{ log("  " ~ event_pred_result, info=true) }}
        {{ log("", info=true) }}
        
        {{ log("CTE FILTER (build_chain_event_date_cte_filter):", info=true) }}
        {{ log("  " ~ event_cte_result | trim, info=true) }}
        {{ log("", info=true) }}
        
        {# Verify safety buffer pattern #}
        {% set event_pred_has_correct_buffer = pred_expected in event_pred_result %}
        {% set event_cte_has_correct_buffer = cte_expected in event_cte_result and pred_expected not in event_cte_result %}
        {% set event_pred_has_chains = fully_backfill_chains[0]|lower in event_pred_result|lower if fully_backfill_chains|length > 0 else true %}
        {% set event_cte_has_chains = fully_backfill_chains[0]|lower in event_cte_result|lower if fully_backfill_chains|length > 0 else true %}
        {% set event_pred_has_topics = (detected_events_table in event_pred_result and "topic_0" in event_pred_result and "indexed_topic_count" in event_pred_result) if detected_events_table is not none else true %}
        {% set event_cte_has_topics = (detected_events_table in event_cte_result and "topic_0" in event_cte_result and "indexed_topic_count" in event_cte_result) if detected_events_table is not none else true %}
        
        {{ log("SAFETY BUFFER VERIFICATION:", info=true) }}
        {{ log("  Predicate buffer (" ~ pred_expected ~ " days):", info=true) }}
        {{ log("    " ~ ("✅" if event_pred_has_correct_buffer else "❌"), info=true) }}
        {{ log("  CTE filter buffer (" ~ cte_expected ~ " days):", info=true) }}
        {{ log("    " ~ ("✅" if event_cte_has_correct_buffer else "❌"), info=true) }}
        {% if fully_backfill_chains|length > 0 %}
        {{ log("  Backfill chain clause:", info=true) }}
        {{ log("    PRED: " ~ ("✅" if event_pred_has_chains else "❌"), info=true) }}
        {{ log("    CTE:  " ~ ("✅" if event_cte_has_chains else "❌"), info=true) }}
        {% endif %}
        {% if detected_events_table is not none %}
        {{ log("  Detected-events bridge clause:", info=true) }}
        {{ log("    PRED: " ~ ("✅" if event_pred_has_topics else "❌"), info=true) }}
        {{ log("    CTE:  " ~ ("✅" if event_cte_has_topics else "❌"), info=true) }}
        {% endif %}
        {{ log("", info=true) }}
        
        {# Check safety buffer pattern #}
        {% set event_test_passed = event_pred_has_correct_buffer and event_cte_has_correct_buffer and event_pred_has_chains and event_cte_has_chains and event_pred_has_topics and event_cte_has_topics %}
        {% if event_test_passed %}
            {{ log("✅ SAFETY BUFFER: Predicate is 1 day wider than CTE filter", info=true) }}
            {% do results.append({"test": "chain_event_date", "passed": true}) %}
        {% else %}
            {{ log("❌ MISMATCH: Safety buffer pattern not met", info=true) }}
            {% do results.append({"test": "chain_event_date", "passed": false}) %}
        {% endif %}
        {{ log("", info=true) }}
        
        {{ log("=" * 80, info=true) }}
        {{ log("TEST 3: build_date_pred_filter vs build_date_cte_filter", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}
        
        {# Call simple date filter macros #}
        {% set simple_pred_result = build_date_pred_filter(lookback_days, 'block_date') %}
        {% set simple_cte_result = build_date_cte_filter('block_date', lookback_days) %}
        
        {# Test none case (full-refresh behavior) #}
        {% set none_pred_result = build_date_pred_filter(none, 'block_date') %}
        {% set none_cte_result = build_date_cte_filter('block_date', none) %}
        
        {{ log("PREDICATE (build_date_pred_filter):", info=true) }}
        {{ log("  " ~ simple_pred_result, info=true) }}
        {{ log("", info=true) }}
        
        {{ log("CTE FILTER (build_date_cte_filter):", info=true) }}
        {{ log("  " ~ simple_cte_result | trim, info=true) }}
        {{ log("", info=true) }}
        
        {{ log("FULL-REFRESH BEHAVIOR (lookback_days=none):", info=true) }}
        {{ log("  PREDICATE: " ~ none_pred_result, info=true) }}
        {{ log("  CTE FILTER: " ~ none_cte_result | trim, info=true) }}
        {% set none_handled_correctly = none_pred_result == "1=1" and none_cte_result | trim == "1=1" %}
        {{ log("  " ~ ("✅ Both return 1=1 (correct)" if none_handled_correctly else "❌ Incorrect handling"), info=true) }}
        {{ log("", info=true) }}
        
        {# Verify safety buffer pattern: pred = +1, cte = exact #}
        {% set simple_pred_has_correct = pred_expected in simple_pred_result %}
        {% set simple_cte_has_correct = cte_expected in simple_cte_result and pred_expected not in simple_cte_result %}
        
        {{ log("SAFETY BUFFER VERIFICATION:", info=true) }}
        {{ log("  Predicate buffer (" ~ pred_expected ~ " days):", info=true) }}
        {{ log("    " ~ ("✅" if simple_pred_has_correct else "❌"), info=true) }}
        {{ log("  CTE filter buffer (" ~ cte_expected ~ " days):", info=true) }}
        {{ log("    " ~ ("✅" if simple_cte_has_correct else "❌"), info=true) }}
        {{ log("", info=true) }}
        
        {% if simple_pred_has_correct and simple_cte_has_correct and none_handled_correctly %}
            {{ log("✅ SAFETY BUFFER: Predicate is 1 day wider than CTE filter", info=true) }}
            {{ log("✅ FULL-REFRESH: Both filters return 1=1 when lookback_days is none", info=true) }}
            {% do results.append({"test": "date_buffer", "passed": true}) %}
        {% else %}
            {{ log("❌ MISMATCH: Safety buffer pattern not met or full-refresh handling incorrect", info=true) }}
            {% do results.append({"test": "date_buffer", "passed": false}) %}
        {% endif %}
        {{ log("", info=true) }}
        
        {{ log("=" * 80, info=true) }}
        {{ log("TEST 4: Backfill Chain Name Resolution", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}
        
        {% if fully_backfill_chains|length > 0 %}
            {{ log("Chain Names (direct filtering on 'chain' column):", info=true) }}
            {% for chain in fully_backfill_chains %}
                {{ log("  " ~ chain, info=true) }}
            {% endfor %}
            {{ log("", info=true) }}
            
            {# Verify chain names are in predicate output #}
            {% set all_chains_found = true %}
            {% for chain in fully_backfill_chains %}
                {% if chain|lower in pred_result|lower %}
                    {{ log("✅ Chain name '" ~ chain ~ "' found in predicate output", info=true) }}
                {% else %}
                    {{ log("❌ Chain name '" ~ chain ~ "' NOT found in predicate output", info=true) }}
                    {% set all_chains_found = false %}
                {% endif %}
            {% endfor %}
            {% do results.append({"test": "chain_name_resolution", "passed": all_chains_found}) %}
        {% else %}
            {{ log("(No backfill chains specified - skipping chain name resolution test)", info=true) }}
            {% do results.append({"test": "chain_name_resolution", "passed": true}) %}
        {% endif %}
        {{ log("", info=true) }}

        {{ log("=" * 80, info=true) }}
        {{ log("TEST 5: only_run_chains Partition Pruning", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}

        {% if only_run_chains|length > 0 %}
            {# Verify predicate contains AND chain IN (...) for partition pruning #}
            {% set has_chain_in_clause = "chain" in pred_result|lower and " in " in pred_result|lower %}
            {% set all_only_chains_found = true %}
            {% for chain in only_run_chains %}
                {% if chain|lower not in pred_result|lower %}
                    {% set all_only_chains_found = false %}
                {% endif %}
            {% endfor %}

            {{ log("Predicate output:", info=true) }}
            {{ log("  " ~ pred_result, info=true) }}
            {{ log("", info=true) }}
            {{ log("Partition pruning clause (AND chain IN (...)):", info=true) }}
            {{ log("  " ~ ("✅ Present" if has_chain_in_clause else "❌ Missing"), info=true) }}
            {{ log("Chain names in clause:", info=true) }}
            {% for chain in only_run_chains %}
                {% set found = chain|lower in pred_result|lower %}
                {{ log("  " ~ chain ~ ": " ~ ("✅" if found else "❌"), info=true) }}
            {% endfor %}
            {{ log("", info=true) }}

            {% set only_run_test_passed = has_chain_in_clause and all_only_chains_found %}
            {% if only_run_test_passed %}
                {{ log("✅ PARTITION PRUNING: Predicate includes AND chain IN (...) clause", info=true) }}
                {% do results.append({"test": "only_run_chains", "passed": true}) %}
            {% else %}
                {{ log("❌ PARTITION PRUNING: Missing or incomplete chain IN clause", info=true) }}
                {% do results.append({"test": "only_run_chains", "passed": false}) %}
            {% endif %}
        {% else %}
            {{ log("(No only_run_chains specified - skipping partition pruning test)", info=true) }}

            {# Verify predicate does NOT contain spurious chain IN clause #}
            {# Note: backfill chains also produce 'chain IN' clauses, so only check when no backfill chains either #}
            {% if fully_backfill_chains|length == 0 %}
                {% set no_spurious = "chain IN" not in pred_result %}
                {{ log("  No chain IN clause in predicate: " ~ ("✅ correct" if no_spurious else "❌ unexpected clause found"), info=true) }}
                {% do results.append({"test": "only_run_chains", "passed": no_spurious}) %}
            {% else %}
                {% do results.append({"test": "only_run_chains", "passed": true}) %}
            {% endif %}
        {% endif %}
        {{ log("", info=true) }}

        {{ log("=" * 80, info=true) }}
        {{ log("SUMMARY", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}
        
        {% set passed_count = results | selectattr("passed", "equalto", true) | list | length %}
        {% set total_count = results | length %}
        
        {% for result in results %}
            {% if result.passed %}
                {{ log("✅ " ~ result.test ~ ": PASSED", info=true) }}
            {% else %}
                {{ log("❌ " ~ result.test ~ ": FAILED", info=true) }}
            {% endif %}
        {% endfor %}
        {{ log("", info=true) }}
        
        {% if passed_count == total_count %}
            {{ log("🎉 ALL TESTS PASSED (" ~ passed_count ~ "/" ~ total_count ~ ")", info=true) }}
        {% else %}
            {{ log("⚠️  SOME TESTS FAILED (" ~ passed_count ~ "/" ~ total_count ~ " passed)", info=true) }}
            {{ exceptions.raise_compiler_error(
                "test_incremental_pred_cte_buffer_parity: " ~ (total_count - passed_count) ~ " of "
                ~ total_count ~ " test case(s) failed — see log above"
            ) }}
        {% endif %}
        {{ log("", info=true) }}
        
        {{ log("=" * 80, info=true) }}
        {{ log("KEY INSIGHTS", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}
        {{ log("Safety Buffer Design:", info=true) }}
        {{ log("  - Predicates (target): lookback_days + 1 (wider window)", info=true) }}
        {{ log("  - CTE filters (source): lookback_days (exact window)", info=true) }}
        {{ log("  - Result: Target is 1 day wider, ensuring edge records can match", info=true) }}
        {{ log("", info=true) }}
        {{ log("Two Types of Filters:", info=true) }}
        {{ log("  1. PREDICATE filters (incremental_predicates config):", info=true) }}
        {{ log("     - Pre-filter TARGET table before MERGE (98% scan reduction)", info=true) }}
        {{ log("     - Uses dbt_internal_dest prefix", info=true) }}
        {{ log("     - Applied by Snowflake during MERGE operation", info=true) }}
        {{ log("     - Uses +1 buffer for safety margin", info=true) }}
        {{ log("", info=true) }}
        {{ log("  2. CTE filters (WHERE clauses in queries):", info=true) }}
        {{ log("     - Filter what we READ from source/gold tables", info=true) }}
        {{ log("     - Optional table alias prefix", info=true) }}
        {{ log("     - Applied in source CTEs (UNION ALL)", info=true) }}
        {{ log("     - Uses exact lookback (no buffer)", info=true) }}
        {{ log("", info=true) }}
        {{ log("Why This Matters:", info=true) }}
        {{ log("  - Source records at day boundary can find matching target rows", info=true) }}
        {{ log("  - Both must include backfill chain/event clauses for reprocessing", info=true) }}
        {{ log("  - Predictable, prescriptive behavior using sysdate()", info=true) }}
        {{ log("", info=true) }}
        {{ log("New Chain Detection:", info=true) }}
        {{ log("  - build_evm_union_all_sql queries target table at compile time", info=true) }}
        {{ log("  - Chains NOT in target → full load (where 1=1)", info=true) }}
        {{ log("  - Chains IN target → incremental load (lookback window)", info=true) }}
        {{ log("  - No separate registry needed (simpler architecture)", info=true) }}
        {{ log("", info=true) }}
        {{ log("Verify Compiled SQL:", info=true) }}
        {{ log("  dbt compile --select fact_evm_blocks", info=true) }}
        {{ log("  cat target/compiled/.../fact_evm_blocks.sql", info=true) }}
        {{ log("", info=true) }}
        
        {{ log("=" * 80, info=true) }}
        {{ log("USAGE EXAMPLES", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}
        {{ log("# Default test", info=true) }}
        {{ log("dbt run-operation test_incremental_pred_cte_buffer_parity", info=true) }}
        {{ log("", info=true) }}
        {{ log("# Custom lookback", info=true) }}
        {{ log("dbt run-operation test_incremental_pred_cte_buffer_parity --args '{\"lookback_days\": 7}'", info=true) }}
        {{ log("", info=true) }}
        {{ log("# With backfill chains", info=true) }}
        {{ log("dbt run-operation test_incremental_pred_cte_buffer_parity --args '{\"lookback_days\": 3, \"fully_backfill_chains\": [\"ethereum\"]}'", info=true) }}
        {{ log("", info=true) }}
        {{ log("# With only_run_chains (partition pruning)", info=true) }}
        {{ log("dbt run-operation test_incremental_pred_cte_buffer_parity --args '{\"lookback_days\": 3, \"only_run_chains\": [\"ethereum\", \"kaia\"]}'", info=true) }}
        {{ log("", info=true) }}
        {{ log("# With detected-events bridge table", info=true) }}
        {{ log("dbt run-operation test_incremental_pred_cte_buffer_parity --args '{\"lookback_days\": 3, \"detected_events_table\": \"_unit_detected_events\"}'", info=true) }}
        {{ log("", info=true) }}
        {{ log("# Combo: only_run_chains + backfill", info=true) }}
        {{ log("dbt run-operation test_incremental_pred_cte_buffer_parity --args '{\"lookback_days\": 3, \"only_run_chains\": [\"ethereum\", \"kaia\"], \"fully_backfill_chains\": [\"ethereum\"]}'", info=true) }}
        {{ log("", info=true) }}
        
    {% endif %}

    {{ return("") }}
{% endmacro %}
