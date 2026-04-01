{{
    config(
        materialized="incremental",
        snowflake_warehouse="FOUR_MEME",
        database="FOUR_MEME",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
four_meme_basic_metrics as (
    SELECT 
        date,
        dau,
        trades
    FROM {{ ref("fact_four_meme_basic_metrics") }}
)
, volume_and_fees as (
    SELECT 
        date,
        volume,
        fees
    FROM {{ ref("fact_four_meme_volume_and_fees") }}
)
, coin_minted as (
    SELECT 
        date,
        COUNT(DISTINCT mint_address) as coins_minted
    FROM {{ ref("fact_four_meme_coins_minted") }}
    GROUP BY 1
)
, tokens_migrated as (
    SELECT 
        date,
        tokens_graduated
    FROM {{ ref("fact_four_meme_tokens_migrated") }}
)
, aggregated_fdmc as (
    SELECT 
        date,
        aggregated_fdmc_usd
    FROM {{ ref("fact_four_meme_aggregated_fdmc") }}
)
, market_metrics as (
    {{ get_coingecko_metrics("four") }}
)
, date_spine as (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date between '2024-07-03' and to_date(sysdate())
)
select
    date
    , 'four_meme' as artemis_id

    -- Standardized Metrics
    -- Market Metrics
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Metrics
    , four_meme_basic_metrics.dau as dau
    , four_meme_basic_metrics.dau as launchpad_dau
    , four_meme_basic_metrics.trades as txns
    , four_meme_basic_metrics.trades as launchpad_txns

    , volume_and_fees.volume as launchpad_volumes
    , volume_and_fees.fees as launchpad_fees
    , volume_and_fees.fees as fees

    , coin_minted.coins_minted
    , tokens_migrated.tokens_graduated as tokens_graduated
    , aggregated_fdmc.aggregated_fdmc_usd as aggregated_fdmc
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join four_meme_basic_metrics using (date)
left join volume_and_fees using (date)
left join coin_minted using (date)
left join tokens_migrated using (date)
left join market_metrics using (date)
left join aggregated_fdmc using (date)
where true
{{ ez_metrics_incremental('date', backfill_date, custom_healing_days=3) }}
and date < to_date(sysdate())