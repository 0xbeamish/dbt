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
    , public_private_txns AS (
        SELECT
            date
            , public_txns
            , private_txns
            , private_transfer_volume_native
        FROM {{ ref('fact_aleo_public_private_txns') }}
    )
    , bridge_volume AS (
        -- inflow / outflow / bridge_volume match the repo-wide convention
        -- (Optimism, CCTP, Arbitrum, Stargate). bridge_volume = gross (in + out).
        -- Consumers needing signed net flow can compute (inflow - outflow) downstream.
        SELECT
            DATE(block_timestamp) AS date
            , SUM(IF(direction = 'INBOUND', amount_usd, 0)) AS inflow
            , SUM(IF(direction = 'OUTBOUND', amount_usd, 0)) AS outflow
            , SUM(amount_usd) AS bridge_volume
        FROM {{ ref('fact_aleo_bridge_volume') }}
        GROUP BY 1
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
    , ppt.public_txns
    , ppt.private_txns
    , ppt.private_transfer_volume_native
    , bv.inflow
    , bv.outflow
    , bv.bridge_volume
    , fn.fees_native
    , tin.token_incentives_native
    , ac.active_contracts
    , COALESCE(dc.deployed_contracts, 0) AS deployed_contracts
FROM txns_dau td
FULL OUTER JOIN public_private_txns ppt USING (date)
FULL OUTER JOIN bridge_volume bv USING (date)
FULL OUTER JOIN fees_native fn USING (date)
FULL OUTER JOIN token_incentives_native tin USING (date)
FULL OUTER JOIN active_contracts ac USING (date)
FULL OUTER JOIN deployed_contracts dc USING (date)
WHERE 1=1
    {% if is_incremental() %}
        AND date > DATE('{{ max_date }}')
    {% endif %}