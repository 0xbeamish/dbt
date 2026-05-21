{% macro validate_contract_addresses(contract_list, var_name) %}
{#-
    Validate every element of contract_list against protocol_contracts_seed.csv.
    Truncated error (count + first 10 + seed-file pointer) because the seed
    has ~487 contracts — full list is unreadable in an error message.

    Implementation choice: read seed via `ref('protocol_contracts_seed')` at
    execute time. At parse time (config blocks, on-run-start hooks), this
    macro is a no-op — Layer 1 shape check (require_contract_list) still
    applies, so bare-string misuse is caught at parse. Enum-typo misuse
    is caught at execute (`dbt run`), not at `dbt compile`.

    This asymmetry vs validate_chain_names is acceptable: parse-time contract
    validation would require a parse-time canonical helper (no `run_query`),
    which doesn't exist today. Future work tracked separately.

    Args:
      contract_list: list[str] — already shape-validated by require_contract_list.
      var_name: str — for error message.

    Returns:
      contract_list (pass-through on success); raises compiler_error otherwise.

    Usage immediately after require_contract_list:
      {% set fully_backfill_contracts = require_contract_list(var('fully_backfill_contracts', []), 'fully_backfill_contracts') %}
      {% do validate_contract_addresses(fully_backfill_contracts, 'fully_backfill_contracts') %}
-#}
{%- if contract_list | length == 0 -%}
    {%- do return(contract_list) -%}
{%- endif -%}

{%- if not execute -%}
    {%- do return(contract_list) -%}
{%- endif -%}

{%- set q -%}
    SELECT DISTINCT LOWER(contract_address) AS addr
    FROM {{ ref('protocol_contracts_seed') }}
{%- endset -%}
{%- set rows = run_query(q) -%}
{%- if rows is none -%}
    {%- do exceptions.raise_compiler_error(
        "validate_contract_addresses: run_query against protocol_contracts_seed returned no result set. "
        ~ "Ensure the seed is materialized (`dbt seed --select protocol_contracts_seed`) and the target connection is healthy."
    ) -%}
{%- endif -%}

{%- set canonical_set = rows.columns[0].values() | list -%}
{%- set canonical_lower = [] -%}
{%- for a in canonical_set -%}
    {%- do canonical_lower.append(a | lower) -%}
{%- endfor -%}

{%- set unknown = [] -%}
{%- for addr in contract_list -%}
    {%- if (addr | lower) not in canonical_lower -%}
        {%- do unknown.append(addr) -%}
    {%- endif -%}
{%- endfor -%}

{%- if unknown | length > 0 -%}
    {%- do exceptions.raise_compiler_error(
        var_name ~ " contains unknown contract address(es): " ~ (unknown | join(", "))
        ~ ". Canonical set has " ~ (canonical_lower | length | string) ~ " addresses; "
        ~ "first 10: " ~ (canonical_lower[:10] | join(", "))
        ~ ". Full list: nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv "
        ~ "(contract_address column)."
    ) -%}
{%- endif -%}

{%- do return(contract_list) -%}
{% endmacro %}
