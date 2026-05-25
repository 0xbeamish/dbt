{% macro test_require_string_list() %}
    {#-
        Unit tests for require_string_list — generic list-of-strings shape validator.

        Covers the happy-path branches (none/empty/list) where the macro returns a
        value. The error-raising branches (mapping, non-empty string, other scalar)
        call exceptions.raise_compiler_error which would abort the run, so they
        cannot be asserted inline; they are verified manually with `dbt compile
        --vars '{"<var>": "<bare_string>"}'` or `--vars '{"<var>": {}}'`.

        Six cases (consolidates test_require_chain_list + test_require_contract_list):
          1. None            → [] (unset var)
          2. Empty string '' → [] (explicitly cleared via --vars)
          3. Empty list []   → [] (explicitly set to empty list)
          4. Single-element list → list preserved (identity for length-1)
          5. Multi-element list  → list returned (ordering preserved)
          6. Tuple           → list (sequence pass-through, distinct from list type)

        Usage:
            dbt run-operation test_require_string_list --target dev
    -#}

    {% if execute %}
        {{ log("", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("test_require_string_list — 6 unit tests", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}

        {% set results = [] %}

        {# ----- Test 1: None → [] ----- #}
        {{ log("TEST 1: none → []", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_none = require_string_list(none, 'test_var') %}
        {% set test1_passed = (actual_none == []) %}

        {{ log("  actual:   " ~ actual_none, info=true) }}
        {{ log("  expected: []", info=true) }}

        {% if test1_passed %}
            {{ log("  PASS — none normalizes to empty list", info=true) }}
        {% else %}
            {{ log("  FAIL — none should return []", info=true) }}
        {% endif %}
        {% do results.append({"test": "none_returns_empty_list", "passed": test1_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 2: Empty string → [] ----- #}
        {{ log("TEST 2: empty string '' → []", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_empty_str = require_string_list('', 'test_var') %}
        {% set test2_passed = (actual_empty_str == []) %}

        {{ log("  actual:   " ~ actual_empty_str, info=true) }}
        {{ log("  expected: []", info=true) }}

        {% if test2_passed %}
            {{ log("  PASS — empty string normalizes to empty list", info=true) }}
        {% else %}
            {{ log("  FAIL — empty string should return []", info=true) }}
        {% endif %}
        {% do results.append({"test": "empty_string_returns_empty_list", "passed": test2_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 3: Empty list → [] ----- #}
        {{ log("TEST 3: empty list [] → []", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_empty_list = require_string_list([], 'test_var') %}
        {% set test3_passed = (actual_empty_list == []) %}

        {{ log("  actual:   " ~ actual_empty_list, info=true) }}
        {{ log("  expected: []", info=true) }}

        {% if test3_passed %}
            {{ log("  PASS — empty list passes through as empty list", info=true) }}
        {% else %}
            {{ log("  FAIL — empty list should return []", info=true) }}
        {% endif %}
        {% do results.append({"test": "empty_list_passes_through", "passed": test3_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 4: Single-element list → list preserved ----- #}
        {{ log("TEST 4: single-element list — identity for length-1", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set input_single = ['bitcoin'] %}
        {% set actual_single = require_string_list(input_single, 'fully_backfill_coingecko_ids') %}
        {% set test4_passed = (actual_single == ['bitcoin']) %}

        {{ log("  actual:   " ~ actual_single, info=true) }}
        {{ log("  expected: ['bitcoin']", info=true) }}

        {% if test4_passed %}
            {{ log("  PASS — single-element list returned correctly", info=true) }}
        {% else %}
            {{ log("  FAIL — single-element list mismatch", info=true) }}
        {% endif %}
        {% do results.append({"test": "single_element_list_preserved", "passed": test4_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 5: Multi-element list — ordering preserved ----- #}
        {{ log("TEST 5: multi-element list — ordering preserved", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set input_multi = ['0xabc123', '0xdef456', '0x789ghi'] %}
        {% set actual_multi = require_string_list(input_multi, 'fully_backfill_addresses') %}
        {% set test5_passed = (actual_multi == ['0xabc123', '0xdef456', '0x789ghi']) %}

        {{ log("  actual:   " ~ actual_multi, info=true) }}
        {{ log("  expected: ['0xabc123', '0xdef456', '0x789ghi']", info=true) }}

        {% if test5_passed %}
            {{ log("  PASS — multi-element list returned with ordering preserved", info=true) }}
        {% else %}
            {{ log("  FAIL — multi-element list mismatch", info=true) }}
        {% endif %}
        {% do results.append({"test": "multi_element_list_ordering_preserved", "passed": test5_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 6: tuple → list (sequence pass-through) ----- #}
        {{ log("TEST 6: tuple ('a','b') → ['a','b'] sequence pass-through", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set input_tuple = ('ethereum', 'polygon') %}
        {% set actual_tuple = require_string_list(input_tuple, 'only_run_chains') %}
        {% set test6_passed = (actual_tuple == ['ethereum', 'polygon']) %}

        {{ log("  actual:   " ~ actual_tuple, info=true) }}
        {{ log("  expected: ['ethereum', 'polygon']", info=true) }}

        {% if test6_passed %}
            {{ log("  PASS — tuple coerced to list via sequence pass-through", info=true) }}
        {% else %}
            {{ log("  FAIL — tuple should coerce to list", info=true) }}
        {% endif %}
        {% do results.append({"test": "tuple_coerced_to_list", "passed": test6_passed}) %}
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
                "test_require_string_list: " ~ (total_count - passed_count) ~ " of "
                ~ total_count ~ " test case(s) failed — see log above"
            ) }}
        {% endif %}
    {% endif %}

    {{ return("") }}
{% endmacro %}
