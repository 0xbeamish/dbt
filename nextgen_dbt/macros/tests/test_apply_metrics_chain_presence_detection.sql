{% macro test_apply_metrics_chain_presence_detection() %}
    {#-
        Locks the Jinja list-by-reference mutation contract that
        apply_metrics_chain_presence_detection depends on.

        The production macro (macros/incremental/apply_metrics_chain_presence_detection.sql)
        widens its `fully_backfill_chains` arg in place via `.append()`. This
        mutation propagates through the caller's closure to subsequent macros
        (build_chain_in_clause, build_chain_date_range_pred_filter) and into
        the parse-time-locked `incremental_predicates` of the model's config()
        block. If the mutation propagation breaks, all 13 metrics-mart cube
        callers silently lose auto-backfill on chain rollout.

        This test does NOT invoke apply_metrics_chain_presence_detection
        directly because that macro is gated by `is_incremental() and execute`
        — in test context, is_incremental() returns False and the body
        short-circuits. Instead, this test asserts the IDIOM that the macro
        relies on:

          1. Pass a real list to a helper that .append()s an element
          2. After the helper returns, the CALLER's list reference reflects
             the append (Jinja list-by-reference semantics)

        If this test fails, Jinja's list-by-reference semantics have changed
        in this environment and apply_metrics_chain_presence_detection's
        mutation contract no longer holds. That's a flashing-red signal —
        every metrics-mart cube author's auto-backfill assumption is broken.

        Usage:
            dbt run-operation test_apply_metrics_chain_presence_detection --target dev
    -#}

    {% if execute %}
        {{ log("", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("test_apply_metrics_chain_presence_detection — mutation contract", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}

        {% set results = [] %}

        {# ----- Test 1: helper mutates caller's list in place ----- #}
        {{ log("TEST 1: Jinja list-by-reference mutation via .append()", info=true) }}
        {{ log("-" * 80, info=true) }}
        {% set fbc = ['existing'] %}
        {{ log("  before: fbc = " ~ fbc, info=true) }}
        {% do _test_helper_append_to_fbc(fbc, 'new_chain') %}
        {{ log("  after:  fbc = " ~ fbc, info=true) }}

        {% set test1_passed = (fbc == ['existing', 'new_chain']) %}
        {% if test1_passed %}
            {{ log("  PASS — caller's local list was widened in place", info=true) }}
        {% else %}
            {{ log("  FAIL — Jinja list-by-reference contract broken; apply_metrics_chain_presence_detection no longer works as intended", info=true) }}
        {% endif %}
        {% do results.append({"test": "list_by_reference_mutation", "passed": test1_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 2: starting from empty list still mutates ----- #}
        {{ log("TEST 2: empty initial list — appends accumulate", info=true) }}
        {{ log("-" * 80, info=true) }}
        {% set fbc2 = [] %}
        {% do _test_helper_append_to_fbc(fbc2, 'a') %}
        {% do _test_helper_append_to_fbc(fbc2, 'b') %}
        {{ log("  after two appends: fbc2 = " ~ fbc2, info=true) }}
        {% set test2_passed = (fbc2 == ['a', 'b']) %}
        {% if test2_passed %}
            {{ log("  PASS — accumulating appends propagate", info=true) }}
        {% else %}
            {{ log("  FAIL", info=true) }}
        {% endif %}
        {% do results.append({"test": "accumulating_appends", "passed": test2_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 3: anti-pattern — require_string_list returns NEW list ----- #}
        {#- If a future contributor calls require_string_list inside a macro that
            relies on in-place mutation, .append() on the returned list will NOT
            propagate to the caller. This test asserts that anti-pattern. -#}
        {{ log("TEST 3: ANTI-PATTERN — require_string_list returns NEW list (no propagation)", info=true) }}
        {{ log("-" * 80, info=true) }}
        {% set fbc3 = ['original'] %}
        {{ log("  before: fbc3 = " ~ fbc3, info=true) }}
        {% do _test_helper_normalize_then_append(fbc3, 'should_not_propagate') %}
        {{ log("  after:  fbc3 = " ~ fbc3, info=true) }}
        {% set test3_passed = (fbc3 == ['original']) %}
        {% if test3_passed %}
            {{ log("  PASS — confirmed: calling require_string_list inside breaks mutation propagation", info=true) }}
            {{ log("  (this is the bug that apply_metrics_chain_presence_detection avoids)", info=true) }}
        {% else %}
            {{ log("  FAIL — require_string_list semantics changed; revisit mutation contract", info=true) }}
        {% endif %}
        {% do results.append({"test": "require_string_list_anti_pattern", "passed": test3_passed}) %}
        {{ log("", info=true) }}

        {# Summary #}
        {{ log("=" * 80, info=true) }}
        {% set passed_count = results | selectattr("passed", "equalto", true) | list | length %}
        {% set total_count = results | length %}

        {% if passed_count == total_count %}
            {{ log("ALL TESTS PASSED (" ~ passed_count ~ "/" ~ total_count ~ ")", info=true) }}
        {% else %}
            {{ log("SOME TESTS FAILED (" ~ passed_count ~ "/" ~ total_count ~ ")", info=true) }}
            {{ exceptions.raise_compiler_error(
                "test_apply_metrics_chain_presence_detection: " ~ (total_count - passed_count) ~ " of "
                ~ total_count ~ " test case(s) failed"
            ) }}
        {% endif %}
    {% endif %}

    {{ return("") }}
{% endmacro %}


{% macro _test_helper_append_to_fbc(fully_backfill_chains, chain_name) %}
    {#- Mirrors the production .append() pattern used inside
        apply_metrics_chain_presence_detection. -#}
    {%- do fully_backfill_chains.append(chain_name) -%}
{% endmacro %}


{% macro _test_helper_normalize_then_append(fully_backfill_chains, chain_name) %}
    {#- ANTI-PATTERN demonstration: require_string_list returns a NEW list, so
        appending to that copy does NOT propagate to the caller. This is the
        exact mistake apply_metrics_chain_presence_detection's docstring +
        in-body DO-NOT comment warns against. -#}
    {%- set fully_backfill_chains = require_string_list(fully_backfill_chains, 'fully_backfill_chains') -%}
    {%- do fully_backfill_chains.append(chain_name) -%}
{% endmacro %}
