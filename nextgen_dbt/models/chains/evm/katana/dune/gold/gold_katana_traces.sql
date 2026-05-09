{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="KATANA",
    group="katana",
    snowflake_warehouse='NEXTGEN_KATANA_SMALL'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("bronze_katana_traces") }}
