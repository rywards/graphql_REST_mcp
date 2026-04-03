import os
import json
import csv
import base64
from typing import Any
from pathlib import Path
from datetime import datetime

import httpx
import pandas as pd
from fastapi import FastAPI
from fastmcp import FastMCP
from graphql import (
    GraphQLList,
    GraphQLNonNull,
    GraphQLObjectType,
    Undefined,
    build_client_schema,
    get_introspection_query,
    print_schema,
)

APP_NAME = os.getenv("APP_NAME", "local-mcp-server")


def _float_env(name: str, default: float) -> float:
    try:
        return float(os.getenv(name, str(default)))
    except (TypeError, ValueError):
        return default


GRAPHQL_TIMEOUT_SECONDS = _float_env("GRAPHQL_TIMEOUT_SECONDS", 30.0)
REST_TIMEOUT_SECONDS = _float_env("REST_TIMEOUT_SECONDS", 30.0)


def _load_json_object(raw: str | None, label: str) -> dict[str, Any]:
    if raw is None or raw.strip() == "":
        return {}

    parsed = json.loads(raw)
    if not isinstance(parsed, dict):
        raise ValueError(f"{label} must be a JSON object")
    return parsed


def _graphql_headers(headers_json: str | None = None) -> dict[str, str]:
    headers = _load_json_object(os.getenv("GRAPHQL_HEADERS_JSON", "{}"), "GRAPHQL_HEADERS_JSON")
    if headers_json:
        headers.update(_load_json_object(headers_json, "headers_json"))
    return {str(k): str(v) for k, v in headers.items()}


def _unwrap_type(graphql_type: Any) -> Any:
    current = graphql_type
    while isinstance(current, (GraphQLNonNull, GraphQLList)):
        current = current.of_type
    return current


def _selection_for_type(graphql_type: Any, depth: int, max_depth: int, visited: set[str]) -> str:
    base_type = _unwrap_type(graphql_type)
    if not isinstance(base_type, GraphQLObjectType) or depth >= max_depth or base_type.name in visited:
        return ""

    next_visited = set(visited)
    next_visited.add(base_type.name)
    fields: list[str] = []

    for field_name, field in base_type.fields.items():
        nested = _selection_for_type(field.type, depth + 1, max_depth, next_visited)
        fields.append(f"{field_name} {nested}" if nested else field_name)

        # Keep generated queries practical and bounded.
        if len(fields) >= 8:
            break

    if not fields:
        return ""

    return "{ " + " ".join(fields) + " }"


async def _graphql_request(
    endpoint: str,
    payload: dict[str, Any],
    headers: dict[str, str],
    timeout_seconds: float,
) -> dict[str, Any]:
    async with httpx.AsyncClient(timeout=timeout_seconds, follow_redirects=True) as client:
        response = await client.post(endpoint, json=payload, headers=headers)

    try:
        parsed = response.json()
    except ValueError:
        parsed = {"raw": response.text}

    return {
        "status_code": response.status_code,
        "ok": response.is_success,
        "response": parsed,
    }


def _extract_path(data: Any, data_path: str | None) -> Any:
    if not data_path:
        return data

    current = data
    for token in data_path.split("."):
        if token == "":
            continue
        if isinstance(current, list) and token.isdigit():
            idx = int(token)
            if idx < 0 or idx >= len(current):
                raise ValueError(f"Path index out of range at '{token}'")
            current = current[idx]
            continue
        if isinstance(current, dict) and token in current:
            current = current[token]
            continue
        raise ValueError(f"Path token '{token}' not found")
    return current


def _flatten_record(value: Any, prefix: str = "", separator: str = ".") -> dict[str, Any]:
    if isinstance(value, dict):
        output: dict[str, Any] = {}
        for key, sub in value.items():
            key_path = f"{prefix}{separator}{key}" if prefix else str(key)
            output.update(_flatten_record(sub, key_path, separator))
        return output
    if isinstance(value, list):
        output = {}
        for idx, sub in enumerate(value):
            key_path = f"{prefix}{separator}{idx}" if prefix else str(idx)
            output.update(_flatten_record(sub, key_path, separator))
        return output
    return {prefix or "value": value}


def _rows_from_data(data: Any, separator: str = ".", max_rows: int = 10000) -> list[dict[str, Any]]:
    if isinstance(data, list):
        rows = [_flatten_record(item, separator=separator) for item in data]
    else:
        rows = [_flatten_record(data, separator=separator)]

    if len(rows) > max_rows:
        rows = rows[:max_rows]
    return rows


def _columns_from_rows(rows: list[dict[str, Any]]) -> list[str]:
    seen: set[str] = set()
    columns: list[str] = []
    for row in rows:
        for key in row.keys():
            if key not in seen:
                seen.add(key)
                columns.append(key)
    return columns


