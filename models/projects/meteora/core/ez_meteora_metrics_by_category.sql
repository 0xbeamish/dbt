{{
    config(
        materialized="table",
        snowflake_warehouse="METEORA",
        database="METEORA",
        schema="core",
        alias="ez_metrics_by_category",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with base as (
  SELECT
    date,
    OBJECT_CONSTRUCT(
      'protocol', protocol_fees,
      'lp',       lp_fees,
      'partner',  partner_fees,
      'referral', referral_fees,
      'trading',  trading_fees
    ) AS fee_obj
  FROM {{ ref('fact_meteora_metrics') }}
)
, category_data as (
    SELECT
      date,
      f.key::string   AS category,
      SUM(f.value)::float AS fees
    FROM base, LATERAL FLATTEN(input => fee_obj) f
    WHERE f.value IS NOT NULL
    GROUP BY 1, 2
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['category_data'], column_name='category') }}
)

select
    date_spine.date
    , date_spine.category
    , category_data.fees
from date_spine
left join category_data using (date, category)
