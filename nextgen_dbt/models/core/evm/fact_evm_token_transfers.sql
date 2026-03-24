-- depends_on: {{ ref('fact_evm_events') }}

{# Full refresh protection: see fact_evm_decoded_events.sql for rationale #}
{% set _raw_lookback = get_lookback_days() %}
{% set _protected = flags.FULL_REFRESH and not var("allow_full_refresh_evm_token_transfers", false) %}
{% set lookback_days = 3 if (_protected and _raw_lookback is none) else _raw_lookback %}
{% set fully_backfill_chains = var('fully_backfill_chains', []) %}
{% set fully_backfill_events = var('fully_backfill_events', []) %}
{% set fully_backfill_contracts = var('fully_backfill_contracts', []) %}
{% set rules = token_transfer_extraction_config() %}

{# Chain control: config-enabled chains as default, only_run_chains as runtime override #}
{% set config_chains = token_transfers_enabled_chains() %}
{% set only_run_chains_var = var('only_run_chains', []) %}
{% set only_run_chains = only_run_chains_var if only_run_chains_var | length > 0 else config_chains %}

{# Execute-time detection: new/changed token transfer events since last sync #}
{# Runs BEFORE config block so detected topics flow to CTE filter #}
{% set detected_event_topics = [] %}
{% if is_incremental() and execute %}
    {%- set recency_relation = adapter.get_relation(
        database='CORE', schema='REGISTRY', identifier='metadata_recency'
    ) -%}

    {%- if recency_relation is not none -%}
        {%- if only_run_chains | length > 0 -%}
            {%- set missing_check_query -%}
                SELECT COUNT(*) FROM CORE.REGISTRY.metadata_recency
                WHERE dimension_name = 'events_metadata'
                  AND consumer_model = 'token_transfers'
                  AND chain IN ({{ "'" ~ (only_run_chains | join("', '")) ~ "'" }})
            {%- endset -%}
            {%- set found_count = run_query(missing_check_query).columns[0].values()[0] -%}
            {%- if found_count | int < only_run_chains | length -%}
                {{ log("", info=true) }}
                {{ log("  ⚠ WARNING: " ~ (only_run_chains | length - found_count | int) ~ " chain(s) missing from metadata_recency. Run: dbt run -s int_metadata_recency", info=true) }}
                {{ log("", info=true) }}
            {%- endif -%}
        {%- endif -%}

        {%- set recency_query -%}
            SELECT COALESCE(MIN(synced_through_ts), '1970-01-01'::TIMESTAMP_NTZ)
            FROM CORE.REGISTRY.metadata_recency
            WHERE dimension_name = 'events_metadata'
              AND consumer_model = 'token_transfers'
              AND synced_through_ts > '1970-01-01'::TIMESTAMP_NTZ
              {%- if only_run_chains | length > 0 %}
              AND chain IN ({{ "'" ~ (only_run_chains | join("', '")) ~ "'" }})
              {%- endif %}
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
                (SELECT COUNT(*) FROM {{ ref('gold_events_metadata') }} WHERE is_current = TRUE AND event_category = 'token_transfer') as total_dim_count,
                COUNT(DISTINCT effective_start_ts) as distinct_ts
            FROM {{ ref('gold_events_metadata') }}
            WHERE is_current = TRUE
              AND event_category = 'token_transfer'
              AND effective_start_ts > '{{ synced_through }}'
        {%- endset -%}
        {%- set check_result = run_query(detection_check_query) -%}
        {%- set detected_count = check_result.columns[0].values()[0] | int -%}
        {%- set total_dim_count = check_result.columns[1].values()[0] | int -%}
        {%- set distinct_ts_count = check_result.columns[2].values()[0] | int -%}

        {%- if detected_count == 0 -%}
            {#- Nothing to detect -#}
        {%- elif total_dim_count > 0 and detected_count > total_dim_count * 0.5 -%}
            {%- set detection_skipped_reason = 'dim_rebuild' -%}
        {%- elif detected_count > 10000 -%}
            {%- set detection_skipped_reason = 'too_many' -%}
        {%- else -%}
            {%- set new_events_query -%}
                SELECT topic_zero
                FROM {{ ref('gold_events_metadata') }}
                WHERE is_current = TRUE
                  AND event_category = 'token_transfer'
                  AND effective_start_ts > '{{ synced_through }}'
            {%- endset -%}
            {%- set new_events_result = run_query(new_events_query) -%}
            {%- if new_events_result | length > 0 -%}
                {%- set detected_event_topics = new_events_result.columns[0].values() | list -%}
            {%- endif -%}
        {%- endif -%}
    {%- endif -%}

    {{ log("", info=true) }}
    {{ log("============================================================", info=true) }}
    {{ log("TOKEN TRANSFERS: Model-Level Detection", info=true) }}
    {{ log("============================================================", info=true) }}
    {%- if only_run_chains | length > 0 %}
    {{ log("  ONLY RUN CHAINS: " ~ only_run_chains | join(", "), info=true) }}
    {%- endif %}
    {%- if detection_skipped_reason == 'dim_rebuild' %}
    {{ log("  ⚠ DETECTION SKIPPED: " ~ detected_count ~ "/" ~ total_dim_count ~ " dim rows (" ~ (detected_count * 100 / total_dim_count) | round(0) ~ "%) changed — dim rebuild detected.", info=true) }}
    {{ log("    Timestamps: " ~ distinct_ts_count ~ " distinct. Proceeding with lookback-only. Post-hook will advance watermarks.", info=true) }}
    {%- elif detection_skipped_reason == 'too_many' %}
    {{ log("  ⚠ DETECTION SKIPPED: " ~ detected_count ~ "/" ~ total_dim_count ~ " events detected (safety cap: 10,000). Falling back to lookback-only.", info=true) }}
    {{ log("    For historical backfill, use fully_backfill_events.", info=true) }}
    {%- elif detected_event_topics | length > 0 %}
    {{ log("  DETECTED EVENTS: " ~ detected_event_topics | length ~ " topic_0s since " ~ synced_through, info=true) }}
    {%- else %}
    {{ log("  Detected events: None (synced through: " ~ synced_through ~ ")", info=true) }}
    {%- endif %}
    {%- if fully_backfill_chains | length > 0 %}
    {{ log("  BACKFILL CHAINS: " ~ fully_backfill_chains | join(", "), info=true) }}
    {%- endif %}
    {%- if fully_backfill_events | length > 0 %}
    {{ log("  BACKFILL EVENTS: " ~ fully_backfill_events | length ~ " topic_0s", info=true) }}
    {%- endif %}
    {%- if fully_backfill_contracts | length > 0 %}
    {{ log("  BACKFILL CONTRACTS: " ~ fully_backfill_contracts | length ~ " contract_addresses", info=true) }}
    {%- endif %}
    {{ log("============================================================", info=true) }}
    {{ log("", info=true) }}
{% endif %}

{# Combine forced + detected events for both pred filter and CTE filter #}
{% set all_backfill_events = fully_backfill_events + (detected_event_topics | list) %}

{{ config(
    alias="token_transfers",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_chain_contract_date_pred_filter(lookback_days, fully_backfill_chains, all_backfill_events, fully_backfill_contracts, only_run_chains)
    ],
    post_hook=[
        "{{ set_clustering_key(['artemis_chain_id', 'block_date']) }}",
        update_metadata_recency('events_metadata', 'token_transfers', 'GOLD.EVENTS_METADATA.events', only_run_chains)
    ],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    enabled=true,
    full_refresh=var("allow_full_refresh_evm_token_transfers", false),
    tags=["evm_core", "protect_from_full_refresh"],
    database="GOLD",
    schema="EVM",
    group="evm_core"
) }}

-- GOLD.EVM: Unified token transfers — extraction + pricing only
--
-- Reads from decoded_events, extracts from/to/amount via config-driven rules,
-- applies pricing from daily_token_prices_by_chain.
--
-- Dimensional enrichment (event classification, protocol contracts, address labels)
-- is NOT materialized here — pushed to views for always-fresh resolution:
--   - vw_evm_token_transfers_enriched (events_metadata + protocol_contracts)
--   - vw_evm_token_transfers_labeled (address labels — scaffolded, dim not yet built)
--   - vw_evm_token_transfers_asof (SCD2 temporal labels)
--
-- Column order mirrors decoded_events for consistency.
--
-- ADDRESS NORMALIZATION: All addresses are guaranteed lowercase from the Bronze layer
-- (LOWER() applied at ingestion). No LOWER() in joins here — this is intentional,
-- not an omission. The Bronze guarantee is enforced upstream.

with token_transfers_raw as (
    select
        de.block_timestamp,
        de.block_date,
        de.block_number,
        de.transaction_hash,
        de.transaction_index,
        de.event_index,
        de.contract_address,
        de.topic_0,
        de.tx_from_address,
        de.decoded_log,
        de.artemis_chain_id,
        de.chain,
        de.vm_type,
        de.source_system,
        de.ingested_at,
        de.source_row_hash as upstream_source_row_hash,
        ed.artemis_event_id,
        ed.event_name,
        ed.event_type,

        {{ build_token_transfer_extraction('from_expr', rules) }} as from_address_raw,
        {{ build_token_transfer_extraction('to_expr', rules) }} as to_address_raw,
        {{ build_token_transfer_extraction('amount_expr', rules) }}::number(38,0) as amount_raw

    from {{ ref("fact_evm_decoded_events") }} de
    inner join {{ ref("gold_events_metadata") }} ed
        on de.topic_0 = ed.topic_zero
        and de.indexed_topic_count = ed.indexed_topic_count
        and ed.is_current = true
    where ed.event_category = 'token_transfer'
        and de.has_event_data
        and {{ build_chain_contract_date_cte_filter(lookback_days, fully_backfill_chains, all_backfill_events, fully_backfill_contracts, detect_new_chains=true, detect_new_events=false, only_run_chains=only_run_chains) }}
),

standardized_transfers as (
    select
        block_timestamp,
        block_date,
        block_number,
        transaction_hash,
        transaction_index,
        event_index,
        contract_address,
        topic_0,
        artemis_event_id,
        event_name,
        from_address_raw as from_address,
        to_address_raw as to_address,
        amount_raw,

        case
            when event_type = 'nonstandard_mint' then 'mint'
            when event_type = 'nonstandard_burn' then 'burn'
            when from_address_raw = '0x0000000000000000000000000000000000000000'
                then 'mint'
            when to_address_raw = '0x0000000000000000000000000000000000000000'
                then 'burn'
            else 'transfer'
        end as transfer_category,

        artemis_chain_id,
        chain,
        vm_type,
        source_system,
        ingested_at,
        upstream_source_row_hash

    from token_transfers_raw
),

chain_metadata as (
    select
        artemis_chain_id,
        enforced_token_decimals
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
),

final_transfers as (
    select
        -- CHAIN IDENTITY (mirrors decoded_events cols 1-3)
        st.chain,
        st.artemis_chain_id,
        st.vm_type,

        -- BLOCK CONTEXT (mirrors decoded_events cols 4-6)
        st.block_date,
        st.block_timestamp,
        st.block_number,

        -- TRANSACTION + EVENT IDENTITY
        st.transaction_hash,
        st.transaction_index,
        st.event_index,

        -- EVENT IDENTITY
        st.contract_address,
        st.topic_0,
        st.artemis_event_id,
        st.event_name,

        -- TOKEN TRANSFER EXTRACTION
        st.from_address,
        st.to_address,
        st.amount_raw,
        st.transfer_category,

        -- DECIMALS RESOLUTION: chain-enforced standard takes precedence over CoinGecko.
        -- enforced_token_decimals is non-NULL only for chains where the token standard
        -- mandates a fixed value (e.g., Tempo TIP-20 = 6). For most chains it's NULL,
        -- falling through to per-contract decimals from CoinGecko pricing.
        st.amount_raw / pow(10, coalesce(c.enforced_token_decimals, p.decimals))::number(38,0) as amount_native,
        amount_native * p.price as amount_usd,
        p.price as price_usd,
        p.symbol as token_symbol,

        -- PIPELINE METADATA
        st.source_system,
        st.ingested_at,
        md5(concat_ws('|',
            st.upstream_source_row_hash,
            st.from_address,
            st.to_address,
            coalesce(st.amount_raw::varchar, ''),
            {{ normalize_numeric_for_hash('p.price', precision=18) }},
            coalesce(coalesce(c.enforced_token_decimals, p.decimals)::varchar, ''),
            coalesce(p.symbol, '')
        )) as source_row_hash

    from standardized_transfers st
    left join chain_metadata c
        on st.artemis_chain_id = c.artemis_chain_id
    left join {{ ref("daily_token_prices_by_chain") }} p
        on st.block_date = p.date
        and st.chain = p.chain
        and st.contract_address = p.contract_address
)

select * from final_transfers
