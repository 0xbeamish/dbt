{% macro ip_geo_labels(chain) %}
    with
        data as (
            select address, country, city, chain, isp_name, count(*) as num_count
            from {{ ref("raw_quicknode_" ~ chain) }}
            group by address, country, city, chain, isp_name
        ),
        ranked_cloud_service_tag as (
            select
                address,
                country,
                city,
                chain,
                isp_name,
                num_count,
                row_number() over (
                    partition by address order by num_count desc, country asc
                ) rn
            from data
            where
                regexp_like(
                    lower(isp_name), '.*amazon.*|.*google.*|.*microsoft.*|.*oracle.*'
                )
        ),
        cloud_service_tag as (select * from ranked_cloud_service_tag where rn = 1),
        ranked_isp_tag as (
            select
                address,
                country,
                city,
                chain,
                isp_name,
                num_count,
                row_number() over (
                    partition by address order by num_count desc, country asc
                ) as rn

            from data
            where
                not regexp_like(
                    lower(isp_name), '.*amazon.*|.*google.*|.*microsoft.*|.*oracle.*'
                )
                or isp_name is null
        ),
        isp_tag as (select * from ranked_isp_tag where rn = 1),
        tags_addresses as (
            select
                address,
                chain,
                coalesce(isp_tag.city, cloud_service_tag.city) as city,
                coalesce(isp_tag.country, cloud_service_tag.country) as country,
                coalesce(isp_tag.isp_name, cloud_service_tag.isp_name) as isp_name
            from isp_tag
            full join cloud_service_tag using (address, chain)
        )
    select address, chain, city, country, subregion, region, isp_name
    from tags_addresses
    left join {{ ref("country_regions_seed") }} using (country)
{% endmacro %}
