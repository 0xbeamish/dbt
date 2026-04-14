{# --- Phase 1a: Variable initialization --- #}
{% set lookback_days = get_lookback_days() %}
{% set fully_backfill_mints = var('fully_backfill_mints', []) %}
{% set enable_stablecoin_detection = var('enable_stablecoin_detection', true) %}

{# --- Phase 1b: Stablecoin detection (execute-time only) --- #}
{% set detected_mints = [] %}
{% if is_incremental() and execute %}

  {% if enable_stablecoin_detection %}
    {%- set recency_relation = adapter.get_relation(
        database='CORE', schema='REGISTRY', identifier='metadata_recency'
    ) -%}

    {%- if recency_relation is not none -%}
        {%- set recency_query -%}
            SELECT COALESCE(MIN(synced_through_ts), '1970-01-01'::TIMESTAMP_NTZ)
            FROM CORE.REGISTRY.metadata_recency
            WHERE dimension_name = 'stablecoin_contracts'
              AND consumer_model = 'solana_address_balances'
        {%- endset -%}
        {%- set recency_result = run_query(recency_query) -%}
        {%- set synced_through = recency_result.columns[0].values()[0] if recency_result | length > 0 else '1970-01-01' -%}
    {%- else -%}
        {%- set synced_through = '1970-01-01' -%}
    {%- endif -%}

    {%- set detection_skipped_reason = none -%}
    {%- if synced_through != '1970-01-01' and synced_through | string != '1970-01-01 00:00:00' -%}
        {%- set detection_check_query -%}
            SELECT
                COUNT(*) as detected_count,
                (SELECT COUNT(*) FROM {{ ref('dim_svm_stablecoin_contracts') }} WHERE is_current = TRUE) as total_dim_count
            FROM {{ ref('dim_svm_stablecoin_contracts') }}
            WHERE is_current = TRUE
              AND effective_start_ts > '{{ synced_through }}'
        {%- endset -%}
        {%- set check_result = run_query(detection_check_query) -%}
        {%- set detected_count = check_result.columns[0].values()[0] | int -%}
        {%- set total_dim_count = check_result.columns[1].values()[0] | int -%}

        {%- if detected_count == 0 -%}
            {# Nothing to detect #}
        {%- elif total_dim_count > 0 and detected_count > total_dim_count * 0.5 -%}
            {%- set detection_skipped_reason = 'dim_rebuild' -%}
        {%- else -%}
            {%- set new_mints_query -%}
                SELECT mint_address
                FROM {{ ref('dim_svm_stablecoin_contracts') }}
                WHERE is_current = TRUE
                  AND effective_start_ts > '{{ synced_through }}'
            {%- endset -%}
            {%- set new_mints_result = run_query(new_mints_query) -%}
            {%- if new_mints_result | length > 0 -%}
                {%- for mint in new_mints_result.columns[0].values() -%}
                    {%- do detected_mints.append(mint) -%}
                {%- endfor -%}
            {%- endif -%}
        {%- endif -%}
    {%- endif -%}
  {% endif %}

  {# --- Phase 1c: Detection logging --- #}
  {{ log("", info=true) }}
  {{ log("============================================================", info=true) }}
  {{ log("SOLANA ADDRESS BALANCES: Stablecoin Detection Summary", info=true) }}
  {{ log("============================================================", info=true) }}
  {%- if enable_stablecoin_detection %}
  {%- if detection_skipped_reason == 'dim_rebuild' %}
  {{ log("  DETECTION SKIPPED: " ~ detected_count ~ "/" ~ total_dim_count ~ " dim rows changed — dim rebuild detected.", info=true) }}
  {%- elif detected_mints | length > 0 %}
  {{ log("  DETECTED MINTS: " ~ detected_mints | length ~ " new mint(s) since " ~ synced_through, info=true) }}
  {%- for mint in detected_mints %}
  {{ log("    - " ~ mint, info=true) }}
  {%- endfor %}
  {%- else %}
  {{ log("  Stablecoin detection: None (synced through: " ~ synced_through ~ ")", info=true) }}
  {%- endif %}
  {%- else %}
  {{ log("  Stablecoin detection: DISABLED", info=true) }}
  {%- endif %}
  {%- if fully_backfill_mints | length > 0 %}
  {{ log("  MANUAL BACKFILL MINTS: " ~ fully_backfill_mints | join(", "), info=true) }}
  {%- endif %}
  {{ log("============================================================", info=true) }}
  {{ log("", info=true) }}

  {{ create_stablecoin_detection_bridge('_sc_detected_mints', fully_backfill_mints, detected_mints) }}
{% endif %}

{{ config(
    alias="fact_address_balances",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_stablecoin_pred_filter(lookback_days, 'block_date', detected_mints_table='_sc_detected_mints')],
    snowflake_warehouse='NEXTGEN_SOLANA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_SOLANA_SMALL', 'NEXTGEN_SOLANA_XL')],
    post_hook=[
        "{{ set_clustering_key(['contract_address', 'block_date']) }}",
        update_stablecoin_recency('solana_address_balances')
    ],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="SOLANA",
    group="solana"
) }}

{# Bronze layer: Daily stablecoin token balances.
   Filtered to stablecoin mints with balance_changed_on_date = true. #}

with stablecoin_mints as (
    select mint_address as contract_address
    from {{ ref('svm_stablecoin_contracts_seed') }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'solana'
        and is_current = true
),

raw_balances as (
    select r.*
    from {{ ref("raw_solana_token_daily_balances") }} r
    inner join stablecoin_mints sm
        on r.contract_address = sm.contract_address
    where r.balance_changed_on_date = true
        and {{ build_stablecoin_cte_filter(
            lookback_days=lookback_days,
            date_column='r.block_date',
            contract_column='r.contract_address',
            detected_mints_table='_sc_detected_mints'
        ) }}
)

select
    r.block_date,
    r.address,
    r.contract_address,
    r.balance_raw,
    r.owner_address,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    r.source_system,
    r.source_unique_id,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from raw_balances r
cross join chain_assignment c
