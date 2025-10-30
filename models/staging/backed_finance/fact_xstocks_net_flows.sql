{{ 
    config(
        materialized="incremental",
        incremental_strategy="merge",
        on_schema_change="append_new_columns",
        unique_key=["date", "token"],
        snowflake_warehouse="BACKED_FINANCE",
    )
}}
WITH 
    date_symbol_spine AS (
        SELECT 
            d.date,
            s.symbol
        FROM {{ ref("dim_date_spine") }} d
        CROSS JOIN (SELECT DISTINCT symbol FROM {{ ref("xstocks_tokens") }}) s
        WHERE d.date >= '2025-06-10'
          AND d.date <= TO_DATE(SYSDATE())
    )

SELECT 
    ds.date,
    ds.symbol AS token,
    x.address AS contract_address,
    SUM(
        CASE 
            WHEN LOWER(from_address) = LOWER('1nc1nerator11111111111111111111111111111111') 
            THEN amount_native ELSE 0 
        END
    ) AS mints_native,
    SUM(
        CASE 
            WHEN LOWER(to_address) = LOWER('1nc1nerator11111111111111111111111111111111') 
            THEN amount_native ELSE 0 
        END
    ) AS burns_native, 
    SUM(
        CASE 
            WHEN LOWER(from_address) = LOWER('1nc1nerator11111111111111111111111111111111') 
            THEN amount ELSE 0 
        END
    ) AS mints,
    SUM(
        CASE 
            WHEN LOWER(to_address) = LOWER('1nc1nerator11111111111111111111111111111111') 
            THEN amount ELSE 0 
        END
    ) AS burns
FROM date_symbol_spine ds
LEFT JOIN {{ ref("xstocks_tokens") }} x 
    ON ds.symbol = x.symbol
LEFT JOIN {{ ref("fact_solana_token_transfers") }} t 
    ON DATE(t.block_timestamp) = ds.date 
    AND LOWER(t.contract_address) = LOWER(x.address)
WHERE 1=1
    AND LOWER(transaction_hash) != LOWER('2Ap4cpmV28TnntjMPv1qsbjPgVqfSCQtraUTuctssCYLdJBw5bipCv1iT2zdpZhg6ePm9Eetdwn7e6cdFLKqaqTu') -- One time mint event for NVDAx for 38,758,198,540 on 06/27 that was immediately burned on 06/30 that makes the dataset confusing
    AND LOWER(transaction_hash) != LOWER('3kYxbxX2YbhYL467shdsoq4XSgc6G8ZZHNdNYv8VdhhEWSn3z1HgJPtL2y6mgSX7JRgJsbkF6gBhWw1nDLZ8j5fY') -- Burn event for 38,758,198,540 NVDAx tokens
{% if is_incremental() %}
    AND ds.date >= (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}
GROUP BY 1, 2, 3