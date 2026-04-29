{% macro test_classify_labeled_transfer_type() %}
    {#-
        Unit tests for classify_labeled_transfer_type — the macro that emits the
        labeled_transfer_type CASE expression read by the labeled views (and through
        them, every metrics-mart cube).

        Mirrors the test_build_chain_in_clause / test_chain_date_range_pred_filter
        convention: dbt run-operation entrypoint, wrapped in `{% if execute %}`,
        raises compiler_error on any failure so CI + local runs break loud.

        Tests are SQL-shape assertions on the rendered macro output. Direct
        behavior unit tests would require synthetic dim rows in Snowflake; the
        shape tests catch the column-class regressions that motivated this file
        (see Bolton's 2026-04-28 deep-dive — the original macro read
        `artemis_category_id = 'cex'` for three branches, but `cex` is at
        `artemis_sub_category_id` in the dim taxonomy, parent `cefi`. All three
        CEX branches were unreachable; ETH p2p inflated +20%).

        Eight cases — one per CASE branch where the column-class matters:

          1-3. CEX deposit / withdrawal / internal — must read
               `artemis_sub_category_id` (NOT `artemis_category_id`).
          4.   Bridge transfer — must read `artemis_category_id` (top-level).
          5-7. DeFi deposit / withdrawal / internal — must read
               `artemis_category_id` (top-level).
          8.   Macro emits all 14 expected labels (mint, burn, cex_*, defi_*,
               bridge_transfer, p2p, contract_to_*, wallet_to_contract,
               uncategorized) — fail-loud if a branch is removed or renamed.

        Usage:
            dbt run-operation test_classify_labeled_transfer_type --target dev
    -#}

    {% if execute %}
        {{ log("", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("test_classify_labeled_transfer_type — 8 unit tests", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}

        {% set sql = classify_labeled_transfer_type() %}
        {% set results = [] %}

        {# ----- Test 1: cex_deposit branch reads artemis_sub_category_id ----- #}
        {{ log("TEST 1: cex_deposit branch reads artemis_sub_category_id (NOT artemis_category_id)", info=true) }}
        {{ log("-" * 80, info=true) }}

        {#- Match the cex_deposit branch shape: from_wallet AND to.artemis_sub_category_id = 'cex'.
            We assert both that the sub_category_id column appears AND that the broken
            artemis_category_id = 'cex' shape does NOT appear anywhere in the SQL. -#}
        {% set has_correct_cex_deposit = "coalesce(tl.artemis_sub_category_id, '') = 'cex'\n        then 'cex_deposit'" in sql %}
        {% set has_broken_cex_anywhere = "artemis_category_id, '') = 'cex'" in sql %}

        {{ log("  has_correct_cex_deposit: " ~ has_correct_cex_deposit, info=true) }}
        {{ log("  has_broken_cex_anywhere: " ~ has_broken_cex_anywhere, info=true) }}

        {% set test1_passed = (has_correct_cex_deposit and not has_broken_cex_anywhere) %}
        {% if test1_passed %}
            {{ log("  PASS — cex_deposit reads sub_category_id; no stale category_id='cex' anywhere", info=true) }}
        {% else %}
            {{ log("  FAIL — Bolton's 2026-04-28 bug regressed: a CEX branch reads artemis_category_id", info=true) }}
        {% endif %}
        {% do results.append({"test": "cex_deposit_uses_sub_category_id", "passed": test1_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 2: cex_withdrawal branch reads artemis_sub_category_id ----- #}
        {{ log("TEST 2: cex_withdrawal branch reads artemis_sub_category_id", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set has_correct_cex_withdrawal = "coalesce(fl.artemis_sub_category_id, '') = 'cex' and coalesce(tl.is_wallet, true)" in sql %}

        {{ log("  has_correct_cex_withdrawal: " ~ has_correct_cex_withdrawal, info=true) }}

        {% set test2_passed = has_correct_cex_withdrawal %}
        {% if test2_passed %}
            {{ log("  PASS — cex_withdrawal reads sub_category_id", info=true) }}
        {% else %}
            {{ log("  FAIL — cex_withdrawal column-class regression", info=true) }}
        {% endif %}
        {% do results.append({"test": "cex_withdrawal_uses_sub_category_id", "passed": test2_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 3: cex_internal branch reads artemis_sub_category_id on BOTH sides ----- #}
        {{ log("TEST 3: cex_internal branch reads artemis_sub_category_id on both sides", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set has_correct_cex_internal = "coalesce(fl.artemis_sub_category_id, '') = 'cex' and coalesce(tl.artemis_sub_category_id, '') = 'cex'" in sql %}

        {{ log("  has_correct_cex_internal: " ~ has_correct_cex_internal, info=true) }}

        {% set test3_passed = has_correct_cex_internal %}
        {% if test3_passed %}
            {{ log("  PASS — cex_internal reads sub_category_id on both sides", info=true) }}
        {% else %}
            {{ log("  FAIL — cex_internal column-class regression", info=true) }}
        {% endif %}
        {% do results.append({"test": "cex_internal_uses_sub_category_id_both_sides", "passed": test3_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 4: bridge_transfer reads artemis_category_id (TOP-LEVEL) ----- #}
        {{ log("TEST 4: bridge_transfer reads artemis_category_id (bridge IS at top level)", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set has_correct_bridge = "coalesce(fl.artemis_category_id, '') = 'bridge' or coalesce(tl.artemis_category_id, '') = 'bridge'" in sql %}

        {{ log("  has_correct_bridge: " ~ has_correct_bridge, info=true) }}

        {% set test4_passed = has_correct_bridge %}
        {% if test4_passed %}
            {{ log("  PASS — bridge_transfer correctly reads top-level artemis_category_id", info=true) }}
        {% else %}
            {{ log("  FAIL — bridge_transfer broken (was at top-level, may have regressed)", info=true) }}
        {% endif %}
        {% do results.append({"test": "bridge_transfer_uses_category_id", "passed": test4_passed}) %}
        {{ log("", info=true) }}

        {# ----- Test 5-7: defi_deposit / defi_withdrawal / defi_internal read artemis_category_id ----- #}
        {{ log("TEST 5-7: defi_* branches read artemis_category_id (defi IS at top level)", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set has_defi_deposit = "coalesce(tl.artemis_category_id, '') = 'defi'\n        then 'defi_deposit'" in sql %}
        {% set has_defi_withdrawal = "coalesce(fl.artemis_category_id, '') = 'defi' and coalesce(tl.is_wallet, true)\n        then 'defi_withdrawal'" in sql %}
        {% set has_defi_internal = "coalesce(fl.artemis_category_id, '') = 'defi' and coalesce(tl.artemis_category_id, '') = 'defi'\n        then 'defi_internal'" in sql %}

        {{ log("  has_defi_deposit:    " ~ has_defi_deposit, info=true) }}
        {{ log("  has_defi_withdrawal: " ~ has_defi_withdrawal, info=true) }}
        {{ log("  has_defi_internal:   " ~ has_defi_internal, info=true) }}

        {% set defi_branches_correct = (has_defi_deposit and has_defi_withdrawal and has_defi_internal) %}
        {% if defi_branches_correct %}
            {{ log("  PASS — all 3 defi_* branches read top-level artemis_category_id", info=true) }}
        {% else %}
            {{ log("  FAIL — at least one defi_* branch column-class regression", info=true) }}
        {% endif %}
        {% do results.append({"test": "defi_branches_use_category_id", "passed": defi_branches_correct}) %}
        {{ log("", info=true) }}

        {# ----- Test 8: macro emits all 14 expected labels ----- #}
        {{ log("TEST 8: macro emits all 14 expected labels (no branch removed/renamed)", info=true) }}
        {{ log("-" * 80, info=true) }}

        {% set expected_labels = [
            'mint', 'burn',
            'cex_deposit', 'cex_withdrawal', 'cex_internal',
            'bridge_transfer',
            'defi_deposit', 'defi_withdrawal', 'defi_internal',
            'p2p',
            'contract_to_contract', 'wallet_to_contract', 'contract_to_wallet',
            'uncategorized'
        ] %}
        {% set missing_labels = [] %}
        {% for label in expected_labels %}
            {%- if "'" ~ label ~ "'" not in sql -%}
                {%- do missing_labels.append(label) -%}
            {%- endif -%}
        {% endfor %}

        {{ log("  expected: 14 labels", info=true) }}
        {{ log("  missing:  " ~ missing_labels, info=true) }}

        {% set test8_passed = (missing_labels | length == 0) %}
        {% if test8_passed %}
            {{ log("  PASS — all 14 labels present in emitted SQL", info=true) }}
        {% else %}
            {{ log("  FAIL — " ~ (missing_labels | length) ~ " label(s) missing from macro output", info=true) }}
        {% endif %}
        {% do results.append({"test": "all_14_labels_emitted", "passed": test8_passed}) %}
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
                "test_classify_labeled_transfer_type: " ~ (total_count - passed_count) ~ " of "
                ~ total_count ~ " test case(s) failed — see log above"
            ) }}
        {% endif %}
    {% endif %}

    {{ return("") }}
{% endmacro %}
