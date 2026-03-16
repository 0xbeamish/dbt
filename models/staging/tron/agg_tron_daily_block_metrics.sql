{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key="date",
        snowflake_warehouse="TRON"
    )
}}

{#
    This model calculates daily block metrics (rewards and burned TRX) incrementally.
    Optimized to avoid scanning the full blocks table on every run.

    The fact model applies UNBOUNDED PRECEDING window functions on top of this
    to compute cumulative values.

    NOTE: This model computes similar data to fact_tron_mints_and_burns but is kept
    separate because:
    1. fact_tron_mints_and_burns uses TRON_LG warehouse (heavier than needed here)
    2. Different column names (daily_rewards vs trx_created, daily_burned_trx vs trx_burned)
    3. Keeps the supply pipeline independent to avoid coupling with other consumers
    4. Can be optimized independently without affecting fact_tron_mints_and_burns
#}

with blocks AS (
    SELECT
        DATE_TRUNC('day', datetime)::date AS date,
        block_number,
        trx_burned,
        CASE
            WHEN block_number < 14228706 THEN 32
            WHEN block_number < 59200000 THEN 16
            ELSE 8
        END AS block_rewards,
        CASE
            WHEN block_number < 14228706 THEN 16
            WHEN block_number < 59200000 THEN 160
            ELSE 128
        END AS voting_rewards
    FROM {{ source('TRON_SONARX', 'blocks') }}
    {% if is_incremental() %}
    WHERE datetime::date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
),

daily_metrics AS (
    SELECT
        date,
        SUM(block_rewards + voting_rewards) AS daily_rewards,
        COALESCE(SUM(trx_burned), 0) AS daily_burned_trx,
        MAX(block_number) AS max_block_number
    FROM blocks
    GROUP BY 1
)

SELECT
    date,
    daily_rewards,
    daily_burned_trx,
    max_block_number
FROM daily_metrics
