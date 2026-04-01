{{
    config(
        materialized="incremental",
        snowflake_warehouse="POLYMARKET",
        unique_key="date",
        incremental_strategy="delete+insert"
    )
}}

WITH excluded_addresses AS (
    SELECT LOWER(address) AS address FROM (VALUES
        ('0x4d6e5787a570e2e5995792fbc22a151243b0d921'),
        ('0xa5ef39c3d3e10d0b270233af41cac69796b12966'),
        ('0x4d97dcd97ec945f40cf65f87097ace5ea0476045'),
        ('0xd91e80cf2e7be2e162c6513ced06f1dd0da35296'),
        ('0x4bfb41d5b3570defd03c39a9a4d8de6bd8b8982e'),
        ('0xc5d563a36ae78145c45a50134d48a1215220f80a'),
        ('0x3a3bd7bb9528e159577f7c2e685cc81a765002e2')
    ) AS t(address)
),

{% if is_incremental() %}

last_known_balances AS (
    SELECT
        address,
        token_id,
        balance * 1e6 AS balance_raw
    FROM {{ this }}
    WHERE date = (SELECT DATEADD('day', -4, MAX(date)) FROM {{ this }})
      AND balance > 0
),

new_transfers AS (
    SELECT
        date,
        address,
        token_id,
        SUM(amount) AS net_amount
    FROM {{ ref("fact_polymarket_ctf_transfers") }}
    WHERE LOWER(address) NOT IN (SELECT address FROM excluded_addresses)
      AND date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    GROUP BY 1, 2, 3
),

transfer_balance_changes AS (
    SELECT
        nt.date,
        nt.address,
        nt.token_id,
        COALESCE(lb.balance_raw, 0) + SUM(net_amount) OVER (
            PARTITION BY nt.address, nt.token_id
            ORDER BY nt.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS balance,
        LEAD(nt.date) OVER (
            PARTITION BY nt.address, nt.token_id
            ORDER BY nt.date
        ) AS next_update_date
    FROM new_transfers nt
    LEFT JOIN last_known_balances lb
        ON nt.address = lb.address AND nt.token_id = lb.token_id
),

carried_forward AS (
    SELECT
        (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }}) AS date,
        lb.address,
        lb.token_id,
        lb.balance_raw AS balance,
        CAST(NULL AS DATE) AS next_update_date
    FROM last_known_balances lb
    WHERE NOT EXISTS (
        SELECT 1 FROM new_transfers nt
        WHERE nt.address = lb.address AND nt.token_id = lb.token_id
    )
),

balance_changes AS (
    SELECT * FROM transfer_balance_changes
    UNION ALL
    SELECT * FROM carried_forward
),

{% else %}

daily_net_transfers AS (
    SELECT
        date,
        address,
        token_id,
        SUM(amount) AS net_amount
    FROM {{ ref("fact_polymarket_ctf_transfers") }}
    WHERE LOWER(address) NOT IN (SELECT address FROM excluded_addresses)
    GROUP BY 1, 2, 3
),

balance_changes AS (
    SELECT
        date,
        address,
        token_id,
        SUM(net_amount) OVER (
            PARTITION BY address, token_id
            ORDER BY date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS balance,
        LEAD(date) OVER (
            PARTITION BY address, token_id
            ORDER BY date
        ) AS next_update_date
    FROM daily_net_transfers
),

{% endif %}

date_spine AS (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= '2024-01-01'
      AND date < CURRENT_DATE()
    {% if is_incremental() %}
      AND date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
),

forward_filled AS (
    SELECT
        d.date,
        b.address,
        b.token_id,
        b.balance / 1e6 AS balance
    FROM date_spine d
    INNER JOIN balance_changes b
        ON d.date >= b.date
        AND (b.next_update_date IS NULL OR d.date < b.next_update_date)
    WHERE b.balance > 0
)

SELECT date, address, token_id, balance
FROM forward_filled
