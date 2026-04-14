{% macro timezone_buckets(chain) %}
    with
        buckets as (
            select
                address,
                -- Americas bucket (12:00-20:00 in New York time corresponds to UTC
                -- 17:00-01:00)
                coalesce(hour_17, 0)
                + coalesce(hour_18, 0)
                + coalesce(hour_19, 0)
                + coalesce(hour_20, 0)
                + coalesce(hour_21, 0)
                + coalesce(hour_22, 0)
                + coalesce(hour_23, 0)
                + coalesce(hour_00, 0)
                + coalesce(hour_01, 0) as americas,
                -- EMEA bucket (12:00-20:00 in London time corresponds to UTC
                -- 12:00-20:00)
                coalesce(hour_12, 0)
                + coalesce(hour_13, 0)
                + coalesce(hour_14, 0)
                + coalesce(hour_15, 0)
                + coalesce(hour_16, 0)
                + coalesce(hour_17, 0)
                + coalesce(hour_18, 0)
                + coalesce(hour_19, 0)
                + coalesce(hour_20, 0) as emea,
                -- apac bucket (12:00-20:00 in Tokyo time corresponds to UTC
                -- 03:00-11:00)
                coalesce(hour_03, 0)
                + coalesce(hour_04, 0)
                + coalesce(hour_05, 0)
                + coalesce(hour_06, 0)
                + coalesce(hour_07, 0)
                + coalesce(hour_08, 0)
                + coalesce(hour_09, 0)
                + coalesce(hour_10, 0)
                + coalesce(hour_11, 0) as apac
            from {{ ref("dim_" ~ chain ~ "_geo_timezone_histogram") }}
        ),
        tagged_addresses as (
            select
                address,
                '{{chain}}' as chain,
                case
                    when americas >= 0.7 * (americas + emea + apac)
                    then 'americas'
                    when emea >= 0.7 * (americas + emea + apac)
                    then 'emea'
                    when apac >= 0.7 * (americas + emea + apac)
                    then 'apac'
                end as region
            from buckets
        )
    select address, chain, region
    from tagged_addresses
    where region is not null
{% endmacro %}