def _ensure_output_path(output_path: str | None, prefix: str, suffix: str) -> Path:
    if output_path:
        path = Path(output_path)
    else:
        export_dir = Path("/tmp/exports")
        export_dir.mkdir(parents=True, exist_ok=True)
        timestamp = datetime.utcnow().strftime("%Y%m%d%H%M%S")
        path = export_dir / f"{prefix}_{timestamp}{suffix}"

    path.parent.mkdir(parents=True, exist_ok=True)
    return path


def _jsonable(value: Any) -> Any:
    if isinstance(value, (str, int, float, bool)) or value is None:
        return value
    if isinstance(value, dict):
        return {str(k): _jsonable(v) for k, v in value.items()}
    if isinstance(value, list):
        return [_jsonable(v) for v in value]
    return str(value)

# stateless_http=True and json_response=True are intentional for local development.
# Removes session management overhead and simplifies debugging.
# If deploying as a shared remote service, revisit these flags.
mcp = FastMCP(APP_NAME, stateless_http=True, json_response=True)
mcp_app = mcp.http_app(path="/mcp")
app = FastAPI(title=APP_NAME, lifespan=mcp_app.lifespan)


@mcp.tool(description="Simple health probe tool to verify MCP round-trip behavior.")
def ping(message: str = "pong") -> dict[str, str]:
    return {"message": message}


@mcp.tool(description="Introspects a GraphQL endpoint and returns root operations plus optional SDL.")
async def graphql_introspect(
    endpoint: str | None = None,
    includeSDL: bool = False,
    headers_json: str | None = None,
) -> dict[str, Any]:
    target_endpoint = endpoint or os.getenv("GRAPHQL_ENDPOINT")
    if not target_endpoint:
        return {
            "ok": False,
            "error": "No endpoint provided. Pass endpoint or set GRAPHQL_ENDPOINT.",
        }

    result = await _graphql_request(
        endpoint=target_endpoint,
        payload={"query": get_introspection_query(descriptions=False)},
        headers=_graphql_headers(headers_json),
        timeout_seconds=GRAPHQL_TIMEOUT_SECONDS,
    )

    body = result.get("response", {})
    data = body.get("data") if isinstance(body, dict) else None
    schema_data = data.get("__schema") if isinstance(data, dict) else None

    if not isinstance(schema_data, dict):
        return {
            "ok": False,
            "endpoint": target_endpoint,
            "status_code": result["status_code"],
            "response": body,
        }

    root_operations = {
        "query": (schema_data.get("queryType") or {}).get("name"),
        "mutation": (schema_data.get("mutationType") or {}).get("name"),
        "subscription": (schema_data.get("subscriptionType") or {}).get("name"),
    }

    output: dict[str, Any] = {
        "ok": True,
        "endpoint": target_endpoint,
        "status_code": result["status_code"],
        "root_operations": root_operations,
    }

    if includeSDL:
        output["sdl"] = print_schema(build_client_schema(data))

    return output


@mcp.tool(description="Builds a draft GraphQL operation from endpoint schema metadata.")
async def graphql_build_query(
    endpoint: str | None = None,
    operationType: str = "query",
    field: str | None = None,
    maxDepth: int = 2,
    headers_json: str | None = None,
) -> dict[str, Any]:
    target_endpoint = endpoint or os.getenv("GRAPHQL_ENDPOINT")
    if not target_endpoint:
        return {
            "ok": False,
            "error": "No endpoint provided. Pass endpoint or set GRAPHQL_ENDPOINT.",
        }

    operation_type = operationType.lower().strip()
    if operation_type not in {"query", "mutation", "subscription"}:
        return {"ok": False, "error": "operationType must be query, mutation, or subscription."}

    introspection = await _graphql_request(
        endpoint=target_endpoint,
        payload={"query": get_introspection_query(descriptions=False)},
        headers=_graphql_headers(headers_json),
        timeout_seconds=GRAPHQL_TIMEOUT_SECONDS,
    )
    body = introspection.get("response", {})
    data = body.get("data") if isinstance(body, dict) else None
    if not isinstance(data, dict):
        return {
            "ok": False,
            "endpoint": target_endpoint,
            "status_code": introspection["status_code"],
            "response": body,
        }

    schema = build_client_schema(data)
    root_type = {
        "query": schema.query_type,
        "mutation": schema.mutation_type,
        "subscription": schema.subscription_type,
    }.get(operation_type)

    if root_type is None:
        return {
            "ok": False,
            "error": f"Schema does not expose a {operation_type} root type.",
        }

    root_fields = root_type.fields
    chosen_field = field or next(iter(root_fields.keys()), None)
    if not chosen_field or chosen_field not in root_fields:
        return {
            "ok": False,
            "error": "Requested field was not found on the selected operation root.",
            "available_fields": sorted(root_fields.keys()),
        }

    selected_field = root_fields[chosen_field]
    selection = _selection_for_type(selected_field.type, depth=0, max_depth=max(1, maxDepth), visited=set())
    operation_name = f"{operation_type}_{chosen_field}"
    document = f"{operation_type} {operation_name} {{ {chosen_field} {selection} }}" if selection else f"{operation_type} {operation_name} {{ {chosen_field} }}"

    required_args = []
    for arg_name, arg in selected_field.args.items():
        if isinstance(arg.type, GraphQLNonNull) and arg.default_value is Undefined:
            required_args.append(arg_name)

    return {
        "ok": True,
        "endpoint": target_endpoint,
        "operation_type": operation_type,
        "field": chosen_field,
        "operation": document,
        "required_arguments": required_args,
        "note": "Generated query omits field arguments. Add required arguments before execution.",
    }


