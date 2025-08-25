{{ config(
    materialized='table',
    snowflake_warehouse='CARDANO'
) }}

/*
    "circulation": "35356538084557689",
    "deposits_drep": "468500000000",
    "deposits_proposal": "100000000000",
    "deposits_stake": "4377476000000",
    "epoch_no": 564,
    "fees": "64359325919",
    "reserves": "7107661935971911",
    "reward": "748928005518913",
    "supply": "37892338064028089",
    "treasury": "1781861638625568"
*/
with
    max_extraction as (
        select max(extraction_date) as max_date
        from {{ source("PROD_LANDING", "raw_cardano_supply_data") }}
    ), 

    date_spine as (
        select date_trunc('day', block_time) as date, epoch_no
        from {{ ref("fact_cardano_tx") }}
        group by 1, 2
    ), 
    final as (
        select
            date,
            value:epoch_no::integer as epoch_no,
            value:reserves::number / 1e6 as uncreated_supply_native,
            value:reward::number / 1e6 as locked_rewards,
            value:supply::number / 1e6 as total_supply_native,
            value:treasury::number / 1e6 as treasury_native, 
            45000000000 as max_supply_native
        from
            {{ source("PROD_LANDING", "raw_cardano_supply_data") }},
            lateral flatten(input => parse_json(source_json))
        join date_spine on date_spine.epoch_no = value:epoch_no::integer
        where extraction_date = (select max_date from max_extraction)
        qualify row_number() over (partition by date order by epoch_no desc) = 1
    )
select
    date
    , treasury_native
    , locked_rewards AS gross_emissions_native
    , max_supply_native
    , total_supply_native
    , total_supply_native - treasury_native as issued_supply_native
    , issued_supply_native - locked_rewards as circulating_supply_native
from final