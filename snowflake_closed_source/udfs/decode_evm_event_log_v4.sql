-- The change from v3 is we want to keep the bytes32 as hex and not decode into bytes
-- this only effected when topics where getting decoded. This is because its easier to
-- work with hex strings in snowflake and the byte arrays
create or replace function decode_evm_event_log_v4(event_abi variant, data string, topics variant)
returns variant
language python
runtime_version=3.9
handler='compute'
packages=('eth-abi')
as
$$
def compute(event_abi, data, topics):
    from eth_abi import decode

    # Decode bytes types
    def decode_bytes(decoded_data):
        new_decoded_data = []
        for val in decoded_data:
            if isinstance(val, bytes):
                new_decoded_data.append('0x' + val.hex())
            else:
                new_decoded_data.append(val)
        return new_decoded_data

    # Decode struct/tuples. Assumes that the tuple is at the end of the bytearray
    def decode_tuple(event, event_index, data_types, data_names, data):
        # Get the starting index of the tuple in the byte array
        tuple_start = 2 + (event_index * 64)
    
        # Get the types and names of the tuple components
        data_types = [component['type'] for component in event['components']]
        data_names = [component['name'] for component in event['components']]
    
        num_tuple_elements = len(data_types)

        # Get the ending index of the tuple in the byte array
        tuple_end = tuple_start + (num_tuple_elements * 64)
    
        # Decode the tuple
        decoded_data = decode(data_types, bytes.fromhex(data[tuple_start:tuple_end]))
    
        # Decode any bytes in the tuple
        if "bytes" in data_types:
            decoded_data = decode_bytes(decoded_data)
    
        # Map the decoded data to the names of the tuple components
        decoded = {}
        for name, value in zip(data_names, decoded_data):
            decoded[name] = value

        # Map the name of the event to the decoded tuple data
        return {event['name']: decoded}
    

    # If decoding was successful, return the decoded data and True
    # Otherwise, return a trace with the error type, function params and False
    def decode_event(event_abi: dict, data: str, topics: list[str]) -> tuple[dict, bool]:
        # Get the types for non-indexed parameters (the ones in the data field)
        data_types = [param["type"] for param in event_abi["inputs"] if not param.get("indexed", False)]
        data_names = [param["name"] for param in event_abi["inputs"] if not param.get("indexed", False)]
    
        # Decode the data
        try:
            tuple_data = None
            for i, event in enumerate(event_abi['inputs']):
                # Decode a tuple if it exists
                if event['type'] == 'tuple':
                    tuple_data = decode_tuple(event, i, data_types, data_names, data)

                    # Remove the tuple from the end of the bytearray and decode remaining bytes
                    data = data[:2 + (i * 64)]
                    data_types = data_types[:-1]
                        
            # Decode the remaining data
            decoded_data = decode(data_types, bytes.fromhex(data[2:]))
            
            # Properly decode byte strings
            if "bytes" in data_types:
                decoded_data = decode_bytes(decoded_data)

        except Exception as e:
            exception_name = type(e).__name__.lower()
            return {"exception": exception_name, "decoding": "data", "event_abi": event_abi, "data": data, "topics": topics, "types": data_types}, False
    
        # Handle indexed parameters (from topics)
        indexed_types = [param["type"] for param in event_abi["inputs"] if param.get("indexed", False)]
        indexed_names = [param["name"] for param in event_abi["inputs"] if param.get("indexed", False)]
    
        # Decode indexed parameters (starting from topics[1] as topics[0] is the event signature)
        try:
            decoded_topics = []
            for type_, topic in zip(indexed_types, topics[1:]):
                # Decode byte typed topics
                if type_ in ["bytes"]:
                    topic = bytes.fromhex(topic[2:])
                    decoded_topic = decode([type_], topic)[0]
                    decoded_topic = decode_bytes(decoded_topic)
                # Decode other topics
                elif type_ in ["bytes32"]:
                    decoded_topic = topic
                else:
                    decoded_topic = decode([type_], bytes.fromhex(topic[2:]))[0]
                
                decoded_topics.append(decoded_topic)
        except Exception as e:
            exception_name = type(e).__name__.lower()
            return {"exception": exception_name, "decoding": "topics", "event_abi": event_abi, "data": data, "topics": topics, "types": indexed_types}, False
            
        # Combine all decoded data
        decoded = {}
        
        # Add indexed decoded data
        for name, value in zip(indexed_names, decoded_topics):
            decoded[name] = value

        # Add non-indexed decoded data
        for name, value in zip(data_names, decoded_data):
            decoded[name] = value

        # Add tuple data
        if tuple_data:
            decoded.update(tuple_data)
        return decoded, True

    return decode_event(event_abi, data, topics)
$$;
