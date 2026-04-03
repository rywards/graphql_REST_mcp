# Local Generic MCP Container Framework (Terraform)

This Terraform project creates a local Docker container for an MCP server with a reusable runtime contract:

- Generic application identity and module metadata
- Configurable host/container ports
- Configurable HTTP healthcheck path and timings
- Generic sensitive environment-variable injection
- Variable-driven image rebuild triggers for app files
- GraphQL and plain REST MCP tools, without OpenAPI discovery dependencies

## Prerequisites

- Terraform 1.5 or newer
- Docker Desktop or Docker Engine running locally
- A Dockerfile in this folder
- MCP server source files referenced by `rebuild_watch_files`

## Files

- `main.tf`: Docker provider, image build, and container runtime resources
- `variables.tf`: framework input contract
- `outputs.tf`: localhost and runtime outputs
- `Dockerfile`: Python runtime image for local MCP server
- `requirements.txt`: Python runtime dependencies
- `app/main.py`: MCP-compatible JSON-RPC server with GraphQL introspection/query tools

## MCP Capabilities

The bundled MCP server includes these tools:

- `graphql_introspect`: introspects endpoint schema and returns root operations + SDL
- `graphql_build_query`: drafts operation documents from schema metadata
- `graphql_execute`: executes arbitrary GraphQL operations with optional variables
- `rest_execute`: executes direct REST requests (method/path/headers/query/body), no OpenAPI required

## Runtime Dependency Contract

| Group | Package | Purpose |
|---|---|---|
| Core server | `fastapi` | REST framework; routes become MCP tools |
| Core server | `uvicorn[standard]` | ASGI server with ws + httptools extras |
| Core server | `fastmcp` | Wraps FastAPI as MCP via `.from_fastapi()` |
| Core server | `python-dotenv` | `.env` fallback for secrets |
| HTTP | `httpx` | Async HTTP for concurrent introspection |
| GraphQL | `graphql-core` | Introspection schema parsing and SDL generation |
| HTTP | `httpx` | GraphQL + REST HTTP client |

## MCP Tool Capabilities (GraphQL + REST, no OpenAPI)

| Capability | Tool endpoint | What it does |
|---|---|---|
| Introspection | `tools/call: graphql_introspect` | Introspects a GraphQL endpoint and returns operation summary + optional SDL |
| Query construction | `tools/call: graphql_build_query` | Drafts operation documents from introspected schema |
| Execution | `tools/call: graphql_execute` | Executes GraphQL operation with optional variables and operationName |
| Execution | `tools/call: rest_execute` | Executes plain REST request directly without schema discovery |

Optional environment variables:

- `GRAPHQL_ENDPOINT`: default endpoint when not passed in tool arguments
- `GRAPHQL_HEADERS_JSON`: JSON object string for default headers
- `GRAPHQL_TIMEOUT_SECONDS`: request timeout for GraphQL calls
- `REST_TIMEOUT_SECONDS`: request timeout for REST calls

## Quick Start

1. Initialize:

   terraform init

2. Review defaults:

   terraform plan

3. Apply:

   terraform apply

4. Use outputs:

   - `base_url` for local service access
   - `health_url` for health probe checks
   - `mcp_server_url` for Copilot Chat MCP server URL
   - `vscode_mcp_config_path` for generated VS Code config location

5. Open or reload VS Code in this workspace.

6. In VS Code, trust/start the generated MCP server once (Command Palette: `MCP: List Servers`).

   - Use URL `http://localhost:8000/mcp`

7. Destroy when done:

   terraform destroy

## SSH Access (Optional)

- Set `enable_ssh = true` to expose SSH on `localhost:2222`.
- Initial root password defaults to `default` (from `ssh_root_password`).
- First SSH login forces a password change before shell access is allowed.
- Override the initial password by setting `ssh_root_password` in `terraform.tfvars`.

## Smoke Checks

After `terraform apply`, run these checks:

> **Tip:** You can run these checks manually using the curl commands below, or use the included smoke check scripts in the repo:
> - **Windows (PowerShell 7+):** `.\smokechecks.ps1`
> - **macOS/Linux:** `chmod +x smokechecks.sh && ./smokechecks.sh`

1. Health:

   curl http://localhost:8000/health

