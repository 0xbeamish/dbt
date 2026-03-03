{{
    config(
        materialized="incremental",
        unique_key="day",
        snowflake_warehouse="COLLECTOR_CRYPT",
    )
}}

WITH metrics as (
    SELECT
        DATE_TRUNC('day', BLOCK_TIMESTAMP) AS day,
        COUNT(*) as txns,
        COUNT(DISTINCT TX_FROM) as dau
    FROM {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }}
    WHERE TX_TO = 'GachazZscHZ5bn3vnq1yEC4zpYdhAYJBzuKJwSJksc9z'
    AND TX_FROM NOT IN ('BAxTk97HsaJqbnbFmTiQTaL4KSRvJ8Y65ArZCsP6vA5M',
                            '21KhtC7y2JGYvwc8dcGqTdbrudbM8fgMPJsVwxRQqdY8',
                            'DFEstpYN3fsz93AC9v2ujzPPngPgodqH2xxopuyfSsAE',
                            'HW2HRqN1pXQGH9GfP9xet4XwqtLqFyYGDNRKjUAVgh9u',
                        'HighJBfnAaqH9cKkeMErQFJZ4ATxQJwxqFupX6zaKTns',
                        'LGNDXqcm6U57QQ6Ad7icZ6oizkAVKRWrw97KwZy5nVf',
                    'EpicWWZspT1trKndbDDr29ULViN56rN5vofWSKZp8ePF',
                    'Mid9NeCpPNxP59fAdsLgMLy7BYexxXFw52ZP58Jrney',
                    'Lowq9dkpY43VpjfYeRjtKfGA6JtB7HaMmwQgXkjHLvN')
    AND MINT = 'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v'
    AND amount in (50, 250)
    {% if is_incremental() %}
        AND BLOCK_TIMESTAMP >= (select dateadd('day', -3, max(day)) from {{ this }})
    {% endif %}
    GROUP BY day
),
financial_data as (
    SELECT
        day,
        gacha_spend + fees_royalty as revenue,
        fees_royalty as fees,
        buyback,
        net_revenue
    FROM {{ ref("fact_collector_crypt_fees_data") }}
),
volume_data as (
    SELECT
        day,
        total_volume as volume
    FROM {{ ref("fact_collector_crypt_volume_data") }}
)

select
    metrics.day,
    metrics.txns,
    metrics.dau,
    volume_data.volume,
    financial_data.fees,
    financial_data.revenue,
    financial_data.buyback * -1 as expenses,
    financial_data.net_revenue as earnings
from metrics
left join financial_data using(day)
left join volume_data using(day)
