{{ 
    config(
        materialized = 'table',
        snowflake_warehouse = 'SPARK'
    )
}}

{{ flipside_lending_flashloan_fees('gnosis', 'spark-v1') }}