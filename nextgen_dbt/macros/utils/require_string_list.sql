{% macro require_string_list(raw, var_name) %}
{#-
    Strict shape enforcement for all list-of-strings vars — replaces the
    former require_chain_list and require_contract_list macros. One shape
    contract for every list-typed var in the fleet: only_run_chains,
    fully_backfill_chains, fully_backfill_contracts, fully_backfill_addresses,
    fully_backfill_coingecko_ids, etc. Domain-neutral error messages.

    Why fail-loud: same Jinja character-iteration footgun as the chain/contract
    cases. A bare string passed to `for s in x` iterates over characters, so
    `IN ('f','u','l','l',...)` — zero useful matches, silent no-op. A
    compile-time error with a corrective hint catches the mistake at
    `dbt compile` instead of producing a successful-looking zero-row run.

    Branches in strict order — `is mapping` and `is string` BOTH precede
    `is sequence` because mappings and strings are sequences in Jinja2:

      none                  → []  (var unset)
      ''  (empty string)    → []  (var explicitly cleared)
      mapping (dict)        → compiler error
      string (non-empty)    → compiler error with corrective --vars hint
      sequence (list/tuple) → list(raw)
      anything else         → compiler error

    Args:
      raw: the raw var value from `var('<var_name>', [])`
      var_name: str — the var name (must match the actual --vars key, e.g.
                      'fully_backfill_coingecko_ids'), so the hint quotes
                      the right token.

    Returns:
      list[str] on the happy path; raises compiler_error otherwise.

    Usage at every var-read site:
      {% set fully_backfill_coingecko_ids = require_string_list(var('fully_backfill_coingecko_ids', []), 'fully_backfill_coingecko_ids') %}

    Note: this macro returns a NEW list (via `raw | list`). Do NOT call it
    inside macros that rely on in-place mutation of the caller's list.
    Normalize at the caller's var-read site instead.
-#}
{%- if raw is none -%}
    {%- do return([]) -%}
{%- elif raw is mapping -%}
    {%- do exceptions.raise_compiler_error(
        var_name ~ " must be a list of strings, got mapping/object: " ~ (raw | string)
        ~ ". Pass as `--vars '{\"" ~ var_name ~ "\": [\"value\"]}'`."
    ) -%}
{%- elif raw is string -%}
    {%- if raw == '' -%}
        {%- do return([]) -%}
    {%- else -%}
        {%- do exceptions.raise_compiler_error(
            var_name ~ " must be a list of strings, got bare string '" ~ raw ~ "'. "
            ~ "Pass as `--vars '{\"" ~ var_name ~ "\": [\"" ~ raw ~ "\"]}'`, "
            ~ "not `--vars '{\"" ~ var_name ~ "\": \"" ~ raw ~ "\"}'`."
        ) -%}
    {%- endif -%}
{%- elif raw is sequence -%}
    {%- do return(raw | list) -%}
{%- else -%}
    {%- do exceptions.raise_compiler_error(
        var_name ~ " must be a list of strings, got " ~ (raw | string) ~ ". "
        ~ "Pass as `--vars '{\"" ~ var_name ~ "\": [\"value\"]}'`."
    ) -%}
{%- endif -%}
{% endmacro %}
