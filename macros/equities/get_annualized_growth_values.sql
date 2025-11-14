{% macro get_annualized_growth_values(table_name, date_col='date', metric_col='metric') %}

    with fact as (
        select
            {{ date_col }}::date as date
            , {{ metric_col }} as metric
            , extract(year from {{ date_col }}) as year
            , extract(quarter from {{ date_col }}) as quarter
        from {{ ref(table_name) }}
    )
    
    , quarterly as (
        select
            year
            , quarter
            , max(date) as quarter_end_date
            , max(metric) as quarter_metric
        from fact
        group by year, quarter
    )
    
    , quarterly_growth as (
        select
            year
            , quarter
            , quarter_end_date
            , quarter_metric
            , quarter_metric * 4 as annualized_metric
            , lag(quarter_metric * 4, 1) over (
                order by quarter_end_date
            ) as prev_quarter_annualized_metric
            , lag(quarter_metric * 4, 4) over (
                order by quarter_end_date
            ) as prev_year_same_quarter_annualized_metric
        from quarterly
    )
    
    , quarterly_growth_with_rates as (
        select
            year
            , quarter
            , quarter_end_date
            , quarter_metric
            , annualized_metric
            , prev_quarter_annualized_metric
            , prev_year_same_quarter_annualized_metric
            , case
                when prev_quarter_annualized_metric is not null
                     and prev_quarter_annualized_metric <> 0
                then annualized_metric / prev_quarter_annualized_metric - 1
            end as qoq_annualized_metric_growth
            , case
                when prev_year_same_quarter_annualized_metric is not null
                     and prev_year_same_quarter_annualized_metric <> 0
                then annualized_metric / prev_year_same_quarter_annualized_metric - 1
            end as yoy_annualized_metric_growth
        from quarterly_growth
    )

    select
        f.date
        , f.metric as {{ metric_col }}
        , g.annualized_metric as {{ metric_col }}_annualized
        , g.qoq_annualized_metric_growth as qoq_{{ metric_col }}_annualized_growth
        , g.yoy_annualized_metric_growth as yoy_{{ metric_col }}_annualized_growth
        , g.year
        , g.quarter
    from fact f
    left join quarterly_growth_with_rates g
        on f.year = g.year
        and f.quarter = g.quarter

{% endmacro %}
