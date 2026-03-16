{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key="date",
        snowflake_warehouse="TRON"
    )
}}

{#
    This model calculates daily net flows for foundation and team wallets.
    Optimized to use 2 scans (inflows + outflows) with JOINs instead of 4 scans with IN subqueries.
#}

with wallet_addresses AS (
    SELECT address, wallet_type
    FROM {{ ref('dim_tron_foundation_team_wallets') }}
),

all_inflows AS (
    SELECT
        DATE_TRUNC('day', t.datetime)::date AS date,
        w.wallet_type,
        SUM(t.value) AS inflow
    FROM {{ source('TRON_SONARX', 'transactions') }} t
    INNER JOIN wallet_addresses w ON t.trx_to_address = w.address
    WHERE t.token_address = '0xtrooooooooooooooooooooooooooooooooooooon'
        AND t.contract_type = 'TransferContract'
        {% if is_incremental() %}
        AND t.datetime::date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
        {% endif %}
    GROUP BY 1, 2
),

all_outflows AS (
    SELECT
        DATE_TRUNC('day', t.datetime)::date AS date,
        w.wallet_type,
        SUM(t.value) AS outflow
    FROM {{ source('TRON_SONARX', 'transactions') }} t
    INNER JOIN wallet_addresses w ON t.trx_from_address = w.address
    WHERE t.token_address = '0xtrooooooooooooooooooooooooooooooooooooon'
        AND t.contract_type = 'TransferContract'
        {% if is_incremental() %}
        AND t.datetime::date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
        {% endif %}
    GROUP BY 1, 2
),

daily_flows AS (
    SELECT
        COALESCE(i.date, o.date) AS date,
        COALESCE(i.wallet_type, o.wallet_type) AS wallet_type,
        COALESCE(i.inflow, 0) AS inflow,
        COALESCE(o.outflow, 0) AS outflow
    FROM all_inflows i
    FULL OUTER JOIN all_outflows o
        ON i.date = o.date AND i.wallet_type = o.wallet_type
),

incremental_start AS (
    SELECT
        {% if is_incremental() %}
        (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
        {% else %}
        DATE '2018-06-25'
        {% endif %}
        AS start_date
),

date_spine AS (
    SELECT
        DATEADD(day, seq4(), start_date)::date AS date
    FROM incremental_start, TABLE(GENERATOR(ROWCOUNT => 5000))
    WHERE DATEADD(day, seq4(), start_date) <= CURRENT_DATE
)

SELECT
    ds.date,
    COALESCE(SUM(CASE WHEN df.wallet_type = 'foundation' THEN df.inflow - df.outflow END), 0) AS foundation_net_flow,
    COALESCE(SUM(CASE WHEN df.wallet_type = 'team' THEN df.inflow - df.outflow END), 0) AS team_net_flow
FROM date_spine ds
LEFT JOIN daily_flows df ON ds.date = df.date
GROUP BY 1
