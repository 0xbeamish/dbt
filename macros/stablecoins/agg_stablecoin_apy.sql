{% macro generate_l7d_score(raw_apy, unique_key) %}

{% if raw_apy == 'fact_vaults_fyi_apy' %}  
    with avg_tvl as (
        select
            {{ unique_key }} as id
            , chain
            , avg(tvl) as avg_tvl_l7d
        from {{ ref(raw_apy) }}
        where extraction_timestamp >= dateadd(day, -7, current_date)
        group by id, chain
    ),

    daily_avg as (
    select
        {{ unique_key }} as id,
        chain,
        date_trunc('day', extraction_timestamp) as day,
        avg(apy) * 100 as daily_avg_apy
    from {{ ref(raw_apy) }}
    where extraction_timestamp >= dateadd(day, -7, current_date)
    group by id, chain, date_trunc('day', extraction_timestamp)
    ),

    l7d as (
    select
        id,
        chain,
        ARRAY_AGG(
        ARRAY_CONSTRUCT(
            DATE_PART(EPOCH_SECOND, day::TIMESTAMP_NTZ),
            ROUND(daily_avg_apy::NUMBER(38, 18), 6)
        )
        ) WITHIN GROUP (ORDER BY day ASC) AS daily_avg_apy_l7d
    from daily_avg
    group by id,chain
    )

    select
        f.{{ unique_key }} as id,
        f.name,
        f.chain,
        case 
            when a.avg_tvl_l7d >= 1e9 then 5.0
            when a.avg_tvl_l7d >= 5e8 then 4.5
            when a.avg_tvl_l7d >= 1e8 then 4.0
            when a.avg_tvl_l7d >= 5e7 then 3.5
            when a.avg_tvl_l7d >= 1e7 then 3.0
            when a.avg_tvl_l7d >= 5e6 then 2.5
            when a.avg_tvl_l7d >= 1e6 then 2.0
            when a.avg_tvl_l7d >= 5e5 then 1.5
            else 1.0
        end as tvl_score,
        l.daily_avg_apy_l7d,
        f.extraction_timestamp
    from {{ ref(raw_apy) }} f
    left join avg_tvl a 
    on a.id = f.id
    and a.chain = f.chain
    left join l7d l
    on l.id = f.id
    and l.chain = f.chain
    qualify row_number() over (partition by f.id, f.chain order by extraction_timestamp desc) = 1
{% else %}
    (
    with avg_tvl as (
        select
            {{ unique_key }} as id,
            avg(tvl) as avg_tvl_l7d
        from {{ ref(raw_apy) }}
        where extraction_timestamp >= dateadd(day, -7, current_date)
        group by id
    ),

    daily_avg as (
        select
            {{ unique_key }} as id,
            date_trunc('day', extraction_timestamp) as day,
            avg(apy) * 100 as daily_avg_apy
        from {{ ref(raw_apy) }}
        where extraction_timestamp >= dateadd(day, -7, current_date)
        group by id, date_trunc('day', extraction_timestamp)
    ),

    l7d as (
        select
            id,
            ARRAY_AGG(
                ARRAY_CONSTRUCT(
                    DATE_PART(EPOCH_SECOND, day::TIMESTAMP_NTZ),
                    ROUND(COALESCE(daily_avg_apy, 0)::NUMBER(38, 18), 6)
                )
            ) WITHIN GROUP (ORDER BY day ASC) AS daily_avg_apy_l7d
        from daily_avg
        group by id
    )

    select
        f.{{ unique_key }} as id,
        f.type,
        case 
            when a.avg_tvl_l7d >= 1e9 then 5.0
            when a.avg_tvl_l7d >= 5e8 then 4.5
            when a.avg_tvl_l7d >= 1e8 then 4.0
            when a.avg_tvl_l7d >= 5e7 then 3.5
            when a.avg_tvl_l7d >= 1e7 then 3.0
            when a.avg_tvl_l7d >= 5e6 then 2.5
            when a.avg_tvl_l7d >= 1e6 then 2.0
            when a.avg_tvl_l7d >= 5e5 then 1.5
            else 1.0
        end as tvl_score,
        l.daily_avg_apy_l7d,
        f.extraction_timestamp
    from {{ ref(raw_apy) }} f
    left join avg_tvl a on a.id = f.{{ unique_key }}
    left join l7d l on l.id = f.{{ unique_key }}
    qualify row_number() over (partition by f.{{ unique_key }} order by extraction_timestamp desc) = 1
    )
{% endif %}
{% endmacro %}
