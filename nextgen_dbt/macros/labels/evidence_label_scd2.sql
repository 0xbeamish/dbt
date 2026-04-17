{% macro evidence_label_scd2(partition_keys, extra_columns=[]) %}
{#
  SCD2 windowing for evidence label silver models.

  Expects the calling model to define two CTEs before invoking:
    1. `new_rows_with_hash` — bronze rows transformed with:
       - All standard columns (address, artemis_chain_id, chain, domain, evidence_label,
         source, discovered_at, additional_label_metadata, change_ts, attribute_hash,
         change_id, artemis_evidence_id)
       - Any extra columns in `extra_columns` list
    2. Model config with unique_key="change_id", incremental_strategy="merge"

  Keys emitted by this macro:
    - `artemis_evidence_id`: immutable hash of (address, chain, domain, evidence_label,
      source, <provider partition keys>). Stable across SCD2 versions. Computed by
      caller in `new_rows_pre_hash`.
    - `change_id`: surrogate key per entity-version (merge key). Caller-computed.
    - `evidence_sk`: deterministic version-specific surrogate key =
      md5(artemis_evidence_id || '|' || to_char(change_ts, 'YYYY-MM-DD HH24:MI:SS.FF9') || '|' || attribute_hash).
      Macro-computed in final SELECT. Explicit timestamp format locks serialization
      so the hash is stable across sessions regardless of TIMESTAMP_NTZ_OUTPUT_FORMAT.

  Args:
    partition_keys: list of columns for LAG/LEAD PARTITION BY
      (e.g., ['address', 'chain', 'domain', 'evidence_label'])
    extra_columns: list of additional columns beyond the standard set
      (e.g., ['stablecoin', 'sigma_source'])

  Watermark semantics (see callers): callers scope `bronze_source` by
    updated_at > greatest(max(this.ingested_at) - silver_lookback_hours,
                          now() - silver_max_lookback_days)
  This bounds worst-case scans after long pauses. The change_id-with-attribute_hash
  merge is idempotent, so re-processing from the cap is safe.

  SCD2 interval convention: effective_end_ts = next_change_ts - interval '0.001 seconds'.
  This creates non-overlapping closed intervals with a 1ms gap between versions so
  BETWEEN-style point-in-time queries return exactly one row. Gold views filter
  `is_current = true` and are unaffected by the gap. If you query silver directly
  with BETWEEN, be aware of the 1ms boundary.
#}

{% set standard_cols = ['address', 'artemis_chain_id', 'chain', 'domain', 'evidence_label',
                        'source', 'discovered_at', 'additional_label_metadata', 'change_ts',
                        'change_id', 'attribute_hash', 'artemis_evidence_id'] %}
{% set all_cols = standard_cols + extra_columns %}
{% set col_list = all_cols | join(', ') %}
{% set partition_list = partition_keys | join(', ') %}

existing_rows as (
    {% if is_incremental() %}
        select
            {% for col in all_cols %}
            {% if col == 'change_ts' %}t.effective_start_ts as change_ts{% else %}t.{{ col }}{% endif %}{% if not loop.last %},{% endif %}
            {% endfor %}
        from {{ this }} t
        inner join (
            select distinct {{ partition_list }}
            from new_rows_with_hash
        ) n
        on {% for k in partition_keys %}t.{{ k }} = n.{{ k }}{% if not loop.last %} and {% endif %}{% endfor %}
    {% else %}
        select
            {% for col in all_cols %}
            {% if col in ['discovered_at', 'change_ts'] %}null::timestamp_ntz{% elif col == 'additional_label_metadata' %}null::variant{% else %}null::varchar{% endif %} as {{ col }}{% if not loop.last %},{% endif %}
            {% endfor %}
        where false
    {% endif %}
),

all_rows as (
    select {{ col_list }}
    from existing_rows
    union all
    select {{ col_list }}
    from new_rows_with_hash
),

change_detection as (
    select
        *,
        lag(attribute_hash) over (
            partition by {{ partition_list }}
            order by change_ts, attribute_hash, change_id
        ) as previous_hash
    from all_rows
),

actual_changes as (
    select *
    from change_detection
    where previous_hash is null or attribute_hash <> previous_hash
),

scd_windowing as (
    select
        *,
        lead(change_ts) over (
            partition by {{ partition_list }}
            order by change_ts, attribute_hash, change_id
        ) as next_change_ts
    from actual_changes
)

select
    {% for col in all_cols %}
    {% if col == 'change_ts' %}change_ts as effective_start_ts{% else %}{{ col }}{% endif %},
    {% endfor %}
    md5(concat_ws('|', artemis_evidence_id, to_char(change_ts, 'YYYY-MM-DD HH24:MI:SS.FF9'), attribute_hash)) as evidence_sk,
    coalesce(
        next_change_ts - interval '0.001 seconds',
        to_timestamp_ntz('9999-12-31')
    ) as effective_end_ts,
    next_change_ts is null as is_current,
    current_timestamp::timestamp_ntz as ingested_at
from scd_windowing
{% endmacro %}
