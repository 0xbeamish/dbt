{% macro require_contract_list(raw, var_name) %}
{#-
    Strict shape enforcement for list-typed contract-scope vars
    (fully_backfill_contracts). Sibling to require_chain_list — same shape
    discipline, different error-message domain.

    Why fail-loud: same Jinja character-iteration footgun as the chain-list
    case (`for c in "0xabc..."` iterates over hex characters). Bare-string
    misuse produces silent zero-row output instead of a clear error.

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
                      'fully_backfill_contracts').

    Returns:
      list[str] on the happy path; raises compiler_error otherwise.

    Usage at every var-read site:
      {% set fully_backfill_contracts = require_contract_list(var('fully_backfill_contracts', []), 'fully_backfill_contracts') %}
-#}
{%- if raw is none -%}
    {%- do return([]) -%}
{%- elif raw is mapping -%}
    {%- do exceptions.raise_compiler_error(
        var_name ~ " must be a list of contract addresses (strings), got mapping/object: " ~ (raw | string)
        ~ ". Pass as `--vars '{\"" ~ var_name ~ "\": [\"0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48\"]}'`."
    ) -%}
{%- elif raw is string -%}
    {%- if raw == '' -%}
        {%- do return([]) -%}
    {%- else -%}
        {%- do exceptions.raise_compiler_error(
            var_name ~ " must be a list of contract addresses (strings), got bare string '" ~ raw ~ "'. "
            ~ "Pass as `--vars '{\"" ~ var_name ~ "\": [\"" ~ raw ~ "\"]}'`, "
            ~ "not `--vars '{\"" ~ var_name ~ "\": \"" ~ raw ~ "\"}'`. "
            ~ "Note: contract addresses are full 0x-prefixed hex strings from "
            ~ "protocol_contracts_seed.csv (e.g. '0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48')."
        ) -%}
    {%- endif -%}
{%- elif raw is sequence -%}
    {%- do return(raw | list) -%}
{%- else -%}
    {%- do exceptions.raise_compiler_error(
        var_name ~ " must be a list of contract addresses (strings), got " ~ (raw | string) ~ ". "
        ~ "Pass as `--vars '{\"" ~ var_name ~ "\": [\"0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48\"]}'`."
    ) -%}
{%- endif -%}
{% endmacro %}