2. MCP tools list:

   curl -X POST http://localhost:8000/mcp \
     -H "content-type: application/json" \
     -H "Accept: application/json, text/event-stream" \
     -d '{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}'

3. MCP tool call (`ping`):

   curl -X POST http://localhost:8000/mcp \
     -H "content-type: application/json" \
     -H "Accept: application/json, text/event-stream" \
     -d '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"ping","arguments":{"message":"hello"}}}'

4. GraphQL introspection:

   curl -X POST http://localhost:8000/mcp \
     -H "content-type: application/json" \
     -H "Accept: application/json, text/event-stream" \
     -d '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"graphql_introspect","arguments":{"endpoint":"https://countries.trevorblades.com/graphql","includeSDL":false}}}'

5. GraphQL query draft:

   curl -X POST http://localhost:8000/mcp \
     -H "content-type: application/json" \
     -H "Accept: application/json, text/event-stream" \
     -d '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"graphql_build_query","arguments":{"endpoint":"https://countries.trevorblades.com/graphql","operationType":"query","field":"countries","maxDepth":2}}}'

6. GraphQL execution:

   curl -X POST http://localhost:8000/mcp \
     -H "content-type: application/json" \
     -H "Accept: application/json, text/event-stream" \
     -d '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"graphql_execute","arguments":{"endpoint":"https://countries.trevorblades.com/graphql","query":"query { country(code: \"US\") { code name capital } }"}}}'

7. REST execution:

   curl -X POST http://localhost:8000/mcp \
     -H "content-type: application/json" \
     -H "Accept: application/json, text/event-stream" \
     -d '{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"rest_execute","arguments":{"base_url":"https://jsonplaceholder.typicode.com","path":"/posts/1","method":"GET"}}}'

## Sample Override (`terraform.tfvars`)

```hcl
app_name       = "my-mcp-server"
image_tag      = "my-mcp-server:local"
container_name = "my-mcp-server"
host_port      = 8080
container_port = 8000
app_module     = "app.main:app"

healthcheck_path         = "/health"
healthcheck_interval     = "20s"
healthcheck_timeout      = "5s"
healthcheck_retries      = 3
healthcheck_start_period = "10s"

mcp_server_name = "local-mcp-server"
mcp_path        = "/mcp"
graphql_timeout_seconds = 30
rest_timeout_seconds    = 30

secret_env_map = {
   GRAPHQL_ENDPOINT     = "https://countries.trevorblades.com/graphql"
   GRAPHQL_HEADERS_JSON = "{}"
}

rebuild_watch_files = [
  "Dockerfile",
  "requirements.txt",
  "app/main.py"
]
```

## Copilot Chat Integration Notes

- `terraform apply` now generates `.vscode/mcp.json` for this workspace.
- The generated config registers one HTTP MCP server that points to `http://localhost:${host_port}${mcp_path}`.
- VS Code/Copilot still controls trust and startup policy, so first-run trust/start is required.
- Terraform cannot attach to an already-running chat thread, but after trust/start the MCP tools become available to Copilot Chat in this workspace.

## Runtime Contract Notes

- `APP_NAME` and `APP_MODULE` are always injected into the container.
- `secret_env_map` is marked sensitive in Terraform and intended for secret values.
- Container restart policy is set to `unless-stopped` for local developer workflows.
- Healthcheck probes `http://127.0.0.1:${container_port}${healthcheck_path}` from inside the container.
- If your image lacks both `curl` and `wget`, override your Dockerfile or command so health probing tools are available.

## Teammate Handoff Checklist

1. Share the full project folder (not only Terraform files), including:
   - `Dockerfile`
   - `requirements.txt`
   - `app/main.py`
   - `scripts/entrypoint.sh`
   - `scripts/require-password-change.sh`
   - `main.tf`, `variables.tf`, `outputs.tf`

2. On the teammate machine, from this folder:

   terraform init
   terraform apply -var "enable_ssh=true"

3. Confirm MCP server is running:

   curl http://localhost:8000/health

4. In VS Code for this workspace:
   - Open Command Palette -> `MCP: List Servers`
   - Trust/start the generated server from `.vscode/mcp.json`
   - Copilot Chat can then call the MCP tools.

5. SSH access and password policy:
   - Connect with `ssh root@localhost -p 2222`
   - Initial password defaults to `default` unless overridden by `ssh_root_password`
   - First SSH login forces password change before normal shell access.
