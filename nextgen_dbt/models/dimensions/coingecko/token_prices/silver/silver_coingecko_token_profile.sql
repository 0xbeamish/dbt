{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="coingecko_token_profile",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    snowflake_warehouse="NEXT_GEN_XL",
    database="SILVER",
    schema="COINGECKO_TOKEN_PRICES",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_coingecko", false)
) }}

{#
    SCD2 silver for CoinGecko token PROFILE — rare-change attributes:
    token_symbol / token_name / image_url / max_supply.

    Mirrors the `silver_events_metadata` + `silver_chains_metadata` SCD2 shapes.
    `attribute_hash` suppresses no-op versions (CoinGecko reissuing the same payload
    shouldn't open a new SCD2 row).

    Natural key: coingecko_token_id (globally unique per CoinGecko — F2 addendum §3c
    says use it directly; no artemis_coingecko_token_id surrogate).
#}

with bronze_source as (
    select
        coingecko_token_id,
        observed_at as change_ts,
        token_symbol,
        token_name,
        image_url,
        max_supply,
        source_system,
        source_rank,
        observed_at
    from {{ ref("bronze_coingecko_token_attributes_observed") }}
    {% if is_incremental() %}
        {#
            Lookback window (not a high-watermark). A single max(ingested_at)
            would silently skip any late-arriving bronze row whose observed_at
            fell just before the watermark advanced — a correctness trap that
            only a full-refresh could recover from. The hash-based actual_changes
            filter below makes re-reads of already-processed rows a no-op, so a
            wider read window is strictly safer.
        #}
        where observed_at >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
    {% endif %}
),

existing_rows as (
    {% if is_incremental() %}
        select
            coingecko_token_id,
            effective_start_ts as change_ts,
            token_symbol,
            token_name,
            image_url,
            max_supply,
            source_system,
            source_rank,
            ingested_at as observed_at,
            change_id,
            attribute_hash
        from {{ this }}
    {% else %}
        select
            null::varchar       as coingecko_token_id,
            null::timestamp_ntz as change_ts,
            null::varchar       as token_symbol,
            null::varchar       as token_name,
            null::varchar       as image_url,
            null::float         as max_supply,
            null::varchar       as source_system,
            null::number        as source_rank,
            null::timestamp_ntz as observed_at,
            null::varchar       as change_id,
            null::varchar       as attribute_hash
        where false
    {% endif %}
),

new_rows_with_hash as (
    select
        md5(concat_ws('|',
            coalesce(token_symbol, ''),
            coalesce(token_name, ''),
            coalesce(image_url, ''),
            coalesce(max_supply::varchar, '')
        )) as attribute_hash,
        {{ dbt_utils.generate_surrogate_key([
            "coingecko_token_id",
            "change_ts",
            "source_system"
        ]) }} as change_id,
        coingecko_token_id,
        change_ts,
        token_symbol,
        token_name,
        image_url,
        max_supply,
        source_system,
        source_rank,
        observed_at
    from bronze_source
),

all_rows as (
    select
        coingecko_token_id, change_ts, token_symbol, token_name, image_url, max_supply,
        source_system, source_rank, observed_at, change_id, attribute_hash
    from existing_rows
    union all
    select
        coingecko_token_id, change_ts, token_symbol, token_name, image_url, max_supply,
        source_system, source_rank, observed_at, change_id, attribute_hash
    from new_rows_with_hash
),

change_detection as (
    select
        *,
        lag(attribute_hash) over (
            partition by coingecko_token_id
            order by change_ts, source_rank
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
            partition by coingecko_token_id
            order by change_ts, source_rank
        ) as next_change_ts
    from actual_changes
)

select
    coingecko_token_id,
    token_symbol,
    token_name,
    image_url,
    max_supply,
    change_ts as effective_start_ts,
    coalesce(
        next_change_ts - interval '0.001 seconds',
        to_timestamp_ntz('9999-12-31')
    ) as effective_end_ts,
    next_change_ts is null as is_current,
    change_ts,
    source_system,
    source_rank,
    observed_at as ingested_at,
    change_id,
    {{ dbt_utils.generate_surrogate_key([
        "coingecko_token_id",
        "change_ts",
        "attribute_hash"
    ]) }} as coingecko_token_sk,
    attribute_hash
from scd_windowing
