#!/bin/bash
# MCP Server Smoke Tests (stateless mode)
# stateless_http=True means no session handshake — just call tools directly

BASE_URL="http://localhost:8000"
MCP_URL="$BASE_URL/mcp"
HEADERS='-H "Content-Type: application/json" -H "Accept: application/json, text/event-stream"'

mcp_call() {
  curl -s -X POST "$MCP_URL" \
    -H "Content-Type: application/json" \
    -H "Accept: application/json, text/event-stream" \
    -d "$1" | python3 -m json.tool
}

echo ""
echo "1. Health Check"
curl -s "$BASE_URL/health" | python3 -m json.tool

echo ""
echo "2. List Available Tools"
mcp_call '{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}'

echo ""
echo "3. Ping"
mcp_call '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"ping","arguments":{"message":"hello"}}}'

echo ""
echo "4. GraphQL Introspection"
mcp_call '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"graphql_introspect","arguments":{"endpoint":"https://countries.trevorblades.com/graphql","includeSDL":false}}}'

echo ""
echo "5. GraphQL Execution"
mcp_call '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"graphql_execute","arguments":{"endpoint":"https://countries.trevorblades.com/graphql","query":"query { country(code: \"US\") { code name capital } }"}}}'

echo ""
echo "6. REST Execution"
mcp_call '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"rest_execute","arguments":{"base_url":"https://jsonplaceholder.typicode.com","path":"/posts/1","method":"GET"}}}'

echo ""
echo "All tests complete."