{{
    config(
        materialized = 'table',
        snowflake_warehouse = 'SPARK'
    )
}}

{{ flipside_lending_flashloan_fees('ethereum', 'spark-v1') }}