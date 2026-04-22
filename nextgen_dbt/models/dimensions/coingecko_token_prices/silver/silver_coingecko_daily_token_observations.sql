{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="coingecko_daily_token_observations",
    materialized="incremental",
    unique_key=["coingecko_token_id", "price_date"],
    incremental_strategy="delete+insert",
    cluster_by=["price_date", "coingecko_token_id"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="SILVER",
    schema="COINGECKO_TOKEN_PRICES",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_coingecko", false),
    pre_hook="{{ create_coingecko_correction_bridge('_cg_correction_bridge') }}",
    incremental_predicates=[
        "(" ~ build_date_pred_filter(lookback_days, 'price_date') ~
        " OR (dbt_internal_dest.coingecko_token_id, dbt_internal_dest.price_date) "
        "IN (SELECT coingecko_token_id, price_date FROM _cg_correction_bridge))"
    ]
) }}

{#
    Silver — composes the price feed + attribute rollup on a per-token date
    spine, applies per-attribute across-day rules, and emits the canonical
    daily fact at grain (coingecko_token_id, price_date) for Gold.

    Composition (per 2026-04-21 consensus synthesis + shape-b ratification):
      1. Date spine per token: `dbt_utils.date_spine` × distinct tokens, bounded
         per-token by (min_price_date, current_date). One row per
         (coingecko_token_id, price_date) within a token's active window
         (first_observed to current_date). In-window dates with no CoinGecko
         observation or override are dropped by the terminal
         `WHERE price_usd IS NOT NULL` filter (shape 'b' ratified 2026-04-21).
      2. LEFT JOIN `bronze_coingecko_daily_observations` (price feed).
      3. LEFT JOIN `bronze_coingecko_daily_attributes_rollup` (within-day
         attribute rollup — already one row per (token, day)).
      4. Overrides UNIONed as curated pre-feed prices (e.g. Ethereum 2015-07-29).
      5. Per-attribute across-day rules (Chris-ratified buckets):

         RATCHETING / PERSISTENCE — forward-fill via LAST_VALUE IGNORE NULLS:
           ath_usd, ath_observed_at, atl_usd, atl_observed_at
           (yesterday's ATH is still true today unless a new observation
           updates it — forward-fill IS the native semantic).

         POINT-IN-TIME — NULL where CoinGecko didn't report the measure
         on that (token, price_date); no forward-fill:
           fully_diluted_valuation_usd, total_supply, market_cap_rank,
           price_change_24h_usd, price_change_24h_ratio, high_24h_usd,
           low_24h_usd
           (FDV is price-derivative; total_supply changes cadence per token;
           rank + 24h fields are moment-in-time by definition.)

    Hashes:
      - `price_feed_hash` passed through from bronze price — used by bridge.
      - `rollup_hash` passed through from attribute rollup — used by bridge.
      - `price_observation_hash` (canonical, consumer-facing) is md5 over all
        15 measure columns POST-rules. Exposed via Gold.

    Terminal filter + gap days: `source_system = 'gap_fill'` exists only in the
    intermediate `joined` / `forward_filled` CTEs — the final output filters
    `WHERE price_usd IS NOT NULL`, so no gap_fill rows ever materialize in the
    silver table. Legacy-parity shape (~11.6M rows matching
    `fact_coingecko_token_date_adjusted_gold`).

    Incremental forward-fill caveat: on incremental runs, forward-fill is
    scoped to the lookback window. To keep the seed correct, the last
    non-null ATH/ATL per token is pulled from existing silver as a seed
    (coalesced into the forward-filled output). Full-refresh computes
    forward-fill over the complete history natively.
#}

with bronze_price as (
    select
        coingecko_token_id,
        price_date,
        price_usd,
        market_cap_usd,
        total_volume_usd,
        circulating_supply,
        price_feed_hash,
        extraction_at,
        coingecko_observed_at,
        source_system,
        source_table
    from {{ ref("bronze_coingecko_daily_observations") }}
    {% if is_incremental() %}
    where {{ build_date_cte_filter('price_date', lookback_days=lookback_days) }}
        or (coingecko_token_id, price_date) in (
            select coingecko_token_id, price_date from _cg_correction_bridge
        )
    {% endif %}
),

attribute_rollup as (
    select
        coingecko_token_id,
        observation_date,
        total_supply,
        market_cap_rank,
        fully_diluted_valuation_usd,
        ath_usd,
        ath_observed_at,
        atl_usd,
        atl_observed_at,
        price_change_24h_usd,
        price_change_24h_ratio,
        high_24h_usd,
        low_24h_usd,
        rollup_hash
    from {{ ref("bronze_coingecko_daily_attributes_rollup") }}
    {% if is_incremental() %}
    where {{ build_date_cte_filter('observation_date', lookback_days=lookback_days) }}
        or (coingecko_token_id, observation_date) in (
            select coingecko_token_id, price_date from _cg_correction_bridge
        )
    {% endif %}
),

override_rows as (
    select
        lower(coingecko_id)                            as coingecko_token_id,
        date                                           as price_date,
        price                                          as price_usd,
        source                                         as source_table
    from {{ ref("coingecko_price_overrides_seed") }}
),

date_spine_full as (
    {{ dbt_utils.date_spine(
        datepart="day",
        start_date="cast('2013-04-28' as date)",
        end_date="dateadd(day, 1, current_date)"
    ) }}
),

token_date_bounds as (
    {#
        Per-token spine bounds — earliest observation date per token across the
        price feed and override seed. Attribute-only rows (no corresponding
        price) are deliberately excluded; they'd produce spine rows that the
        terminal `where price_usd is not null` filter drops anyway.
    #}
    select
        coingecko_token_id,
        min(earliest_date) as first_date
    from (
        select coingecko_token_id, price_date as earliest_date from bronze_price
        union all
        select coingecko_token_id, price_date as earliest_date from override_rows
    )
    group by 1
),

token_date_spine as (
    {#
        Per-token bounded spine (Slydell cost-review shape b, Chris-ratified):
        join each token to the subset of date_spine_full between its first
        observation and current_date. Legacy-parity ~11.6M rows vs the global
        spine's ~23-38M, most of which were pre-existence NULL-price rows.
        On incremental runs, bronze_price is already lookback-scoped, so
        first_date sits inside the lookback window and the spine stays bounded.
    #}
    select
        b.coingecko_token_id,
        ds.date_day as price_date
    from token_date_bounds b
    join date_spine_full ds
        on ds.date_day >= b.first_date
       and ds.date_day <= current_date
),

joined as (
    select
        s.coingecko_token_id,
        s.price_date,
        coalesce(bp.price_usd, o.price_usd)            as price_usd,
        bp.market_cap_usd,
        bp.total_volume_usd,
        bp.circulating_supply,
        ar.total_supply,
        ar.market_cap_rank,
        ar.fully_diluted_valuation_usd,
        ar.ath_usd                                     as raw_ath_usd,
        ar.ath_observed_at                             as raw_ath_observed_at,
        ar.atl_usd                                     as raw_atl_usd,
        ar.atl_observed_at                             as raw_atl_observed_at,
        ar.price_change_24h_usd,
        ar.price_change_24h_ratio,
        ar.high_24h_usd,
        ar.low_24h_usd,
        bp.price_feed_hash,
        ar.rollup_hash,
        bp.extraction_at,
        bp.coingecko_observed_at,
        {#
            Two arms only — gap-day spine rows (neither price nor override) get
            NULL here and are dropped by the terminal `where price_usd is not null`.
        #}
        case
            when o.coingecko_token_id is not null then 'override_seed'
            when bp.coingecko_token_id is not null then bp.source_system
        end                                            as source_system,
        case
            when o.coingecko_token_id is not null then o.source_table
            when bp.coingecko_token_id is not null then bp.source_table
        end                                            as source_table
    from token_date_spine s
    left join bronze_price bp
        on s.coingecko_token_id = bp.coingecko_token_id
        and s.price_date         = bp.price_date
    left join attribute_rollup ar
        on s.coingecko_token_id = ar.coingecko_token_id
        and s.price_date         = ar.observation_date
    left join override_rows o
        on s.coingecko_token_id = o.coingecko_token_id
        and s.price_date         = o.price_date
),

{% if is_incremental() %}
{#
    Seed forward-fill with the last known non-null ATH/ATL per token from the
    pre-window silver history. Without this seed, tokens whose lookback window
    contains no new ATH observation would forward-fill to NULL and regress.
#}
last_known_per_token as (
    select
        coingecko_token_id,
        ath_usd         as last_known_ath_usd,
        ath_observed_at as last_known_ath_observed_at,
        atl_usd         as last_known_atl_usd,
        atl_observed_at as last_known_atl_observed_at
    from (
        select
            *,
            row_number() over (
                partition by coingecko_token_id
                order by price_date desc
            ) as rn
        from {{ this }}
        where price_date < dateadd(day, -{{ lookback_days }}, sysdate()::date)
          and (ath_usd is not null or atl_usd is not null)
    )
    where rn = 1
),
{% endif %}

forward_filled as (
    select
        j.coingecko_token_id,
        j.price_date,
        j.price_usd,
        j.market_cap_usd,
        j.total_volume_usd,
        j.circulating_supply,
        j.total_supply,
        j.market_cap_rank,
        j.fully_diluted_valuation_usd,
        {# Ratcheting: forward-fill within the CTE; COALESCE with the pre-window seed on incremental runs. On full-refresh the seed CTE doesn't exist, so the outer coalesce is skipped — single-arg coalesce is a SQL error. #}
        {% set ath_usd_window %}last_value(j.raw_ath_usd ignore nulls) over (partition by j.coingecko_token_id order by j.price_date rows between unbounded preceding and current row){% endset %}
        {% set ath_observed_window %}last_value(j.raw_ath_observed_at ignore nulls) over (partition by j.coingecko_token_id order by j.price_date rows between unbounded preceding and current row){% endset %}
        {% set atl_usd_window %}last_value(j.raw_atl_usd ignore nulls) over (partition by j.coingecko_token_id order by j.price_date rows between unbounded preceding and current row){% endset %}
        {% set atl_observed_window %}last_value(j.raw_atl_observed_at ignore nulls) over (partition by j.coingecko_token_id order by j.price_date rows between unbounded preceding and current row){% endset %}
        {% if is_incremental() %}coalesce({{ ath_usd_window }}, lk.last_known_ath_usd){% else %}{{ ath_usd_window }}{% endif %}                                                as ath_usd,
        {% if is_incremental() %}coalesce({{ ath_observed_window }}, lk.last_known_ath_observed_at){% else %}{{ ath_observed_window }}{% endif %}                                                as ath_observed_at,
        {% if is_incremental() %}coalesce({{ atl_usd_window }}, lk.last_known_atl_usd){% else %}{{ atl_usd_window }}{% endif %}                                                as atl_usd,
        {% if is_incremental() %}coalesce({{ atl_observed_window }}, lk.last_known_atl_observed_at){% else %}{{ atl_observed_window }}{% endif %}                                                as atl_observed_at,
        {# Point-in-time: pass through as-is. NULL on gap days is correct. #}
        j.price_change_24h_usd,
        j.price_change_24h_ratio,
        j.high_24h_usd,
        j.low_24h_usd,
        j.price_feed_hash,
        j.rollup_hash,
        j.extraction_at,
        j.coingecko_observed_at,
        j.source_system,
        j.source_table
    from joined j
    {% if is_incremental() %}
    left join last_known_per_token lk
        on j.coingecko_token_id = lk.coingecko_token_id
    {% endif %}
)

select
    coingecko_token_id,
    price_date,
    price_usd,
    market_cap_usd,
    total_volume_usd,
    circulating_supply,
    total_supply,
    market_cap_rank,
    fully_diluted_valuation_usd,
    ath_usd,
    ath_observed_at,
    atl_usd,
    atl_observed_at,
    price_change_24h_usd,
    price_change_24h_ratio,
    high_24h_usd,
    low_24h_usd,
    price_feed_hash,
    rollup_hash,
    md5(concat_ws('|',
        coalesce(round(price_usd, 10)::varchar, ''),
        coalesce(round(market_cap_usd, 2)::varchar, ''),
        coalesce(round(total_volume_usd, 2)::varchar, ''),
        coalesce(round(circulating_supply, 6)::varchar, ''),
        coalesce(round(total_supply, 6)::varchar, ''),
        coalesce(market_cap_rank::varchar, ''),
        coalesce(round(fully_diluted_valuation_usd, 2)::varchar, ''),
        coalesce(round(ath_usd, 10)::varchar, ''),
        coalesce(ath_observed_at::varchar, ''),
        coalesce(round(atl_usd, 10)::varchar, ''),
        coalesce(atl_observed_at::varchar, ''),
        coalesce(round(price_change_24h_usd, 10)::varchar, ''),
        coalesce(round(price_change_24h_ratio, 10)::varchar, ''),
        coalesce(round(high_24h_usd, 10)::varchar, ''),
        coalesce(round(low_24h_usd, 10)::varchar, '')
    ))                                                   as price_observation_hash,
    source_system,
    source_table,
    coingecko_observed_at,
    extraction_at,
    current_timestamp::timestamp_ntz                     as row_created_at,
    current_timestamp::timestamp_ntz                     as row_updated_at
from forward_filled
{#
    Legacy-parity filter (Chris-ratified shape b): drop any within-window row
    whose price never landed. The per-token bounded spine already eliminates
    pre-existence NULL-price rows; this catches the edge case of a token whose
    lookback window contains a spine slot with no CoinGecko observation.
#}
where price_usd is not null
