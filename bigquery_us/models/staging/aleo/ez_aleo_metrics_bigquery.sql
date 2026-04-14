{{ config(
    materialized = "incremental",
    unique_key = "date"
) }}

{% set max_date = get_max_timestamp(this, 'date') %}

WITH 
    txns_dau AS (
        SELECT
            date
            , dau
            , txns
            , new_users
            , new_returning_users_ratio
        FROM {{ ref('fact_aleo_txns_dau') }}
    )
    , fees_native AS (
        SELECT
            date
            , fees_native
        FROM {{ ref('fact_aleo_fees_revenue') }}
    )
    , private_txns AS (
        SELECT
            date
            , private_txns
            , private_transfer_volume_native
        FROM {{ ref('fact_aleo_private_txns') }}
    )
    , token_incentives_native AS (
        SELECT
            date
            , token_incentives_native
        FROM {{ ref('fact_aleo_token_incentives') }}
    )
    , active_contracts AS (
        SELECT
            date
            , active_contracts
        FROM {{ ref('fact_aleo_active_contracts') }}
    )
    , deployed_contracts AS (
        SELECT
            date
            , COUNT(DISTINCT program_id) AS deployed_contracts
        FROM {{ ref('fact_aleo_deployed_contracts') }}
        GROUP BY 1
    )
SELECT
    td.date
    , td.dau
    , td.txns
    , td.new_users
    , td.new_returning_users_ratio
    , pt.private_txns
    , pt.private_transfer_volume_native
    , fn.fees_native
    , tin.token_incentives_native
    , ac.active_contracts
    , COALESCE(dc.deployed_contracts, 0) AS deployed_contracts
FROM txns_dau td
FULL OUTER JOIN private_txns pt USING (date)
FULL OUTER JOIN fees_native fn USING (date)
FULL OUTER JOIN token_incentives_native tin USING (date)
FULL OUTER JOIN active_contracts ac USING (date)
FULL OUTER JOIN deployed_contracts dc USING (date)
WHERE 1=1
    {% if is_incremental() %}
        AND date > DATE('{{ max_date }}')
    {% endif %}