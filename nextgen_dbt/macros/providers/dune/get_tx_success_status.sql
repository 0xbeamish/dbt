{% macro get_tx_success_status(status_column) %}
    {#-
        Convert transaction receipt status to boolean.
        
        Goldsky (and some other providers) provide receipt_status as a string:
        - '1' = success
        - '0' = failure
        - null = unknown
        
        This macro standardizes the conversion to boolean for consistency across chains.
        
        Args:
            status_column: Column name or expression that contains the receipt_status value
        
        Returns:
            Boolean: true if status = '1', false if status = '0', null otherwise
        
        Usage:
            {{ get_tx_success_status('rt.receipt_status') }} as tx_succeeded
    -#}
    case
        when {{ status_column }} = '1' then true
        when {{ status_column }} = '0' then false
        else null
    end::boolean
{% endmacro %}

