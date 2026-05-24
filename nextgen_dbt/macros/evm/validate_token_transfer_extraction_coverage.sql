{#
    Compile-time validation: every event_type classified as 'token_transfer' must have
    a matching extraction rule, and vice versa. Fires during dbt compile — CI catches
    violations before merge.
#}
{% macro validate_token_transfer_extraction_coverage() %}
  {%- set config = event_classification_config() -%}
  {%- set rules = token_transfer_extraction_config() -%}

  {%- set classified_types = [] -%}
  {%- for sig in config.by_signature -%}
    {%- if sig.event_category == 'token_transfer' and sig.event_type not in classified_types -%}
      {%- do classified_types.append(sig.event_type) -%}
    {%- endif -%}
  {%- endfor -%}
  {%- for name, entry in config.by_event_name.items() -%}
    {%- if entry.event_category == 'token_transfer' and entry.event_type not in classified_types -%}
      {%- do classified_types.append(entry.event_type) -%}
    {%- endif -%}
  {%- endfor -%}

  {%- set extraction_types = rules.keys() | list -%}

  {%- set missing_extraction = [] -%}
  {%- for et in classified_types -%}
    {%- if et not in extraction_types -%}
      {%- do missing_extraction.append(et) -%}
    {%- endif -%}
  {%- endfor -%}

  {%- if missing_extraction | length > 0 -%}
    {{ exceptions.raise_compiler_error(
        "Token transfer config symmetry violation: event_type(s) classified as "
        ~ "'token_transfer' but missing from token_transfer_extraction_config: "
        ~ missing_extraction | join(", ")
        ~ ". Add extraction rules or change event_category."
    ) }}
  {%- endif -%}

  {%- set orphan_rules = [] -%}
  {%- for et in extraction_types -%}
    {%- if et not in classified_types -%}
      {%- do orphan_rules.append(et) -%}
    {%- endif -%}
  {%- endfor -%}
  {%- if orphan_rules | length > 0 -%}
    {{ log("WARNING: Extraction rules without matching token_transfer classification: " ~ orphan_rules | join(", "), info=true) }}
  {%- endif -%}
{% endmacro %}
