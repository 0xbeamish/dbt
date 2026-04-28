{% macro test_chain_date_range_pred_filter() %}
    {#-
        Unit tests for build_chain_date_range_pred_filter — Phase 1.0 macro.

        Ten cases (original six + two from H1 deprecation refactor + two added in Path A
        for the `date_column` parameter passthrough on the Mode A delegation path):
          1. Mode A (no start/end): output matches
             build_chain_date_pred_filter(lookback_days=7, fully_backfill_chains=['ethereum'])
             baseline — regression safety for the delegation path.
          2. Mode C (start + end, no chains): bare BETWEEN predicate,
             dbt_internal_dest.block_date BETWEEN '2024-01-01' AND '2024-07-01'.
          3. Mode C + only_run_chains (start + end + only_run_chains): bounded BETWEEN
             combined with AND chain IN (...) partition pruning.
          4. Mode C + only_run_chains, start-only (start + only_run_chains, end=none):
             (>=) AND chain IN (...).
          5. Mode C end-only (end only, no chains): bare <= predicate.
          6. Mode A full-refresh passthrough (lookback_days=none, no other args): output is
             exact string '1=1' — matches build_chain_date_pred_filter's full-refresh branch.
          7. Mode A + only_run_chains: lookback OR-list wrapped with AND chain IN (...)
             — verifies the AND-wrap delegation path through build_chain_date_pred_filter.
          8. Mode C + fully_backfill_chains: bounded BETWEEN OR-extended with chain IN (...)
             force-backfill clause — symmetric with Mode A.
          9. Mode A + date_column='week_start_date': lookback predicate references
             week_start_date instead of the default block_date — verifies the Path A
             date_column passthrough into build_chain_date_pred_filter (closes #4080
             rollup-cube hardcoded-block_date footgun).
         10. Mode A + date_column + only_run_chains: rollup-cube shape end-to-end —
             week_start_date lookback + AND chain IN (...) partition pruning. Confirms
             rollups can chain-scope without emitting the wrong date column.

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
        {{ log("test_chain_date_range_pred_filter — 10 unit tests", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}

        {% set results = [] %}

        {# ----- Test 1: Mode A — start=none, end=none (lookback passthrough) ----- #}
        {{ log("TEST 1: Mode A — start_date=none, end_date=none (lookback passthrough)", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_mode_a = build_chain_date_range_pred_filter(
            lookback_days=7,
            fully_backfill_chains=['ethereum']
        ) %}
        {% set expected_mode_a = build_chain_date_pred_filter(7, fully_backfill_chains=['ethereum']) %}

        {{ log("  actual:   " ~ actual_mode_a, info=true) }}
        {{ log("  expected: " ~ expected_mode_a, info=true) }}

        {% set test1_passed = (actual_mode_a == expected_mode_a) %}
        {% if test1_passed %}
            {{ log("  PASS — Mode A output matches build_chain_date_pred_filter baseline", info=true) }}
        {% else %}
            {{ log("  FAIL — Mode A output does not match baseline", info=true) }}
        {% endif %}
        {% do results.append({"test": "mode_a_lookback_passthrough", "passed": test1_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 2: Mode C — start + end, no chain args ----- #}
        {{ log("TEST 2: Mode C — start + end only, no chain args", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_mode_c = build_chain_date_range_pred_filter(
            lookback_days=7,
            start_date='2024-01-01',
            end_date='2024-07-01'
        ) %}
        {% set expected_mode_c = "dbt_internal_dest.block_date BETWEEN '2024-01-01' AND '2024-07-01'" %}

        {{ log("  actual:   " ~ actual_mode_c, info=true) }}
        {{ log("  expected: " ~ expected_mode_c, info=true) }}

        {% set test2_passed = (actual_mode_c == expected_mode_c) %}
        {% if test2_passed %}
            {{ log("  PASS — bounded BETWEEN predicate", info=true) }}
        {% else %}
            {{ log("  FAIL — Mode C output does not match expected BETWEEN form", info=true) }}
        {% endif %}
        {% do results.append({"test": "mode_c_bounded_range_only", "passed": test2_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 3: Mode C + only_run_chains ----- #}
        {{ log("TEST 3: Mode C + only_run_chains — start + end + only_run_chains=['ethereum', 'polygon']", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_mode_c_chains = build_chain_date_range_pred_filter(
            lookback_days=7,
            only_run_chains=['ethereum', 'polygon'],
            start_date='2024-01-01',
            end_date='2024-07-01'
        ) %}
        {% set expected_mode_c_chains = "(dbt_internal_dest.block_date BETWEEN '2024-01-01' AND '2024-07-01') AND LOWER(dbt_internal_dest.chain) IN ('ethereum', 'polygon')" %}

        {{ log("  actual:   " ~ actual_mode_c_chains, info=true) }}
        {{ log("  expected: " ~ expected_mode_c_chains, info=true) }}

        {% set test3_passed = (actual_mode_c_chains == expected_mode_c_chains) %}
        {% if test3_passed %}
            {{ log("  PASS — bounded BETWEEN + chain IN partition pruning", info=true) }}
        {% else %}
            {{ log("  FAIL — Mode C + only_run_chains output does not match expected form", info=true) }}
        {% endif %}
        {% do results.append({"test": "mode_c_bounded_range_plus_only_run_chains", "passed": test3_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 4: Mode C half-bounded — start-only + only_run_chains ----- #}
        {{ log("TEST 4: Mode C half-bounded — start_date='2024-01-01', end_date=none, only_run_chains=['ethereum']", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_start_only = build_chain_date_range_pred_filter(
            lookback_days=7,
            only_run_chains=['ethereum'],
            start_date='2024-01-01'
        ) %}
        {% set expected_start_only = "(dbt_internal_dest.block_date >= '2024-01-01') AND LOWER(dbt_internal_dest.chain) IN ('ethereum')" %}

        {{ log("  actual:   " ~ actual_start_only, info=true) }}
        {{ log("  expected: " ~ expected_start_only, info=true) }}

        {% set test4_passed = (actual_start_only == expected_start_only) %}
        {% if test4_passed %}
            {{ log("  PASS — start-only (>=) + chain IN partition pruning", info=true) }}
        {% else %}
            {{ log("  FAIL — Mode C start-only + only_run_chains output mismatch", info=true) }}
        {% endif %}
        {% do results.append({"test": "mode_c_start_only_plus_only_run_chains", "passed": test4_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 5: Mode C half-bounded — end-only, no chain args ----- #}
        {{ log("TEST 5: Mode C half-bounded — start_date=none, end_date='2024-07-01', no chain args", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_end_only = build_chain_date_range_pred_filter(
            lookback_days=7,
            end_date='2024-07-01'
        ) %}
        {% set expected_end_only = "dbt_internal_dest.block_date <= '2024-07-01'" %}

        {{ log("  actual:   " ~ actual_end_only, info=true) }}
        {{ log("  expected: " ~ expected_end_only, info=true) }}

        {% set test5_passed = (actual_end_only == expected_end_only) %}
        {% if test5_passed %}
            {{ log("  PASS — bare end-only (<=) predicate", info=true) }}
        {% else %}
            {{ log("  FAIL — Mode C end-only output mismatch", info=true) }}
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
            {{ log("  PASS — Mode A passes through to build_chain_date_pred_filter '1=1' branch", info=true) }}
        {% else %}
            {{ log("  FAIL — Mode A full-refresh passthrough did not return exact '1=1'", info=true) }}
        {% endif %}
        {% do results.append({"test": "mode_a_full_refresh_passthrough", "passed": test6_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 7: Mode A + only_run_chains (H1 refactor — verify AND-wrap delegation) ----- #}
        {{ log("TEST 7: Mode A + only_run_chains — verify AND-wrap delegation through baseline", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_mode_a_only_run = build_chain_date_range_pred_filter(
            lookback_days=7,
            only_run_chains=['ethereum']
        ) %}
        {% set expected_mode_a_only_run = build_chain_date_pred_filter(7, only_run_chains=['ethereum']) %}

        {{ log("  actual:   " ~ actual_mode_a_only_run, info=true) }}
        {{ log("  expected: " ~ expected_mode_a_only_run, info=true) }}

        {% set test7_passed = (actual_mode_a_only_run == expected_mode_a_only_run) %}
        {% if test7_passed %}
            {{ log("  PASS — Mode A only_run_chains forwards through to baseline AND-wrap path", info=true) }}
        {% else %}
            {{ log("  FAIL — Mode A only_run_chains delegation mismatch", info=true) }}
        {% endif %}
        {% do results.append({"test": "mode_a_only_run_chains_delegation", "passed": test7_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 8: Mode C + fully_backfill_chains (H1 refactor — verify OR-clause widening) ----- #}
        {{ log("TEST 8: Mode C + fully_backfill_chains — verify OR-clause widening symmetry", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_mode_c_fb = build_chain_date_range_pred_filter(
            lookback_days=7,
            fully_backfill_chains=['ethereum'],
            start_date='2024-01-01',
            end_date='2024-07-01'
        ) %}
        {# Outer parens are mandatory to prevent caller's AND-binding from cutting between our OR
           via SQL precedence (Porter review #4081). The bridge variant adds its own outer parens,
           so direct vs bridge callers both produce a fully self-contained predicate. #}
        {% set expected_mode_c_fb = "((dbt_internal_dest.block_date BETWEEN '2024-01-01' AND '2024-07-01') OR LOWER(dbt_internal_dest.chain) IN ('ethereum'))" %}

        {{ log("  actual:   " ~ actual_mode_c_fb, info=true) }}
        {{ log("  expected: " ~ expected_mode_c_fb, info=true) }}

        {% set test8_passed = (actual_mode_c_fb == expected_mode_c_fb) %}
        {% if test8_passed %}
            {{ log("  PASS — Mode C fully_backfill_chains OR-extends the bounded range", info=true) }}
        {% else %}
            {{ log("  FAIL — Mode C fully_backfill_chains output mismatch", info=true) }}
        {% endif %}
        {% do results.append({"test": "mode_c_fully_backfill_chains_or_widening", "passed": test8_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 9: Mode A + date_column='week_start_date' (Path A — closes #4080) ----- #}
        {{ log("TEST 9: Mode A + date_column='week_start_date' — verify rollup-cube date_column passthrough", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_mode_a_dc = build_chain_date_range_pred_filter(
            lookback_days=49,
            date_column='week_start_date'
        ) %}
        {% set expected_mode_a_dc = build_chain_date_pred_filter(49, date_column='week_start_date') %}

        {{ log("  actual:   " ~ actual_mode_a_dc, info=true) }}
        {{ log("  expected: " ~ expected_mode_a_dc, info=true) }}

        {% set test9_passed = (actual_mode_a_dc == expected_mode_a_dc) and ('week_start_date' in actual_mode_a_dc) and ('block_date' not in actual_mode_a_dc) %}
        {% if test9_passed %}
            {{ log("  PASS — Mode A delegation honors date_column override (no block_date leakage)", info=true) }}
        {% else %}
            {{ log("  FAIL — Mode A date_column did not propagate to delegated baseline", info=true) }}
        {% endif %}
        {% do results.append({"test": "mode_a_date_column_passthrough", "passed": test9_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 10: Mode A + date_column + only_run_chains (rollup-cube end-to-end) ----- #}
        {{ log("TEST 10: Mode A + date_column='month_start_date' + only_run_chains — rollup-cube shape", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set actual_mode_a_rollup = build_chain_date_range_pred_filter(
            lookback_days=92,
            only_run_chains=['ethereum'],
            date_column='month_start_date'
        ) %}
        {% set expected_mode_a_rollup = "(dbt_internal_dest.month_start_date >= dateadd(day, -93, sysdate()::date)) AND LOWER(dbt_internal_dest.chain) IN ('ethereum')" %}

        {{ log("  actual:   " ~ actual_mode_a_rollup, info=true) }}
        {{ log("  expected: " ~ expected_mode_a_rollup, info=true) }}

        {% set test10_passed = (actual_mode_a_rollup == expected_mode_a_rollup) %}
        {% if test10_passed %}
            {{ log("  PASS — rollup-cube shape (month_start_date + chain partition prune) renders correctly", info=true) }}
        {% else %}
            {{ log("  FAIL — rollup-cube shape mismatch", info=true) }}
        {% endif %}
        {% do results.append({"test": "mode_a_rollup_shape_e2e", "passed": test10_passed}) %}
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
                "test_chain_date_range_pred_filter: " ~ (total_count - passed_count) ~ " of "
                ~ total_count ~ " test case(s) failed — see log above"
            ) }}
        {% endif %}
    {% endif %}

    {{ return("") }}
{% endmacro %}
