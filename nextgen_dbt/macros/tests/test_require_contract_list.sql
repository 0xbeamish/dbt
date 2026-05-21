{% macro test_require_contract_list() %}
    {#-
        Unit tests for require_contract_list — sibling of require_chain_list
        for fully_backfill_contracts. Same shape contract, contract-flavored
        error messages.

        Five happy-path + edge cases:
          1. none                                  → []
          2. ''  (empty string)                    → []
          3. []                                    → []
          4. ['0xa0b86991...']                     → identity
          5. ['0xdac17f...', '0xa0b86991...']      → identity

        Sad-path cases verified via smoke compiles (issue #4944 PR):
          - bare string '0xa0b86991...' → compiler error
          - mapping {'0xa0b...': true} → compiler error
          - non-sequence (e.g. int)    → compiler error

        Usage:
            dbt run-operation test_require_contract_list --target dev
    -#}

    {% if execute %}
        {{ log("", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("test_require_contract_list — 5 happy-path tests", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}

        {% set results = [] %}

        {{ log("TEST 1: none → []", info=true) }}
        {% set t1 = require_contract_list(none, 'fully_backfill_contracts') %}
        {% set t1_pass = (t1 == []) %}
        {% if t1_pass %}{{ log("  PASS", info=true) }}{% else %}{{ log("  FAIL got: " ~ t1, info=true) }}{% endif %}
        {% do results.append({"test": "none_to_empty", "passed": t1_pass}) %}

        {{ log("TEST 2: '' → []", info=true) }}
        {% set t2 = require_contract_list('', 'fully_backfill_contracts') %}
        {% set t2_pass = (t2 == []) %}
        {% if t2_pass %}{{ log("  PASS", info=true) }}{% else %}{{ log("  FAIL got: " ~ t2, info=true) }}{% endif %}
        {% do results.append({"test": "empty_string_to_empty", "passed": t2_pass}) %}

        {{ log("TEST 3: [] → []", info=true) }}
        {% set t3 = require_contract_list([], 'fully_backfill_contracts') %}
        {% set t3_pass = (t3 == []) %}
        {% if t3_pass %}{{ log("  PASS", info=true) }}{% else %}{{ log("  FAIL got: " ~ t3, info=true) }}{% endif %}
        {% do results.append({"test": "empty_list_passthrough", "passed": t3_pass}) %}

        {{ log("TEST 4: single contract address → identity", info=true) }}
        {% set t4 = require_contract_list(['0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48'], 'fully_backfill_contracts') %}
        {% set t4_pass = (t4 == ['0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48']) %}
        {% if t4_pass %}{{ log("  PASS", info=true) }}{% else %}{{ log("  FAIL got: " ~ t4, info=true) }}{% endif %}
        {% do results.append({"test": "single_contract_identity", "passed": t4_pass}) %}

        {{ log("TEST 5: multi-contract list → identity", info=true) }}
        {% set t5 = require_contract_list(['0xdac17f958d2ee523a2206206994597c13d831ec7', '0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48'], 'fully_backfill_contracts') %}
        {% set t5_pass = (t5 == ['0xdac17f958d2ee523a2206206994597c13d831ec7', '0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48']) %}
        {% if t5_pass %}{{ log("  PASS", info=true) }}{% else %}{{ log("  FAIL got: " ~ t5, info=true) }}{% endif %}
        {% do results.append({"test": "multi_contract_identity", "passed": t5_pass}) %}

        {# Summary #}
        {{ log("", info=true) }}
        {{ log("=" * 80, info=true) }}
        {% set passed_count = results | selectattr("passed", "equalto", true) | list | length %}
        {% set total_count = results | length %}

        {% if passed_count == total_count %}
            {{ log("ALL TESTS PASSED (" ~ passed_count ~ "/" ~ total_count ~ ")", info=true) }}
        {% else %}
            {{ log("SOME TESTS FAILED (" ~ passed_count ~ "/" ~ total_count ~ ")", info=true) }}
            {{ exceptions.raise_compiler_error(
                "test_require_contract_list: " ~ (total_count - passed_count) ~ " of "
                ~ total_count ~ " test case(s) failed"
            ) }}
        {% endif %}
    {% endif %}

    {{ return("") }}
{% endmacro %}
