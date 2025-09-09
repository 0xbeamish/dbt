{{ 
    config(
        materialized="incremental",
        snowflake_warehouse="HELIUM",
        incremental_strategy="merge",
        unique_key='date'
    )
}}

with historic_hnt_mints as (
    select 
        date,
        emissions_native_to_total
    from {{ ref("fact_helium_gross_emissions") }}
    where date < '2025-08-01'
)
, current_hnt_mints_by_tx as (
    select
        *,
        instruction:"parsed"."info"."amount"::NUMBER / 1e8 as mint_amount
    from {{ source("SOLANA_FLIPSIDE", "fact_events_inner") }}
    where instruction_program_id = 'tuktukUrfhXT6ZT77QTU8RQtvgL967uRuVagWF57zVA'
    and event_type = 'mintTo'
    and block_timestamp > '2025-01-29 14:00:00.000'::TIMESTAMP  
    {% if is_incremental() %}
    and block_timestamp::date >= (SELECT DATEADD('day', -4, MAX(date)) FROM {{ this }})
    {% endif %}
)
, daily_hnt_mints as (
    select
        block_timestamp::date as date,
        sum(mint_amount) as daily_hnt_minted,
    from current_hnt_mints_by_tx
    group by date
) 
, hnt_burns as (
    select
        *,
        instruction:"parsed"."info"."amount"::NUMBER / 1e8 as burn_amount
    from {{ source("SOLANA_FLIPSIDE", "fact_events_inner") }}
    where instruction_program_id = 'credMBJhYFzfn7NxBMdU4aUqFggAjgztaCcv2Fo6fPT'
    and event_type = 'burn'
    and instruction:"parsed"."info"."mint"::STRING = 'hntyVP6YFm1Hg25TN9WGLqM12b8TQmcknKrdu1oxWux'
    and block_timestamp > '2025-07-31 14:00:00.000'::TIMESTAMP 
    {% if is_incremental() %}
    and block_timestamp::date >= (SELECT DATEADD('day', -4, MAX(date)) FROM {{ this }})
    {% endif %}
)
, hnt_burns_current as (
    select
        block_timestamp::date as date,
        sum(burn_amount) as daily_hnt_burned_for_dc_credits
    from hnt_burns
    group by date
)
, hnt_burns_historic as (
    select 
        date,
        hnt_burned
    from {{ ref("fact_helium_token_burns") }}
) 
, hnt_burns_from_mints as (
    select
        *,
        instruction:"parsed"."info"."amount"::NUMBER / 1e8 as burns_for_mints
    from {{ source("SOLANA_FLIPSIDE", "fact_events_inner") }}
    where instruction_program_id = 'tuktukUrfhXT6ZT77QTU8RQtvgL967uRuVagWF57zVA'
    and instruction:"parsed"."info"."mint"::STRING = 'hntyVP6YFm1Hg25TN9WGLqM12b8TQmcknKrdu1oxWux'
    and event_type = 'burn'
    {% if is_incremental() %}
    and block_timestamp::date >= (SELECT DATEADD('day', -4, MAX(date)) FROM {{ this }})
    {% endif %}
)
, daily_hnt_burns_from_mints as (
    select
        block_timestamp::date as date,
        sum(burns_for_mints) as daily_burns_for_mints
    from hnt_burns_from_mints
    group by date
)

, date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    {% if is_incremental() %}
    -- CRITICAL: This is what limits processing to only recent dates
    where date >= (SELECT DATEADD('day', -4, MAX(date)) FROM {{ this }})
      and date <= to_date(sysdate()) - 1
    {% else %}
    -- Full refresh: all historical dates
    where date between (select min(date) from historic_hnt_mints) 
      and to_date(sysdate()) - 1
    {% endif %}
)
, final_data as (
    select 
        date,
        coalesce(daily_hnt_minted, emissions_native_to_total) as daily_hnt_mints,
        coalesce(hnt_burned, daily_hnt_burned_for_dc_credits) as daily_hnt_burns_for_dc,
        coalesce(daily_burns_for_mints, 0) as daily_hnt_burns_for_mints,
        daily_hnt_burns_for_dc + daily_hnt_burns_for_mints as daily_hnt_burns
    from date_spine
    left join historic_hnt_mints using(date)
    left join daily_hnt_mints using(date)
    left join hnt_burns_historic using(date)
    left join hnt_burns_current using(date)
    left join daily_hnt_burns_from_mints using(date)
)
-- CRITICAL: Get previous cumulative values to build upon
{% if is_incremental() %}
, cumulative_base as (
    select 
        coalesce(max(cumulative_hnt_mints), 0) as prev_cumulative_mints,
        coalesce(max(cumulative_hnt_burns_for_dc), 0) as prev_cumulative_burns_dc,
        coalesce(max(cumulative_hnt_burns), 0) as prev_cumulative_burns
    from {{ this }}
    where date = (
        -- Get the cumulative values from the day before our reprocessing window
        SELECT DATEADD('day', -4, MAX(date)) FROM {{ this }}
    )
)
{% endif %}
select 
    date,
    daily_hnt_mints,
    daily_hnt_burns_for_dc,
    daily_hnt_burns_for_mints,
    daily_hnt_burns,
    
    {% if is_incremental() %}
    -- For incremental: Add new values to the previous cumulative base
    (select prev_cumulative_mints from cumulative_base) + 
    SUM(COALESCE(daily_hnt_mints, 0)) OVER (ORDER BY date ROWS UNBOUNDED PRECEDING) AS cumulative_hnt_mints,
    
    (select prev_cumulative_burns_dc from cumulative_base) + 
    SUM(COALESCE(daily_hnt_burns_for_dc, 0)) OVER (ORDER BY date ROWS UNBOUNDED PRECEDING) AS cumulative_hnt_burns_for_dc,
    
    (select prev_cumulative_burns from cumulative_base) + 
    SUM(COALESCE(daily_hnt_burns, 0)) OVER (ORDER BY date ROWS UNBOUNDED PRECEDING) AS cumulative_hnt_burns
    
    {% else %}
    -- For full refresh: Calculate from scratch
    SUM(COALESCE(daily_hnt_mints, 0)) OVER (ORDER BY date ROWS UNBOUNDED PRECEDING) AS cumulative_hnt_mints,
    SUM(COALESCE(daily_hnt_burns_for_dc, 0)) OVER (ORDER BY date ROWS UNBOUNDED PRECEDING) AS cumulative_hnt_burns_for_dc,
    SUM(COALESCE(daily_hnt_burns, 0)) OVER (ORDER BY date ROWS UNBOUNDED PRECEDING) AS cumulative_hnt_burns
    {% endif %}
    
from final_data
