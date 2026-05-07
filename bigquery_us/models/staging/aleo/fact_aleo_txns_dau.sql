{{ 
    config(
        materialized="incremental",
        unique_key="date",
    )
}}

{% set max_date = get_max_timestamp(this, 'date') %}

WITH
    daily_users AS (
        SELECT
            DATE(block_timestamp) AS date,
            fee_payor_address AS user_address
        FROM {{ source("ALEO_BIGQUERY", "TRANSACTION") }}
        WHERE status = 'accepted'
        {% if is_incremental() %}
            AND DATE(block_timestamp) > DATE('{{ max_date }}')
        {% endif %}
        GROUP BY 1, 2
    )
    , user_first_seen AS (
        SELECT
            user_address,
            first_seen_date
        FROM {{ref("fact_aleo_new_users")}}
    )
    , labeled_users AS (
        SELECT
            du.date,
            du.user_address,
            CASE
                WHEN du.date = ufs.first_seen_date THEN 'new'
                ELSE 'returning'
            END AS user_type
        FROM daily_users du
        INNER JOIN user_first_seen ufs
            ON du.user_address = ufs.user_address
    )
    , daily_user_metrics AS (
        SELECT
            date,
            COUNTIF(user_type = 'new') AS new_users,
            COUNTIF(user_type = 'returning') AS returning_users,
            COUNT(DISTINCT user_address) AS dau
        FROM labeled_users
        GROUP BY 1
    )
    , txn_metrics AS (
        -- Count distinct transactions at the TRANSITION level so chain_txns
        -- reconciles with fact_aleo_public_private_txns (Aleo's authoritative
        -- classification, which filters on TRANSITION.status='accepted').
        SELECT
            DATE(block_timestamp) AS date,
            COUNT(DISTINCT transaction_id) AS txns
        FROM {{ source("ALEO_BIGQUERY", "TRANSITION") }}
        WHERE status = 'accepted'
        {% if is_incremental() %}
            AND DATE(block_timestamp) > DATE('{{ max_date }}')
        {% endif %}
        GROUP BY 1
    )
SELECT
    u.date,
    u.dau,
    u.new_users,
    u.returning_users,
    u.new_users / NULLIF(u.returning_users, 0) AS new_returning_users_ratio, 
    t.txns
FROM daily_user_metrics u
LEFT JOIN txn_metrics t
    ON u.date = t.date
ORDER BY u.date