async def _graphql_execute_impl(
    query: str,
    endpoint: str | None = None,
    variables: dict[str, Any] | None = None,
    operationName: str | None = None,
    headers_json: str | None = None,
) -> dict[str, Any]:
    target_endpoint = endpoint or os.getenv("GRAPHQL_ENDPOINT")
    if not target_endpoint:
        return {
            "ok": False,
            "error": "No endpoint provided. Pass endpoint or set GRAPHQL_ENDPOINT.",
        }

    payload: dict[str, Any] = {
        "query": query,
        "variables": variables or {},
    }
    if operationName:
        payload["operationName"] = operationName

    result = await _graphql_request(
        endpoint=target_endpoint,
        payload=payload,
        headers=_graphql_headers(headers_json),
        timeout_seconds=GRAPHQL_TIMEOUT_SECONDS,
    )

    return {
        "ok": result["ok"],
        "endpoint": target_endpoint,
        "status_code": result["status_code"],
        "response": result["response"],
    }


async def _rest_execute_impl(
    base_url: str,
    path: str,
    method: str = "GET",
    headers: dict[str, str] | None = None,
    query: dict[str, Any] | None = None,
    body: Any | None = None,
) -> dict[str, Any]:
    url = f"{base_url.rstrip('/')}/{path.lstrip('/')}"

    async with httpx.AsyncClient(timeout=REST_TIMEOUT_SECONDS, follow_redirects=True) as client:
        response = await client.request(
            method=method.upper(),
            url=url,
            headers=headers,
            params=query,
            json=body,
        )

    try:
        parsed_body: Any = response.json()
    except ValueError:
        parsed_body = response.text

    return {
        "ok": response.is_success,
        "status_code": response.status_code,
        "url": str(response.request.url),
        "method": response.request.method,
        "response": parsed_body,
    }


@mcp.tool(description="Executes a GraphQL operation against the target endpoint.")
async def graphql_execute(
    query: str,
    endpoint: str | None = None,
    variables: dict[str, Any] | None = None,
    operationName: str | None = None,
    headers_json: str | None = None,
) -> dict[str, Any]:
    return await _graphql_execute_impl(
        query=query,
        endpoint=endpoint,
        variables=variables,
        operationName=operationName,
        headers_json=headers_json,
    )


@mcp.tool(description="Executes a plain REST request without OpenAPI discovery.")
async def rest_execute(
    base_url: str,
    path: str,
    method: str = "GET",
    headers: dict[str, str] | None = None,
    query: dict[str, Any] | None = None,
    body: Any | None = None,
) -> dict[str, Any]:
    return await _rest_execute_impl(
        base_url=base_url,
        path=path,
        method=method,
        headers=headers,
        query=query,
        body=body,
    )


@mcp.tool(description="Flattens nested JSON data into tabular rows and columns.")
def json_flatten(
    data: Any | None = None,
    data_json: str | None = None,
    data_path: str | None = None,
    separator: str = ".",
    max_rows: int = 10000,
) -> dict[str, Any]:
    source = data
    if source is None and data_json:
        source = json.loads(data_json)

    if source is None:
        return {"ok": False, "error": "Provide data or data_json."}

    try:
        selected = _extract_path(source, data_path)
    except ValueError as exc:
        return {"ok": False, "error": str(exc)}

    rows = _rows_from_data(selected, separator=separator, max_rows=max_rows)
    columns = _columns_from_rows(rows)

    return {
        "ok": True,
        "row_count": len(rows),
        "columns": columns,
        "rows": [_jsonable(r) for r in rows],
    }


