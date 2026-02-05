{% macro test_incremental_pred_cte_buffer_parity(lookback_days=3, force_full_chains=[], force_full_events=[]) %}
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

            # With forced chains
            dbt run-operation test_incremental_pred_cte_buffer_parity --args '{"lookback_days": 3, "force_full_chains": ["ethereum"]}'

            # With forced chains and events
            dbt run-operation test_incremental_pred_cte_buffer_parity --args '{"lookback_days": 3, "force_full_chains": ["ethereum"], "force_full_events": ["0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef"]}'
    -#}

    {% if execute %}
        {{ log("", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("FILTER SAFETY BUFFER TEST", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}
        {{ log("INPUTS:", info=true) }}
        {{ log("  lookback_days: " ~ lookback_days, info=true) }}
        {{ log("  force_full_chains: " ~ (force_full_chains|tojson if force_full_chains|length > 0 else "[]"), info=true) }}
        {{ log("  force_full_events: " ~ (force_full_events|tojson if force_full_events|length > 0 else "[]"), info=true) }}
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
        {% set pred_result = build_chain_date_pred_filter(lookback_days, force_full_chains) %}
        {% set cte_result = build_chain_date_cte_filter(lookback_days, force_full_chains) %}
        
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
        {% set pred_has_forced = "chain IN" in pred_result if force_full_chains|length > 0 else true %}
        {% set cte_has_forced = "chain IN" in cte_result if force_full_chains|length > 0 else true %}
        
        {{ log("SAFETY BUFFER VERIFICATION:", info=true) }}
        {{ log("  Predicate buffer (" ~ pred_expected ~ " days):", info=true) }}
        {{ log("    " ~ ("✅" if pred_has_correct_buffer else "❌"), info=true) }}
        {{ log("  CTE filter buffer (" ~ cte_expected ~ " days):", info=true) }}
        {{ log("    " ~ ("✅" if cte_has_correct_buffer else "❌"), info=true) }}
        {% if force_full_chains|length > 0 %}
        {{ log("  Forced chain clause (direct chain name filter):", info=true) }}
        {{ log("    PRED: " ~ ("✅" if pred_has_forced else "❌"), info=true) }}
        {{ log("    CTE:  " ~ ("✅" if cte_has_forced else "❌"), info=true) }}
        {% endif %}
        {{ log("", info=true) }}
        
        {# Check safety buffer pattern #}
        {% set test_passed = pred_has_correct_buffer and cte_has_correct_buffer and pred_has_forced and cte_has_forced %}
        {% if test_passed %}
            {{ log("✅ SAFETY BUFFER: Predicate is 1 day wider than CTE filter", info=true) }}
            {% if force_full_chains|length > 0 %}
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
        
        {# Call ACTUAL macros with events #}
        {% set event_pred_result = build_chain_event_date_pred_filter(lookback_days, force_full_chains, force_full_events) %}
        {% set event_cte_result = build_chain_event_date_cte_filter(lookback_days, force_full_chains, force_full_events) %}
        
        {{ log("PREDICATE (build_chain_event_date_pred_filter):", info=true) }}
        {{ log("  " ~ event_pred_result, info=true) }}
        {{ log("", info=true) }}
        
        {{ log("CTE FILTER (build_chain_event_date_cte_filter):", info=true) }}
        {{ log("  " ~ event_cte_result | trim, info=true) }}
        {{ log("", info=true) }}
        
        {# Verify safety buffer pattern #}
        {% set event_pred_has_correct_buffer = pred_expected in event_pred_result %}
        {% set event_cte_has_correct_buffer = cte_expected in event_cte_result and pred_expected not in event_cte_result %}
        {% set event_pred_has_chains = "chain IN" in event_pred_result if force_full_chains|length > 0 else true %}
        {% set event_cte_has_chains = "chain IN" in event_cte_result if force_full_chains|length > 0 else true %}
        {% set event_pred_has_topics = "topic_0 IN" in event_pred_result if force_full_events|length > 0 else true %}
        {% set event_cte_has_topics = "topic_0 IN" in event_cte_result if force_full_events|length > 0 else true %}
        
        {{ log("SAFETY BUFFER VERIFICATION:", info=true) }}
        {{ log("  Predicate buffer (" ~ pred_expected ~ " days):", info=true) }}
        {{ log("    " ~ ("✅" if event_pred_has_correct_buffer else "❌"), info=true) }}
        {{ log("  CTE filter buffer (" ~ cte_expected ~ " days):", info=true) }}
        {{ log("    " ~ ("✅" if event_cte_has_correct_buffer else "❌"), info=true) }}
        {% if force_full_chains|length > 0 %}
        {{ log("  Forced chain clause:", info=true) }}
        {{ log("    PRED: " ~ ("✅" if event_pred_has_chains else "❌"), info=true) }}
        {{ log("    CTE:  " ~ ("✅" if event_cte_has_chains else "❌"), info=true) }}
        {% endif %}
        {% if force_full_events|length > 0 %}
        {{ log("  Forced event clause:", info=true) }}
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
        {{ log("TEST 4: Forced Chain Name Resolution", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}
        
        {% if force_full_chains|length > 0 %}
            {{ log("Chain Names (direct filtering on 'chain' column):", info=true) }}
            {% for chain in force_full_chains %}
                {{ log("  " ~ chain, info=true) }}
            {% endfor %}
            {{ log("", info=true) }}
            
            {# Verify chain names are in predicate output #}
            {% set all_chains_found = true %}
            {% for chain in force_full_chains %}
                {% if chain|lower in pred_result|lower %}
                    {{ log("✅ Chain name '" ~ chain ~ "' found in predicate output", info=true) }}
                {% else %}
                    {{ log("❌ Chain name '" ~ chain ~ "' NOT found in predicate output", info=true) }}
                    {% set all_chains_found = false %}
                {% endif %}
            {% endfor %}
            {% do results.append({"test": "chain_name_resolution", "passed": all_chains_found}) %}
        {% else %}
            {{ log("(No forced chains specified - skipping chain name resolution test)", info=true) }}
            {% do results.append({"test": "chain_name_resolution", "passed": true}) %}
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
        {{ log("  - Both must include forced chain/event clauses for reprocessing", info=true) }}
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
        {{ log("# With forced chains", info=true) }}
        {{ log("dbt run-operation test_incremental_pred_cte_buffer_parity --args '{\"lookback_days\": 3, \"force_full_chains\": [\"ethereum\"]}'", info=true) }}
        {{ log("", info=true) }}
        {{ log("# With forced events (Transfer topic)", info=true) }}
        {{ log("dbt run-operation test_incremental_pred_cte_buffer_parity --args '{\"lookback_days\": 3, \"force_full_events\": [\"0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef\"]}'", info=true) }}
        {{ log("", info=true) }}
        
    {% endif %}

    {{ return("") }}
{% endmacro %}
