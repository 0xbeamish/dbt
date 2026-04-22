{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="coingecko_token_extremes",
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
    SCD2 silver for CoinGecko token EXTREMES — ATH/ATL ratchet.

    A new SCD2 version opens when any of {ath_usd, ath_observed_at, atl_usd,
    atl_observed_at} changes. CoinGecko resets ATH/ATL occasionally (e.g., after
    fork snapshot), so this tracks the full history rather than only the running
    max/min of our own prices.
#}

with bronze_source as (
    select
        coingecko_token_id,
        observed_at as change_ts,
        ath_usd,
        ath_observed_at,
        atl_usd,
        atl_observed_at,
        source_system,
        source_rank,
        observed_at
    from {{ ref("bronze_coingecko_token_attributes_observed") }}
    {% if is_incremental() %}
        {#
            Lookback window (not a high-watermark) — see the rationale comment
            in silver_coingecko_token_profile. Re-reading the window is a no-op
            under the hash-based actual_changes filter, while a single
            max(ingested_at) watermark would drop late-arriving rows silently.
        #}
        where observed_at >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
    {% endif %}
),

existing_rows as (
    {% if is_incremental() %}
        select
            coingecko_token_id,
            effective_start_ts as change_ts,
            ath_usd, ath_observed_at, atl_usd, atl_observed_at,
            source_system, source_rank,
            ingested_at as observed_at,
            change_id, attribute_hash
        from {{ this }}
    {% else %}
        select
            null::varchar       as coingecko_token_id,
            null::timestamp_ntz as change_ts,
            null::float         as ath_usd,
            null::timestamp_ntz as ath_observed_at,
            null::float         as atl_usd,
            null::timestamp_ntz as atl_observed_at,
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
            coalesce(ath_usd::varchar, ''),
            coalesce(ath_observed_at::varchar, ''),
            coalesce(atl_usd::varchar, ''),
            coalesce(atl_observed_at::varchar, '')
        )) as attribute_hash,
        {{ dbt_utils.generate_surrogate_key([
            "coingecko_token_id",
            "change_ts",
            "source_system"
        ]) }} as change_id,
        coingecko_token_id, change_ts,
        ath_usd, ath_observed_at, atl_usd, atl_observed_at,
        source_system, source_rank, observed_at
    from bronze_source
),

all_rows as (
    select
        coingecko_token_id, change_ts, ath_usd, ath_observed_at, atl_usd, atl_observed_at,
        source_system, source_rank, observed_at, change_id, attribute_hash
    from existing_rows
    union all
    select
        coingecko_token_id, change_ts, ath_usd, ath_observed_at, atl_usd, atl_observed_at,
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
    ath_usd,
    ath_observed_at,
    atl_usd,
    atl_observed_at,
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
    ]) }} as coingecko_extremes_sk,
    attribute_hash
from scd_windowing
