{% macro test_chain_date_range_pred_filter() %}
    {#-
        Unit tests for build_chain_date_range_pred_filter — Phase 1.0 macro.

        Six cases (three required in the plan spec + two half-bounded-variant cases added
        via PR #3918 review N2 + one full-refresh-passthrough case added via claude[bot]
        review bot-3):
          1. Mode A (no start/end): output matches
             build_chain_date_pred_filter(lookback_days=7, fully_backfill_chains=['ethereum'])
             baseline — regression safety for the delegation path.
          2. Mode C (start + end, chains=[]): bare BETWEEN predicate,
             dbt_internal_dest.block_date BETWEEN '2024-01-01' AND '2024-07-01'.
          3. Mode C + chains (start + end + chains): bounded BETWEEN combined with
             AND chain IN (...) partition pruning.
          4. Mode C + chains, start-only (start + chains, end=none): (>=) AND chain IN (...).
          5. Mode C end-only (end only, chains=[]): bare <= predicate.
          6. Mode A full-refresh passthrough (lookback_days=none, no other args): output is
             exact string '1=1' — matches build_chain_date_pred_filter's full-refresh branch.

        Raise-path validations (reversed-range from PR #3918 review N4 + date_column
        rejection from claude[bot] review bot-5) are NOT unit-tested here — raising a
        compiler error from inside a run-operation macro and catching it for assertion
        doesn't fit the test-macro convention (Jinja can't try/catch
        exceptions.raise_compiler_error). The macro's validations fire at parse time on any
        invocation — real callers exercise them. Verified manually:
          dbt run-operation build_chain_date_range_pred_filter \\
            --args '{"lookback_days": 7, "start_date": "2024-07-01", "end_date": "2024-01-01"}'
          → raises: "start_date ('2024-07-01') is after end_date ('2024-01-01')..."

          dbt run-operation build_chain_date_range_pred_filter \\
            --args '{"lookback_days": 7, "date_column": "block_date OR 1=1--"}'
          → raises: "date_column must be a valid SQL identifier..."

        Raises compiler error if any unit test fails, so CI + local runs break loud.

        Usage:
            dbt run-operation test_chain_date_range_pred_filter
    -#}

    {% if execute %}
        {{ log("", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("test_chain_date_range_pred_filter — 6 unit tests", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}

        {% set results = [] %}

        {# ----- Test 1: Mode A — start=none, end=none (lookback passthrough) ----- #}
        {{ log("TEST 1: Mode A — start_date=none, end_date=none (lookback passthrough)", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_mode_a = build_chain_date_range_pred_filter(
            lookback_days=7,
            chains=['ethereum']
        ) %}
        {% set expected_mode_a = build_chain_date_pred_filter(7, fully_backfill_chains=['ethereum']) %}

        {{ log("  actual:   " ~ actual_mode_a, info=true) }}
        {{ log("  expected: " ~ expected_mode_a, info=true) }}

        {% set test1_passed = (actual_mode_a == expected_mode_a) %}
        {% if test1_passed %}
            {{ log("  ✅ PASS — Mode A output matches build_chain_date_pred_filter baseline", info=true) }}
        {% else %}
            {{ log("  ❌ FAIL — Mode A output does not match baseline", info=true) }}
        {% endif %}
        {% do results.append({"test": "mode_a_lookback_passthrough", "passed": test1_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 2: Mode C — start + end, chains=[] ----- #}
        {{ log("TEST 2: Mode C — start + end only, chains=[]", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_mode_c = build_chain_date_range_pred_filter(
            lookback_days=7,
            chains=[],
            start_date='2024-01-01',
            end_date='2024-07-01'
        ) %}
        {% set expected_mode_c = "dbt_internal_dest.block_date BETWEEN '2024-01-01' AND '2024-07-01'" %}

        {{ log("  actual:   " ~ actual_mode_c, info=true) }}
        {{ log("  expected: " ~ expected_mode_c, info=true) }}

        {% set test2_passed = (actual_mode_c == expected_mode_c) %}
        {% if test2_passed %}
            {{ log("  ✅ PASS — bounded BETWEEN predicate", info=true) }}
        {% else %}
            {{ log("  ❌ FAIL — Mode C output does not match expected BETWEEN form", info=true) }}
        {% endif %}
        {% do results.append({"test": "mode_c_bounded_range_only", "passed": test2_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 3: Mode C + chains ----- #}
        {{ log("TEST 3: Mode C + chains — start + end + chains=['ethereum', 'polygon']", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_mode_c_chains = build_chain_date_range_pred_filter(
            lookback_days=7,
            chains=['ethereum', 'polygon'],
            start_date='2024-01-01',
            end_date='2024-07-01'
        ) %}
        {% set expected_mode_c_chains = "(dbt_internal_dest.block_date BETWEEN '2024-01-01' AND '2024-07-01') AND dbt_internal_dest.chain IN ('ethereum', 'polygon')" %}

        {{ log("  actual:   " ~ actual_mode_c_chains, info=true) }}
        {{ log("  expected: " ~ expected_mode_c_chains, info=true) }}

        {% set test3_passed = (actual_mode_c_chains == expected_mode_c_chains) %}
        {% if test3_passed %}
            {{ log("  ✅ PASS — bounded BETWEEN + chain IN partition pruning", info=true) }}
        {% else %}
            {{ log("  ❌ FAIL — Mode C + chains output does not match expected form", info=true) }}
        {% endif %}
        {% do results.append({"test": "mode_c_bounded_range_plus_chains", "passed": test3_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 4: Mode C half-bounded — start-only + chains ----- #}
        {{ log("TEST 4: Mode C half-bounded — start_date='2024-01-01', end_date=none, chains=['ethereum']", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_start_only = build_chain_date_range_pred_filter(
            lookback_days=7,
            chains=['ethereum'],
            start_date='2024-01-01'
        ) %}
        {% set expected_start_only = "(dbt_internal_dest.block_date >= '2024-01-01') AND dbt_internal_dest.chain IN ('ethereum')" %}

        {{ log("  actual:   " ~ actual_start_only, info=true) }}
        {{ log("  expected: " ~ expected_start_only, info=true) }}

        {% set test4_passed = (actual_start_only == expected_start_only) %}
        {% if test4_passed %}
            {{ log("  ✅ PASS — start-only (>=) + chain IN partition pruning", info=true) }}
        {% else %}
            {{ log("  ❌ FAIL — Mode C start-only + chains output mismatch", info=true) }}
        {% endif %}
        {% do results.append({"test": "mode_c_start_only_plus_chains", "passed": test4_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 5: Mode C half-bounded — end-only, chains=[] ----- #}
        {{ log("TEST 5: Mode C half-bounded — start_date=none, end_date='2024-07-01', chains=[]", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_end_only = build_chain_date_range_pred_filter(
            lookback_days=7,
            chains=[],
            end_date='2024-07-01'
        ) %}
        {% set expected_end_only = "dbt_internal_dest.block_date <= '2024-07-01'" %}

        {{ log("  actual:   " ~ actual_end_only, info=true) }}
        {{ log("  expected: " ~ expected_end_only, info=true) }}

        {% set test5_passed = (actual_end_only == expected_end_only) %}
        {% if test5_passed %}
            {{ log("  ✅ PASS — bare end-only (<=) predicate", info=true) }}
        {% else %}
            {{ log("  ❌ FAIL — Mode C end-only output mismatch", info=true) }}
        {% endif %}
        {% do results.append({"test": "mode_c_end_only_no_chains", "passed": test5_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 6: Mode A full-refresh passthrough — lookback_days=none ----- #}
        {{ log("TEST 6: Mode A full-refresh passthrough — lookback_days=none", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_full_refresh = build_chain_date_range_pred_filter(lookback_days=none) %}
        {% set expected_full_refresh = "1=1" %}

        {{ log("  actual:   " ~ actual_full_refresh, info=true) }}
        {{ log("  expected: " ~ expected_full_refresh, info=true) }}

        {% set test6_passed = (actual_full_refresh == expected_full_refresh) %}
        {% if test6_passed %}
            {{ log("  ✅ PASS — Mode A passes through to build_chain_date_pred_filter '1=1' branch", info=true) }}
        {% else %}
            {{ log("  ❌ FAIL — Mode A full-refresh passthrough did not return exact '1=1'", info=true) }}
        {% endif %}
        {% do results.append({"test": "mode_a_full_refresh_passthrough", "passed": test6_passed}) %}
        {{ log("", info=true) }}

        {# ----- Summary ----- #}
        {{ log("=" * 80, info=true) }}
        {{ log("SUMMARY", info=true) }}
        {{ log("=" * 80, info=true) }}

        {% set passed_count = results | selectattr("passed", "equalto", true) | list | length %}
        {% set total_count = results | length %}

        {% for r in results %}
            {% if r.passed %}
                {{ log("  ✅ " ~ r.test ~ ": PASSED", info=true) }}
            {% else %}
                {{ log("  ❌ " ~ r.test ~ ": FAILED", info=true) }}
            {% endif %}
        {% endfor %}
        {{ log("", info=true) }}

        {% if passed_count == total_count %}
            {{ log("🎉 ALL TESTS PASSED (" ~ passed_count ~ "/" ~ total_count ~ ")", info=true) }}
            {{ log("", info=true) }}
        {% else %}
            {{ log("⚠️  SOME TESTS FAILED (" ~ passed_count ~ "/" ~ total_count ~ " passed)", info=true) }}
            {{ log("", info=true) }}
            {{ exceptions.raise_compiler_error(
                "test_chain_date_range_pred_filter: " ~ (total_count - passed_count) ~ " of "
                ~ total_count ~ " test case(s) failed — see log above"
            ) }}
        {% endif %}
    {% endif %}

    {{ return("") }}
{% endmacro %}