@mcp.tool(description="Exports tabular rows to CSV and optionally returns base64 file content.")
def export_csv(
    rows: list[dict[str, Any]],
    output_path: str | None = None,
    delimiter: str = ",",
    encoding: str = "utf-8",
    include_header: bool = True,
    include_file_base64: bool = False,
) -> dict[str, Any]:
    if not rows:
        return {"ok": False, "error": "rows cannot be empty."}

    columns = _columns_from_rows(rows)
    path = _ensure_output_path(output_path, "export", ".csv")

    with path.open("w", encoding=encoding, newline="") as file:
        writer = csv.DictWriter(file, fieldnames=columns, delimiter=delimiter)
        if include_header:
            writer.writeheader()
        for row in rows:
            writer.writerow({k: _jsonable(v) for k, v in row.items()})

    result: dict[str, Any] = {
        "ok": True,
        "path": str(path),
        "row_count": len(rows),
        "columns": columns,
    }
    if include_file_base64:
        result["file_base64"] = base64.b64encode(path.read_bytes()).decode("ascii")
    return result


@mcp.tool(description="Exports rows to XLSX. Supports one sheet via rows or multiple sheets via sheets map.")
def export_excel(
    rows: list[dict[str, Any]] | None = None,
    sheets: dict[str, list[dict[str, Any]]] | None = None,
    output_path: str | None = None,
    include_file_base64: bool = False,
) -> dict[str, Any]:
    if rows is None and not sheets:
        return {"ok": False, "error": "Provide rows or sheets."}

    path = _ensure_output_path(output_path, "export", ".xlsx")
    written_sheets: list[str] = []

    with pd.ExcelWriter(path, engine="openpyxl") as writer:
        if rows is not None:
            df = pd.DataFrame([_jsonable(r) for r in rows])
            df.to_excel(writer, sheet_name="Sheet1", index=False)
            written_sheets.append("Sheet1")
        if sheets:
            for sheet_name, sheet_rows in sheets.items():
                name = (sheet_name or "Sheet").strip()[:31] or "Sheet"
                df = pd.DataFrame([_jsonable(r) for r in sheet_rows])
                df.to_excel(writer, sheet_name=name, index=False)
                written_sheets.append(name)

    result: dict[str, Any] = {
        "ok": True,
        "path": str(path),
        "sheets": written_sheets,
    }
    if include_file_base64:
        result["file_base64"] = base64.b64encode(path.read_bytes()).decode("ascii")
    return result


@mcp.tool(description="Runs a GraphQL query and flattens the response data into tabular rows.")
async def graphql_query_to_table(
    query: str,
    endpoint: str | None = None,
    variables: dict[str, Any] | None = None,
    operationName: str | None = None,
    data_path: str | None = None,
    headers_json: str | None = None,
    separator: str = ".",
    max_rows: int = 10000,
) -> dict[str, Any]:
    execution = await _graphql_execute_impl(
        query=query,
        endpoint=endpoint,
        variables=variables,
        operationName=operationName,
        headers_json=headers_json,
    )

    body = execution.get("response")
    if not isinstance(body, dict) or "data" not in body:
        return {
            "ok": False,
            "error": "GraphQL response does not contain a data field.",
            "execution": execution,
        }

    try:
        selected = _extract_path(body.get("data"), data_path)
    except ValueError as exc:
        return {"ok": False, "error": str(exc), "execution": execution}

    rows = _rows_from_data(selected, separator=separator, max_rows=max_rows)
    return {
        "ok": True,
        "status_code": execution.get("status_code"),
        "row_count": len(rows),
        "columns": _columns_from_rows(rows),
        "rows": [_jsonable(r) for r in rows],
        "errors": body.get("errors"),
    }


@mcp.tool(description="Performs REST GET and flattens response payload into tabular rows.")
async def rest_get_to_table(
    base_url: str,
    path: str,
    headers: dict[str, str] | None = None,
    query: dict[str, Any] | None = None,
    data_path: str | None = None,
    separator: str = ".",
    max_rows: int = 10000,
) -> dict[str, Any]:
    execution = await _rest_execute_impl(
        base_url=base_url,
        path=path,
        method="GET",
        headers=headers,
        query=query,
        body=None,
    )

    try:
        selected = _extract_path(execution.get("response"), data_path)
    except ValueError as exc:
        return {"ok": False, "error": str(exc), "execution": execution}

    rows = _rows_from_data(selected, separator=separator, max_rows=max_rows)
    return {
        "ok": True,
        "status_code": execution.get("status_code"),
        "url": execution.get("url"),
        "row_count": len(rows),
        "columns": _columns_from_rows(rows),
        "rows": [_jsonable(r) for r in rows],
    }


@app.get("/health")
async def health():
    return {"status": "ok"}


# Mount FastMCP ASGI app so /mcp is served by FastMCP.
app.mount("/", mcp_app)
