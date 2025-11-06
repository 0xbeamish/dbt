{{ config(materialized="table", snowflake_warehouse="PLASMA") }}

-- THERE IS AN INFLATION SCHEDULE THAT HASN'T BEEN IMPLEMENTED YET. 

WITH 
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2025-08-31'
        AND date < to_date(sysdate())
    )
    , burned_supply AS (
        SELECT 
            date
            , priority_fees_native AS burns_native
        FROM {{ ref("fact_plasma_fundamental_metrics") }}
    )
    , unlocks AS (
        SELECT
            date
            , ecosystem_growth_unlocks + investors_unlocks + team_unlocks + public_sale_unlocks AS premine_unlocks_native
            , foundation_owned_supply
            , locked_supply
        FROM {{ ref("plasma_supply_unlocks") }}
    )
    , final AS (
        SELECT
            ds.date
            , COALESCE(u.premine_unlocks_native, 0) AS premine_unlocks_native
            , LAST_VALUE(u.foundation_owned_supply) IGNORE NULLS OVER (ORDER BY ds.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS foundation_owned_supply
            , LAST_VALUE(u.locked_supply) IGNORE NULLS OVER (ORDER BY ds.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS locked_supply
            , SUM(bs.burns_native) OVER (ORDER BY date) AS cumulative_burns_native
        FROM date_spine ds
        LEFT JOIN burned_supply bs USING (date)
        LEFT JOIN unlocks u USING (date) 
    )
SELECT
    f.date
    , f.premine_unlocks_native
    , 10000000000 - f.cumulative_burns_native AS total_supply_native
    , total_supply_native - f.foundation_owned_supply AS outstanding_supply_native
    , outstanding_supply_native - f.locked_supply AS circulating_supply_native
FROM final f
