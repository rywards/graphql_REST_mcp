# MCP Server Smoke Tests (stateless mode)
# stateless_http=True means no session handshake — just call tools directly

$baseUrl = "http://localhost:8000"
$mcpUrl  = "$baseUrl/mcp"

$headers = @{
    "Content-Type" = "application/json"
    "Accept"       = "application/json, text/event-stream"
}

function Invoke-Mcp {
    param($Body)
    Invoke-RestMethod -Uri $mcpUrl -Method Post -Headers $headers -Body $Body | ConvertTo-Json -Depth 10
}

# Step 1 — Health check
Write-Host "`n1. Health Check" -ForegroundColor Cyan
Invoke-RestMethod -Uri "$baseUrl/health" | ConvertTo-Json

# Step 2 — List tools (confirms server is responding and tools are registered)
Write-Host "`n2. List Available Tools" -ForegroundColor Cyan
Invoke-Mcp -Body '{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}'

# Step 3 — Ping (basic round-trip tool call)
Write-Host "`n3. Ping" -ForegroundColor Cyan
Invoke-Mcp -Body '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"ping","arguments":{"message":"hello"}}}'

# Step 4 — GraphQL introspection
Write-Host "`n4. GraphQL Introspection" -ForegroundColor Cyan
Invoke-Mcp -Body '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"graphql_introspect","arguments":{"endpoint":"https://countries.trevorblades.com/graphql","includeSDL":false}}}'

# Step 5 — GraphQL execution
Write-Host "`n5. GraphQL Execution" -ForegroundColor Cyan
Invoke-Mcp -Body '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"graphql_execute","arguments":{"endpoint":"https://countries.trevorblades.com/graphql","query":"query { country(code: \"US\") { code name capital } }"}}}'

# Step 6 — REST execution
Write-Host "`n6. REST Execution" -ForegroundColor Cyan
Invoke-Mcp -Body '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"rest_execute","arguments":{"base_url":"https://jsonplaceholder.typicode.com","path":"/posts/1","method":"GET"}}}'

Write-Host "`nAll tests complete." -ForegroundColor Green