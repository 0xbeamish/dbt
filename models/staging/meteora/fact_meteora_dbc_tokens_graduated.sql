{{
    config(
        materialized="incremental",
        unique_key=["date", "migrated_token"],
        snowflake_warehouse="METEORA",
    )
}}

SELECT
    DISTINCT
    BLOCK_TIMESTAMP::date AS date,
    IFF(a.value:name::string = 'base_mint', a.value:pubkey::string, NULL) AS migrated_token
FROM {{ source('SOLANA_FLIPSIDE', 'ez_events_decoded') }} AS e,
     LATERAL FLATTEN(input => e.decoded_instruction:accounts) AS a,
     LATERAL FLATTEN(input => e.signers) AS s
WHERE LOWER(e.program_id) = LOWER('dbcij3LWUppWqq96dh6gJWwBifmcGfLSB5D4DuSMaqN')
AND s.value::STRING IN (
  'CQdrEsYAxRqkwmpycuTwnMKggr3cr9fqY8Qma4J9TudY',
  'DeQ8dPv6ReZNQ45NfiWwS5CchWpB2BVq1QMyNV8L2uSW'
)
AND migrated_token IS NOT NULL
{% if is_incremental() %}
    AND block_timestamp::date > (select dateadd('day', -3, max(date)) from {{ this }})
{% else %}
    AND block_timestamp::date >= '2025-04-25'
{% endif %}
