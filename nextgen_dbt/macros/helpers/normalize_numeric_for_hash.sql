{% macro normalize_numeric_for_hash(column, precision=18) %}
{#-
    Normalizes numeric values to deterministic varchar for hashing.

    Problem:
    - Float-to-varchar conversion can produce inconsistent representations
    - Scientific notation for small values: 0.00000012345 vs 1.2345e-7
    - Rounding differences between query executions
    - This causes spurious hash changes and unnecessary reprocessing

    Solution:
    - Cast to NUMBER with explicit precision
    - Round to specified decimal places
    - Convert to varchar with consistent representation
    - Handle NULLs consistently (empty string)

    Args:
        column: Column name or expression (e.g., 'p.price', 'amount / 1e18')
        precision: Number of decimal places (default: 18 for crypto precision)

    Returns:
        Deterministic varchar representation suitable for hashing

    Usage:
        -- In hash computation
        md5(concat_ws('|',
            ct.source_row_hash,
            {{ normalize_numeric_for_hash('p.price', precision=18) }},
            coalesce(p.decimals::varchar, '')
        ))

    Example Output:
        Input: 0.00000012345 (float)
        Output: '0.000000123450000000' (fixed 18 decimal places)

        Input: 1234567890.123456789 (float)
        Output: '1234567890.123456789000000000' (fixed 18 decimal places)

        Input: NULL
        Output: '' (empty string for consistent hashing)

    Reference: RAW_LAYER_HASHING_AND_AUDIT_ANALYSIS.md - Section 1.3
-#}
coalesce(
    round({{ column }}::number(38, {{ precision }}), {{ precision }})::varchar,
    ''
)
{% endmacro %}
