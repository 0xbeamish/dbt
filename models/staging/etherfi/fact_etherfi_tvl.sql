{{
    config(
        materialized="table",
        snowflake_warehouse="ETHERFI"
    )
}}

with liquid as (
    SELECT
        *
    FROM
        {{ref('fact_defillama_protocol_tvls')}}
    WHERE
        try_cast(defillama_protocol_id as int) = 4429
),
stake as (
    SELECT
        *
    FROM
        {{ref('fact_defillama_protocol_tvls')}}
    WHERE
        try_cast(defillama_protocol_id as int) = 2626
)
SELECT
    coalesce(s.date, l.date) as date,
    s.tvl as stake_tvl,
    coalesce(l.tvl, LAST_VALUE(l.tvl IGNORE NULLS)  OVER(ORDER BY s.DATE ASC rows between unbounded preceding and current row)) as liquid_tvl -- Data lands a day late sometimes, so forward fill latest value if so.
FROM stake s
LEFT JOIN liquid l ON l.date = s.date
WHERE s.date < to_date(sysdate())
