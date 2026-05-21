{% macro test_require_chain_list() %}
    {#-
        Unit tests for require_chain_list — strict shape enforcement for
        list-typed chain-scope vars. Happy-path coverage only; sad-path cases
        (bare string, mapping, non-sequence) are verified via the end-to-end
        smoke compiles in the PR description (issue #4944) because they
        raise compiler_error and would terminate the test harness on first
        sad case.

        Six happy-path + edge cases:
          1. none                  → []
          2. ''  (empty string)    → []
          3. []                    → []
          4. ['ethereum']          → ['ethereum']
          5. ['ethereum','polygon','arbitrum'] → identity
          6. ('a','b') (tuple)     → ['a','b']  (sequence pass-through)

        Sad-path smoke compiles (run manually or via CI hook):
          7. require_chain_list('ethereum', 'only_run_chains')
             → compiler error containing "must be a list" + corrective hint
          8. require_chain_list({'ethereum': true}, 'only_run_chains')
             → compiler error containing "mapping/object"
          9. require_chain_list(123, 'only_run_chains')
             → compiler error for unsupported type

        Usage:
            dbt run-operation test_require_chain_list --target dev
    -#}

    {% if execute %}
        {{ log("", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("test_require_chain_list — 6 happy-path tests", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}

        {% set results = [] %}

        {# ----- Test 1: none → [] ----- #}
        {{ log("TEST 1: none (var unset) → []", info=true) }}
        {{ log("-" * 80, info=true) }}
        {% set actual_none = require_chain_list(none, 'only_run_chains') %}
        {% set test1_passed = (actual_none == []) %}
        {{ log("  actual:   " ~ actual_none, info=true) }}
        {{ log("  expected: []", info=true) }}
        {% if test1_passed %}
            {{ log("  PASS — none coerces to empty list", info=true) }}
        {% else %}
            {{ log("  FAIL", info=true) }}
        {% endif %}
        {% do results.append({"test": "none_to_empty_list", "passed": test1_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 2: '' → [] ----- #}
        {{ log("TEST 2: '' (explicitly cleared) → []", info=true) }}
        {{ log("-" * 80, info=true) }}
        {% set actual_empty_str = require_chain_list('', 'only_run_chains') %}
        {% set test2_passed = (actual_empty_str == []) %}
        {{ log("  actual:   " ~ actual_empty_str, info=true) }}
        {{ log("  expected: []", info=true) }}
        {% if test2_passed %}
            {{ log("  PASS — empty string coerces to empty list", info=true) }}
        {% else %}
            {{ log("  FAIL", info=true) }}
        {% endif %}
        {% do results.append({"test": "empty_string_to_empty_list", "passed": test2_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 3: [] → [] ----- #}
        {{ log("TEST 3: [] → []", info=true) }}
        {{ log("-" * 80, info=true) }}
        {% set actual_empty = require_chain_list([], 'only_run_chains') %}
        {% set test3_passed = (actual_empty == []) %}
        {{ log("  actual:   " ~ actual_empty, info=true) }}
        {{ log("  expected: []", info=true) }}
        {% if test3_passed %}
            {{ log("  PASS — empty list pass-through", info=true) }}
        {% else %}
            {{ log("  FAIL", info=true) }}
        {% endif %}
        {% do results.append({"test": "empty_list_passthrough", "passed": test3_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 4: ['ethereum'] → ['ethereum'] ----- #}
        {{ log("TEST 4: ['ethereum'] → ['ethereum']", info=true) }}
        {{ log("-" * 80, info=true) }}
        {% set actual_single = require_chain_list(['ethereum'], 'only_run_chains') %}
        {% set test4_passed = (actual_single == ['ethereum']) %}
        {{ log("  actual:   " ~ actual_single, info=true) }}
        {{ log("  expected: ['ethereum']", info=true) }}
        {% if test4_passed %}
            {{ log("  PASS — single-element list identity", info=true) }}
        {% else %}
            {{ log("  FAIL", info=true) }}
        {% endif %}
        {% do results.append({"test": "single_element_identity", "passed": test4_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 5: multi-element list identity ----- #}
        {{ log("TEST 5: ['ethereum', 'polygon', 'arbitrum'] → identity", info=true) }}
        {{ log("-" * 80, info=true) }}
        {% set actual_multi = require_chain_list(['ethereum', 'polygon', 'arbitrum'], 'only_run_chains') %}
        {% set test5_passed = (actual_multi == ['ethereum', 'polygon', 'arbitrum']) %}
        {{ log("  actual:   " ~ actual_multi, info=true) }}
        {{ log("  expected: ['ethereum', 'polygon', 'arbitrum']", info=true) }}
        {% if test5_passed %}
            {{ log("  PASS — multi-element list identity, ordering preserved", info=true) }}
        {% else %}
            {{ log("  FAIL", info=true) }}
        {% endif %}
        {% do results.append({"test": "multi_element_identity", "passed": test5_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 6: tuple → list ----- #}
        {{ log("TEST 6: ('a', 'b') (tuple) → ['a', 'b']", info=true) }}
        {{ log("-" * 80, info=true) }}
        {% set actual_tuple = require_chain_list(('a', 'b'), 'only_run_chains') %}
        {% set test6_passed = (actual_tuple == ['a', 'b']) %}
        {{ log("  actual:   " ~ actual_tuple, info=true) }}
        {{ log("  expected: ['a', 'b']", info=true) }}
        {% if test6_passed %}
            {{ log("  PASS — tuple coerced to list via raw | list", info=true) }}
        {% else %}
            {{ log("  FAIL", info=true) }}
        {% endif %}
        {% do results.append({"test": "tuple_to_list", "passed": test6_passed}) %}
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
            {{ log("Sad-path tests (bare string, mapping, non-sequence) verified via smoke compiles — see issue #4944.", info=true) }}
            {{ log("", info=true) }}
        {% else %}
            {{ log("SOME TESTS FAILED (" ~ passed_count ~ "/" ~ total_count ~ " passed)", info=true) }}
            {{ log("", info=true) }}
            {{ exceptions.raise_compiler_error(
                "test_require_chain_list: " ~ (total_count - passed_count) ~ " of "
                ~ total_count ~ " test case(s) failed — see log above"
            ) }}
        {% endif %}
    {% endif %}

    {{ return("") }}
{% endmacro %}
