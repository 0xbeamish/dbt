{% macro exchange_model(chain) %}
    with
        exchange_labels as (
            select * from {{ ref("dim_exchange_metadata") }} where chain = '{{ chain }}'
        ),
        geo_tagged_transfers as (
            select
                interactions.from_address as address,
                interactions.chain,
                exchange_id,
                country,
                subregion,
                region,
                initial_interaction_timestamp,
                num_transfers
            from
                {{ ref("agg_" ~ chain ~ "_interactions_by_destination_and_symbol") }} interactions
            inner join
                exchange_labels
                on lower(to_address) = lower(address)
                and deposit_wallet = 'true'

            union all
            select
                interactions.to_address as address,
                interactions.chain,
                exchange_id,
                country,
                subregion,
                region,
                initial_interaction_timestamp,
                num_transfers
            from
                {{ ref("agg_" ~ chain ~ "_interactions_by_destination_and_symbol") }} interactions
            inner join
                exchange_labels
                on lower(from_address) = lower(address)
                and withdraw_wallet = 'true'
        ),
        timestamp_exchange_filter as (
            select
                address, chain, exchange_id, country, subregion, region, num_transfers
            from geo_tagged_transfers
            where
                (initial_interaction_timestamp < '2021-01-01' and exchange_id = 'bitso')
                or exchange_id not in ('bitso')
        ),
        grouped_geo_tagged_transfers as (
            select
                address,
                chain,
                country,
                subregion,
                region,
                sum(num_transfers) as num_transfers
            from timestamp_exchange_filter
            group by 1, 2, 3, 4, 5
        ),
        ranked_geo_tagged_transfers as (
            select
                address,
                chain,
                country,
                subregion,
                region,
                num_transfers,
                row_number() over (
                    partition by address order by num_transfers desc
                ) as rn
            from grouped_geo_tagged_transfers
        )
    select address, chain, country, subregion, region
    from ranked_geo_tagged_transfers
    where rn = 1
{% endmacro %}
