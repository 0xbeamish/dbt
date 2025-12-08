{{
    config(
        materialized = 'table',
        snowflake_warehouse = 'SPARK',
        enabled=False
    )
}}

{{ flipside_lending_flashloan_fees('gnosis', 'spark-v1') }}
