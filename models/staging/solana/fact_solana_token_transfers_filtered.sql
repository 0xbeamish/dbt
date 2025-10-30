{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "index"],
        snowflake_warehouse="SOLANA_XLG",
        incremental_strategy="merge"
    )
}}

WITH transfers as (
    with token_prices as (
            select
                hour::date as date,
                token_address,
                avg(price) as price
            from {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
            group by date, token_address
        )
        
        select 
            t2.block_timestamp,
            t1.block_id as block_number,
            t1.tx_id as tx_hash,
            t1.index,
            t1.tx_from as from_address,
            t1.tx_to as to_address,
            t1.amount,
            mint as token_address,
            coalesce(amount * price, 0) as amount_usd
        from {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }} t1
        inner join {{ source('SOLANA_FLIPSIDE', 'fact_blocks') }} t2 using(block_id)
        left join token_prices t5 on t1.mint = t5.token_address and t2.block_timestamp::date = t5.date
        where mint <> 'So11111111111111111111111111111111111111112'
            and t1.tx_from != t1.tx_to
            and lower(t1.tx_from) != lower('1nc1nerator11111111111111111111111111111111') -- Burn address of solana
            and lower(t1.tx_to) != lower('1nc1nerator11111111111111111111111111111111')
            {% if is_incremental() %} 
                and block_timestamp >= (
                    select dateadd('day', -3, max(block_timestamp))
                    from {{ this }}
                )
            {% endif %}
),

filtered_transfers as (
    {{ get_token_transfers_filtered_v2(
        chain='solana', 
        transfers_table='transfers', 
        limit_number=1000, 
        blacklist=(
        "o1Mw5Y3n68o8TakZFuGKLZMGjm72qv4JeoZvGiCLEvK", 
        "SRMuApVNdxXokk5GT7XD5cUUgXMBCoAz2LHeuAoKWRt",
        "GiBrdw1tF8nuJxWuhTp83ULEMY9uJkYUHQUBzwfEnw5R",
        "B584xmGMbrJz2FewT6fxNx64vQ74zrbQijHHijszSa7K",
        "NLBLjgKvSVtiporRdVEcyssTyr5oPRmjeajVJ4EGW9B"
    )
)
}}
)

SELECT 
    block_timestamp,
    block_number,
    tx_hash,
    index,
    token_address,
    from_address,
    to_address,
    amount,
    amount_usd
FROM filtered_transfers