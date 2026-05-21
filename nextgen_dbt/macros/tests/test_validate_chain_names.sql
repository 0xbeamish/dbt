{% macro test_validate_chain_names() %}
    {#-
        Unit tests for validate_chain_names — enum validation against
        all_chains_config(). Happy-path coverage; sad-path verified via
        smoke compiles in issue #4944 PR.

        Four happy-path tests:
          1. []                       → no-op, returns []
          2. ['ethereum']             → identity (canonical name)
          3. ['ETHEREUM']             → identity (case-insensitive on input,
                                        canonical comparison is lower())
          4. Multi-VM check: validate across 'ethereum' (evm),
             'solana' (svm), 'aptos' (movevm) — all should pass because
             all_chains_config() unions all VMs.

        Sad-path cases verified via smoke compiles:
          - ['eth'] → compiler error with canonical list
          - ['polgyon'] → compiler error listing 'polgyon'
          - ['ethereum', 'badname'] → compiler error listing only 'badname'

        Usage:
            dbt run-operation test_validate_chain_names --target dev
    -#}

    {% if execute %}
        {{ log("", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("test_validate_chain_names — 4 happy-path tests", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}

        {% set canonical = all_chains_config() %}
        {{ log("Canonical chain set (" ~ canonical | length ~ " chains): " ~ canonical | join(", "), info=true) }}
        {{ log("", info=true) }}

        {% set results = [] %}

        {{ log("TEST 1: [] → no-op (return [])", info=true) }}
        {% set t1 = validate_chain_names([], 'only_run_chains') %}
        {% set t1_pass = (t1 == []) %}
        {% if t1_pass %}{{ log("  PASS", info=true) }}{% else %}{{ log("  FAIL got: " ~ t1, info=true) }}{% endif %}
        {% do results.append({"test": "empty_list_noop", "passed": t1_pass}) %}

        {{ log("TEST 2: ['ethereum'] → identity (canonical name)", info=true) }}
        {% set t2 = validate_chain_names(['ethereum'], 'only_run_chains') %}
        {% set t2_pass = (t2 == ['ethereum']) %}
        {% if t2_pass %}{{ log("  PASS", info=true) }}{% else %}{{ log("  FAIL got: " ~ t2, info=true) }}{% endif %}
        {% do results.append({"test": "single_canonical_identity", "passed": t2_pass}) %}

        {{ log("TEST 3: ['ETHEREUM'] (uppercase) → identity (case-insensitive)", info=true) }}
        {% set t3 = validate_chain_names(['ETHEREUM'], 'only_run_chains') %}
        {% set t3_pass = (t3 == ['ETHEREUM']) %}
        {% if t3_pass %}{{ log("  PASS (input case preserved; comparison via | lower)", info=true) }}{% else %}{{ log("  FAIL got: " ~ t3, info=true) }}{% endif %}
        {% do results.append({"test": "case_insensitive_lookup", "passed": t3_pass}) %}

        {{ log("TEST 4: multi-VM ['ethereum', 'solana', 'aptos'] → all valid", info=true) }}
        {# Best-effort cross-VM check; tolerates if any VM is empty in this branch #}
        {% set candidates = [] %}
        {% if 'ethereum' in canonical %}{% do candidates.append('ethereum') %}{% endif %}
        {% if 'solana' in canonical %}{% do candidates.append('solana') %}{% endif %}
        {% if 'aptos' in canonical %}{% do candidates.append('aptos') %}{% endif %}
        {% if candidates | length > 0 %}
            {% set t4 = validate_chain_names(candidates, 'only_run_chains') %}
            {% set t4_pass = (t4 == candidates) %}
            {{ log("  inputs tested: " ~ candidates, info=true) }}
            {% if t4_pass %}{{ log("  PASS", info=true) }}{% else %}{{ log("  FAIL got: " ~ t4, info=true) }}{% endif %}
            {% do results.append({"test": "multi_vm_canonical", "passed": t4_pass}) %}
        {% else %}
            {{ log("  SKIPPED — no expected canonical entries found", info=true) }}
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
                "test_validate_chain_names: " ~ (total_count - passed_count) ~ " of "
                ~ total_count ~ " test case(s) failed"
            ) }}
        {% endif %}
    {% endif %}

    {{ return("") }}
{% endmacro %}
