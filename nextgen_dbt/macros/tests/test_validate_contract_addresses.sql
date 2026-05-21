{% macro test_validate_contract_addresses() %}
    {#-
        Unit tests for validate_contract_addresses — enum validation against
        protocol_contracts_seed.csv. Execute-only (queries the seed via
        run_query); skipped silently at parse time.

        Three happy-path tests:
          1. []                  → no-op
          2. [<known address>]   → identity (first canonical address)
          3. [<upper-case addr>] → identity (case-insensitive on input)

        Sad-path verified via smoke compile (issue #4944 PR):
          - ['0xdeadbeef0000...'] → compiler error with truncated canonical list

        Usage:
            dbt run-operation test_validate_contract_addresses --target dev
    -#}

    {% if execute %}
        {{ log("", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("test_validate_contract_addresses — 3 happy-path tests", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}

        {% set results = [] %}

        {{ log("TEST 1: [] → no-op (return [])", info=true) }}
        {% set t1 = validate_contract_addresses([], 'fully_backfill_contracts') %}
        {% set t1_pass = (t1 == []) %}
        {% if t1_pass %}{{ log("  PASS", info=true) }}{% else %}{{ log("  FAIL got: " ~ t1, info=true) }}{% endif %}
        {% do results.append({"test": "empty_list_noop", "passed": t1_pass}) %}

        {# Fetch a real canonical address from the seed to use in TEST 2 + 3 #}
        {% set sample_q %}
            SELECT LOWER(contract_address) AS addr FROM {{ ref('protocol_contracts_seed') }} LIMIT 1
        {% endset %}
        {% set sample_rows = run_query(sample_q) %}
        {% if sample_rows is none or sample_rows.columns[0].values() | list | length == 0 %}
            {{ log("  WARN — seed appears empty; skipping TESTS 2-3", info=true) }}
        {% else %}
            {% set sample_addr = sample_rows.columns[0].values() | list | first %}
            {{ log("Using sample canonical address: " ~ sample_addr, info=true) }}
            {{ log("", info=true) }}

            {{ log("TEST 2: [<known canonical address>] → identity", info=true) }}
            {% set t2 = validate_contract_addresses([sample_addr], 'fully_backfill_contracts') %}
            {% set t2_pass = (t2 == [sample_addr]) %}
            {% if t2_pass %}{{ log("  PASS", info=true) }}{% else %}{{ log("  FAIL got: " ~ t2, info=true) }}{% endif %}
            {% do results.append({"test": "known_address_identity", "passed": t2_pass}) %}

            {{ log("TEST 3: [<UPPER-cased canonical address>] → identity (case-insensitive)", info=true) }}
            {% set upper_addr = sample_addr | upper %}
            {% set t3 = validate_contract_addresses([upper_addr], 'fully_backfill_contracts') %}
            {% set t3_pass = (t3 == [upper_addr]) %}
            {% if t3_pass %}{{ log("  PASS (input case preserved; canonical comparison via | lower)", info=true) }}{% else %}{{ log("  FAIL got: " ~ t3, info=true) }}{% endif %}
            {% do results.append({"test": "case_insensitive_known_address", "passed": t3_pass}) %}
        {% endif %}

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
                "test_validate_contract_addresses: " ~ (total_count - passed_count) ~ " of "
                ~ total_count ~ " test case(s) failed"
            ) }}
        {% endif %}
    {% endif %}

    {{ return("") }}
{% endmacro %}
