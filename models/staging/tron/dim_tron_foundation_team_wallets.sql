{{
    config(
        materialized="table",
        snowflake_warehouse="TRON"
    )
}}

{#
    This model tracks all wallet addresses associated with the TRON foundation
    and team distributions. Addresses are discovered by tracing outflows from
    known foundation and team source wallets.

    Foundation source: TSnjgPDQfuxx72iaPy82v3T8HrsN4GVJzW (last sent: 2018-06-25)
    Team sources: TMmF9dxMSGc4ez7KszamX892WjxHwPfs8g, TXAxFbydXX5B4r5ZefWQTYBy4nxoQwNfmW, TAvDfzoEVsb9vyDn3gf6n3oGmL84p5KQFF (last sent: 2018-07-02)

    IMPORTANT: This model is intentionally NOT incremental because:
    1. The wallet set is small (~2,000 addresses) and stable
    2. New wallet discovery would corrupt cumulative history in downstream models
       (int_tron_daily_wallet_flows only picks up 3 days of flows for new wallets,
       but fact_tron_issued_supply_and_float uses UNBOUNDED PRECEDING)
    3. Full refresh is needed anyway when wallets change to backfill historical flows

    OPTIMIZATION: Since all source wallets last sent TRX in July 2018, we add a
    date floor (datetime < '2019-01-01') to avoid scanning the full 5.3B row
    transactions table. This reduces scan to just the first 6 months of TRON.

    Run weekly via Dagster schedule or on-demand when wallet changes are suspected.
#}

with foundation_distribution AS (
    SELECT
        trx_to_address AS address,
        'foundation' AS wallet_type,
        MIN(datetime) AS discovered_at
    FROM {{ source('TRON_SONARX', 'transactions') }}
    WHERE token_address = '0xtrooooooooooooooooooooooooooooooooooooon'
        AND contract_type = 'TransferContract'
        AND trx_from_address = 'TSnjgPDQfuxx72iaPy82v3T8HrsN4GVJzW'
        AND trx_to_address != 'T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb'
        -- All foundation wallets were funded on 2018-06-25; source wallet last sent on 2018-06-25
        AND datetime < '2019-01-01'
    GROUP BY 1, 2

    UNION ALL

    -- Hardcoded genesis foundation wallet
    SELECT
        'TMuA6YqfCeX8EhbfYEg5y7S4DqzSJireY9' AS address,
        'foundation' AS wallet_type,
        DATE '2018-06-25' AS discovered_at
),

team_distribution AS (
    SELECT
        trx_to_address AS address,
        'team' AS wallet_type,
        MIN(datetime) AS discovered_at
    FROM {{ source('TRON_SONARX', 'transactions') }}
    WHERE token_address = '0xtrooooooooooooooooooooooooooooooooooooon'
        AND contract_type = 'TransferContract'
        AND trx_from_address IN (
            'TMmF9dxMSGc4ez7KszamX892WjxHwPfs8g',
            'TXAxFbydXX5B4r5ZefWQTYBy4nxoQwNfmW',
            'TAvDfzoEVsb9vyDn3gf6n3oGmL84p5KQFF'
        )
        AND trx_to_address != 'T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb'
        -- All team wallets were funded on 2018-07-02; source wallets last sent on 2018-07-02
        AND datetime < '2019-01-01'
    GROUP BY 1, 2
),

all_wallets AS (
    SELECT * FROM foundation_distribution
    UNION ALL
    SELECT * FROM team_distribution
),

-- Deduplicate: if address appears in both, prioritize foundation
deduplicated AS (
    SELECT
        address,
        wallet_type,
        discovered_at,
        ROW_NUMBER() OVER (
            PARTITION BY address
            ORDER BY
                CASE WHEN wallet_type = 'foundation' THEN 1 ELSE 2 END,
                discovered_at
        ) AS rn
    FROM all_wallets
)

SELECT
    address,
    wallet_type,
    discovered_at
FROM deduplicated
WHERE rn = 1
