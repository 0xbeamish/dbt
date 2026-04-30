{{
    config(
        materialized="table",
        snowflake_warehouse='SOLANA'
    )
}}

SELECT
    mint,
    count(*) as total_transfers
FROM {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }}
where
    block_timestamp > date('2023-01-01')
group by 1
order by 2 desc
limit 500