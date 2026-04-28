{% macro test_build_chain_in_clause() %}
    {#-
        Unit tests for build_chain_in_clause — Path A helper macro that emits the inline
        `LOWER(<prefix><chain_column>) IN (...)` predicate fragment used by metrics-mart cubes
        for both fully_backfill_chains OR-widening and only_run_chains AND-restriction.

        Mirrors the test_chain_date_range_pred_filter convention: dbt run-operation entrypoint,
        wrapped in `{% if execute %}`, raises compiler_error on any failure so CI + local runs
        break loud.

        Seven cases covering the macro contract per dispatch item 7 + bounce msg 948 ITEM B:
          1. Empty list → empty string emit (caller's `{% if chains|length > 0 %}` guard
             precedes invocation, so a stray empty-list call should produce no SQL fragment).
          2. Single chain → `LOWER(chain) IN ('ethereum')` (default chain_column).
          3. Multi chain → `LOWER(chain) IN ('ethereum', 'polygon', 'arbitrum')` —
             ordering preserved from the input list.
          4. chain_column override → `LOWER(artemis_chain_id) IN ('ethereum')`.
          5. table_alias override → `LOWER(tt.chain) IN ('ethereum')` (multi-CTE entity /
             fees cubes use this when the source CTE has a JOIN alias on the chain column).
          6. Mixed-case names → all lowercased on emit (caller can pass 'Ethereum' /
             'POLYGON'; consistent with build_chain_date_range_pred_filter discipline).
          7. Bridge-detection composition (bounce msg 948 ITEM B) — verifies the
             ` AND ` + emit composition pattern that run_svm_stablecoin_detection uses to
             chain-scope the watermark + new-contracts-detection queries. Asserts the
             concatenation shape `" AND LOWER(chain) IN ('ethereum')"` so a regression in
             either the helper macro OR the composition pattern breaks loud.

        Usage:
            dbt run-operation test_build_chain_in_clause --target dev
    -#}

    {% if execute %}
        {{ log("", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("test_build_chain_in_clause — 7 unit tests", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}

        {% set results = [] %}

        {# ----- Test 1: Empty list → empty string emit ----- #}
        {{ log("TEST 1: empty list — caller guards with length-check before invoking", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_empty = build_chain_in_clause([]) | trim %}
        {% set expected_empty = "" %}

        {{ log("  actual:   '" ~ actual_empty ~ "'", info=true) }}
        {{ log("  expected: '" ~ expected_empty ~ "'", info=true) }}

        {% set test1_passed = (actual_empty == expected_empty) %}
        {% if test1_passed %}
            {{ log("  PASS — empty list emits no SQL fragment", info=true) }}
        {% else %}
            {{ log("  FAIL — empty list should produce empty emit", info=true) }}
        {% endif %}
        {% do results.append({"test": "empty_list_no_emit", "passed": test1_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 2: Single chain ----- #}
        {{ log("TEST 2: single chain — default chain_column", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_single = build_chain_in_clause(['ethereum']) | trim %}
        {% set expected_single = "LOWER(chain) IN ('ethereum')" %}

        {{ log("  actual:   " ~ actual_single, info=true) }}
        {{ log("  expected: " ~ expected_single, info=true) }}

        {% set test2_passed = (actual_single == expected_single) %}
        {% if test2_passed %}
            {{ log("  PASS — single-chain emit", info=true) }}
        {% else %}
            {{ log("  FAIL — single-chain emit mismatch", info=true) }}
        {% endif %}
        {% do results.append({"test": "single_chain_default_column", "passed": test2_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 3: Multi chain — ordering preserved ----- #}
        {{ log("TEST 3: multi chain — ordering from input list preserved", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_multi = build_chain_in_clause(['ethereum', 'polygon', 'arbitrum']) | trim %}
        {% set expected_multi = "LOWER(chain) IN ('ethereum', 'polygon', 'arbitrum')" %}

        {{ log("  actual:   " ~ actual_multi, info=true) }}
        {{ log("  expected: " ~ expected_multi, info=true) }}

        {% set test3_passed = (actual_multi == expected_multi) %}
        {% if test3_passed %}
            {{ log("  PASS — multi-chain emit, ordering preserved", info=true) }}
        {% else %}
            {{ log("  FAIL — multi-chain emit mismatch", info=true) }}
        {% endif %}
        {% do results.append({"test": "multi_chain_ordering_preserved", "passed": test3_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 4: chain_column override ----- #}
        {{ log("TEST 4: chain_column override — artemis_chain_id", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_chain_col = build_chain_in_clause(['ethereum'], chain_column='artemis_chain_id') | trim %}
        {% set expected_chain_col = "LOWER(artemis_chain_id) IN ('ethereum')" %}

        {{ log("  actual:   " ~ actual_chain_col, info=true) }}
        {{ log("  expected: " ~ expected_chain_col, info=true) }}

        {% set test4_passed = (actual_chain_col == expected_chain_col) %}
        {% if test4_passed %}
            {{ log("  PASS — chain_column override threads into LOWER() wrap", info=true) }}
        {% else %}
            {{ log("  FAIL — chain_column override mismatch", info=true) }}
        {% endif %}
        {% do results.append({"test": "chain_column_override", "passed": test4_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 5: table_alias prefix ----- #}
        {{ log("TEST 5: table_alias prefix — tt.chain", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_alias = build_chain_in_clause(['ethereum'], table_alias='tt') | trim %}
        {% set expected_alias = "LOWER(tt.chain) IN ('ethereum')" %}

        {{ log("  actual:   " ~ actual_alias, info=true) }}
        {{ log("  expected: " ~ expected_alias, info=true) }}

        {% set test5_passed = (actual_alias == expected_alias) %}
        {% if test5_passed %}
            {{ log("  PASS — table_alias prefix renders correctly", info=true) }}
        {% else %}
            {{ log("  FAIL — table_alias prefix mismatch", info=true) }}
        {% endif %}
        {% do results.append({"test": "table_alias_prefix", "passed": test5_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 6: mixed-case names lowercased on emit ----- #}
        {{ log("TEST 6: mixed-case input names — all lowercased on emit", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_case = build_chain_in_clause(['Ethereum', 'POLYGON', 'aRbItRuM']) | trim %}
        {% set expected_case = "LOWER(chain) IN ('ethereum', 'polygon', 'arbitrum')" %}

        {{ log("  actual:   " ~ actual_case, info=true) }}
        {{ log("  expected: " ~ expected_case, info=true) }}

        {% set test6_passed = (actual_case == expected_case) %}
        {% if test6_passed %}
            {{ log("  PASS — input names lowercased on emit (case-insensitive caller usage)", info=true) }}
        {% else %}
            {{ log("  FAIL — input case-normalization mismatch", info=true) }}
        {% endif %}
        {% do results.append({"test": "input_names_lowercased", "passed": test6_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 7: Bridge-detection composition pattern ----- #}
        {{ log("TEST 7: bridge-detection composition — ' AND ' + emit pattern", info=true) }}
        {{ log("-" * 80, info=true) }}

        {#- Bounce msg 948 ITEM B fix: run_svm_stablecoin_detection uses
            `" AND " ~ build_chain_in_clause(only_run_chains)` to chain-scope the
            watermark + detection-check + new-contracts queries that populate
            _sc_detected_contracts. This test asserts the composition shape so a
            regression in either the helper OR the consumer pattern breaks loud. -#}
        {% set chain_filter_fragment = " AND " ~ build_chain_in_clause(['ethereum']) | trim %}
        {% set expected_fragment = " AND LOWER(chain) IN ('ethereum')" %}

        {{ log("  actual:   '" ~ chain_filter_fragment ~ "'", info=true) }}
        {{ log("  expected: '" ~ expected_fragment ~ "'", info=true) }}

        {% set test7_passed = (chain_filter_fragment == expected_fragment) %}
        {% if test7_passed %}
            {{ log("  PASS — bridge-detection composition pattern correct", info=true) }}
        {% else %}
            {{ log("  FAIL — bridge-detection composition mismatch", info=true) }}
        {% endif %}
        {% do results.append({"test": "bridge_detection_composition", "passed": test7_passed}) %}
        {{ log("", info=true) }}

        {# ----- Summary ----- #}
        {{ log("=" * 80, info=true) }}
        {{ log("SUMMARY", info=true) }}
        {{ log("=" * 80, info=true) }}

        {% set passed_count = results | selectattr("passed", "equalto", true) | list | length %}
        {% set total_count = results | length %}

        {% for r in results %}
            {% if r.passed %}
                {{ log("  " ~ r.test ~ ": PASSED", info=true) }}
            {% else %}
                {{ log("  " ~ r.test ~ ": FAILED", info=true) }}
            {% endif %}
        {% endfor %}
        {{ log("", info=true) }}

        {% if passed_count == total_count %}
            {{ log("ALL TESTS PASSED (" ~ passed_count ~ "/" ~ total_count ~ ")", info=true) }}
            {{ log("", info=true) }}
        {% else %}
            {{ log("SOME TESTS FAILED (" ~ passed_count ~ "/" ~ total_count ~ " passed)", info=true) }}
            {{ log("", info=true) }}
            {{ exceptions.raise_compiler_error(
                "test_build_chain_in_clause: " ~ (total_count - passed_count) ~ " of "
                ~ total_count ~ " test case(s) failed — see log above"
            ) }}
        {% endif %}
    {% endif %}

    {{ return("") }}
{% endmacro %}
