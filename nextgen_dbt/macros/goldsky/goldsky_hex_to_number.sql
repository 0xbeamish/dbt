{% macro goldsky_hex_to_number(column, default_value=0) %}
    {#-
        Convert Goldsky hex string (0x prefix) or decimal string to number.

        Goldsky provides many numeric values as strings in RAW data, which may be:
        - Hex strings with 0x prefix (e.g., '0x1a2b3c')
        - Decimal strings (e.g., '12345')
        - Empty strings or null

        This macro standardizes the conversion to number for consistency across chains.

        Args:
            column: Column name or expression containing the string value
            default_value: Value to use if null/empty (default: 0). Set to none for nullable output.

        Returns:
            number(38,0): The converted numeric value

        Usage:
            {{ goldsky_hex_to_number('rb.gas_used') }} as gas_used
            {{ goldsky_hex_to_number('rb.gas_used', default_value=none) }} as gas_used_nullable
    -#}
    {% if default_value is not none %}
    coalesce(
    {% endif %}
        case
            when {{ column }} is null or trim({{ column }}) = '' then null
            when upper(trim({{ column }})) like '0X%' then try_to_number(trim({{ column }}), 16)
            else try_cast(trim({{ column }}) as number)
        end
    {% if default_value is not none %}
        ,
        {{ default_value }}
    )
    {% endif %}
{% endmacro %}

