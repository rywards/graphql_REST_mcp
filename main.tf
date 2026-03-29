terraform {
  required_version = ">= 1.5.0"

  required_providers {
    docker = {
      source  = "kreuzwerker/docker"
      version = "~> 3.0"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

provider "docker" {}

resource "terraform_data" "runtime_scaffold" {
  count = var.scaffold_runtime_files ? 1 : 0

  provisioner "local-exec" {
    interpreter = ["PowerShell", "-NoProfile", "-Command"]
    command     = <<-EOT
      $ErrorActionPreference = 'Stop'
      $root = "${path.module}"

      function Ensure-File {
        param(
          [Parameter(Mandatory = $true)][string]$Path,
          [Parameter(Mandatory = $true)][string]$Content
        )

        if (-not (Test-Path -LiteralPath $Path)) {
          $dir = Split-Path -Parent $Path
          if ($dir -and -not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
          }
          Set-Content -LiteralPath $Path -Value $Content -NoNewline
        }
      }

      Ensure-File -Path (Join-Path $root "Dockerfile") -Content @'
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1

WORKDIR /app

RUN apt-get update && apt-get install -y --no-install-recommends curl openssh-server && rm -rf /var/lib/apt/lists/*

RUN mkdir -p /var/run/sshd /var/lib/ssh && ssh-keygen -A
RUN sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin yes/' /etc/ssh/sshd_config
RUN sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication yes/' /etc/ssh/sshd_config
RUN sed -i 's/^#\?ChallengeResponseAuthentication.*/ChallengeResponseAuthentication no/' /etc/ssh/sshd_config
RUN printf "\nMatch User root\n    ForceCommand /usr/local/bin/require-password-change.sh\n" >> /etc/ssh/sshd_config

COPY requirements.txt ./requirements.txt
RUN pip install --no-cache-dir -r requirements.txt

COPY app ./app
COPY scripts/entrypoint.sh /usr/local/bin/entrypoint.sh
COPY scripts/require-password-change.sh /usr/local/bin/require-password-change.sh
RUN sed -i 's/\r$//' /usr/local/bin/entrypoint.sh /usr/local/bin/require-password-change.sh
RUN chmod +x /usr/local/bin/entrypoint.sh /usr/local/bin/require-password-change.sh

EXPOSE 8000
EXPOSE 22

CMD ["/usr/local/bin/entrypoint.sh"]
'@

      Ensure-File -Path (Join-Path $root "requirements.txt") -Content @'
fastapi==0.116.1
fastmcp==2.12.3
graphql-core==3.2.6
httpx==0.28.1
python-dotenv==1.2.1
uvicorn[standard]==0.35.0
'@

      Ensure-File -Path (Join-Path $root "app/main.py") -Content @'
import json
import os
from typing import Any

from fastapi import FastAPI
from fastapi.responses import JSONResponse

app = FastAPI(title=os.getenv("APP_NAME", "local-mcp-server"))


def _jsonrpc_result(request_id: Any, result: Any) -> JSONResponse:
    return JSONResponse({"jsonrpc": "2.0", "id": request_id, "result": result})


@app.get("/health")
def health() -> dict[str, str]:
    return {"status": "ok"}


@app.post("/mcp")
async def mcp(payload: dict[str, Any]) -> JSONResponse:
    method = payload.get("method")
    request_id = payload.get("id")

    if method == "initialize":
        return _jsonrpc_result(
            request_id,
            {
                "serverInfo": {"name": os.getenv("APP_NAME", "local-mcp-server"), "version": "1.0.0"},
                "capabilities": {"tools": {}},
            },
        )

    if method == "tools/list":
        return _jsonrpc_result(
            request_id,
            {
                "tools": [
                    {
                        "name": "ping",
                        "description": "Returns a pong payload with your message.",
                        "inputSchema": {
                            "type": "object",
                            "properties": {"message": {"type": "string"}},
                            "required": ["message"],
                        },
                    }
                ]
            },
        )

    if method == "tools/call":
        params = payload.get("params") or {}
        if params.get("name") == "ping":
            message = (params.get("arguments") or {}).get("message", "")
            return _jsonrpc_result(request_id, {"content": [{"type": "text", "text": json.dumps({"message": f"pong: {message}"})}]})

    return JSONResponse({"jsonrpc": "2.0", "id": request_id, "error": {"code": -32601, "message": f"Unknown method: {method}"}})
'@

      Ensure-File -Path (Join-Path $root "scripts/entrypoint.sh") -Content @'
#!/usr/bin/env sh
set -eu

if [ "$${ENABLE_SSH:-false}" = "true" ]; then
  if [ -n "$${SSH_ROOT_PASSWORD:-}" ]; then
    echo "root:$${SSH_ROOT_PASSWORD}" | chpasswd
  fi
  /usr/sbin/sshd
fi

APP_MODULE="$${APP_MODULE:-app.main:app}"
PORT="$${PORT:-8000}"

exec uvicorn "$${APP_MODULE}" --host 0.0.0.0 --port "$${PORT}"
'@

      Ensure-File -Path (Join-Path $root "scripts/require-password-change.sh") -Content @'
#!/usr/bin/env sh
set -eu

MARKER_FILE="/var/lib/ssh/.password_changed"

if [ ! -f "$${MARKER_FILE}" ]; then
  echo "Password change required for root before shell access."
  passwd root
  touch "$${MARKER_FILE}"
fi

exec /bin/bash -l
'@
    EOT
  }
}

locals {
  normalized_healthcheck_path = startswith(var.healthcheck_path, "/") ? var.healthcheck_path : "/${var.healthcheck_path}"

  required_build_context_paths = [
    "Dockerfile",
    "requirements.txt",
    "app/main.py",
    "scripts/entrypoint.sh",
    "scripts/require-password-change.sh"
  ]

  missing_build_context_paths = [
    for rel_path in local.required_build_context_paths : rel_path
    if !fileexists("${path.module}/${rel_path}")
  ]

  # Only include files that currently exist to keep first-run experience safe.
  existing_rebuild_watch_files = [
    for rel_path in var.rebuild_watch_files : rel_path
    if fileexists("${path.module}/${rel_path}")
  ]

  image_rebuild_triggers = {
    for rel_path in local.existing_rebuild_watch_files : rel_path => filesha256("${path.module}/${rel_path}")
  }

  framework_env_map = merge(
    {
      APP_NAME                = var.app_name
      APP_MODULE              = var.app_module
      GRAPHQL_TIMEOUT_SECONDS = tostring(var.graphql_timeout_seconds)
      REST_TIMEOUT_SECONDS    = tostring(var.rest_timeout_seconds)
      ENABLE_SSH              = tostring(var.enable_ssh)
    },
    var.enable_ssh ? {
      SSH_ROOT_PASSWORD = var.ssh_root_password
    } : {}
  )

  secret_env_map_safe = var.secret_env_map == null ? {} : nonsensitive(var.secret_env_map)

  env_vars = concat(
    [for key, value in local.framework_env_map : "${key}=${value}"],
    [for key, value in local.secret_env_map_safe : "${key}=${value}"]
  )

  normalized_mcp_path = startswith(var.mcp_path, "/") ? var.mcp_path : "/${var.mcp_path}"
  mcp_server_url      = "http://localhost:${var.host_port}${local.normalized_mcp_path}"

  vscode_mcp_config = {
    servers = {
      (var.mcp_server_name) = {
        type = "http"
        url  = local.mcp_server_url
      }
    }
  }
}

resource "terraform_data" "mcp_image_build" {
  triggers_replace = local.image_rebuild_triggers

  depends_on = [
    terraform_data.runtime_scaffold,
  ]

  lifecycle {
    precondition {
      condition     = var.scaffold_runtime_files || length(local.missing_build_context_paths) == 0
      error_message = "Docker build context is missing required paths: ${join(", ", local.missing_build_context_paths)}"
    }
  }

  provisioner "local-exec" {
    command = "docker build -t ${var.image_tag} -f Dockerfile ."
  }
}

resource "docker_container" "mcp_server" {
  name  = var.container_name
  image = var.image_tag

  depends_on = [terraform_data.mcp_image_build]

  must_run = true
  start    = true
  restart  = var.container_restart_policy
  env      = local.env_vars

  entrypoint = var.container_entrypoint
  command    = var.container_command

  ports {
    internal = var.container_port
    external = var.host_port
  }

  dynamic "ports" {
    for_each = var.enable_ssh ? [1] : []
    content {
      internal = var.ssh_container_port
      external = var.ssh_host_port
    }
  }

  healthcheck {
    test = [
      "CMD-SHELL",
      "if command -v curl >/dev/null 2>&1; then curl -fsS http://127.0.0.1:${var.container_port}${local.normalized_healthcheck_path} >/dev/null; elif command -v wget >/dev/null 2>&1; then wget -q -O /dev/null http://127.0.0.1:${var.container_port}${local.normalized_healthcheck_path}; else exit 1; fi"
    ]

    interval     = var.healthcheck_interval
    timeout      = var.healthcheck_timeout
    retries      = var.healthcheck_retries
    start_period = var.healthcheck_start_period
  }
}

resource "local_sensitive_file" "ssh_env" {
  count    = var.enable_ssh ? 1 : 0
  filename = "${path.module}/.env"
  content = join("\n", [
    "SSH_HOST=localhost",
    "SSH_PORT=${var.ssh_host_port}",
    "SSH_USERNAME=root",
    "SSH_ROOT_PASSWORD=${var.ssh_root_password}",
  ])
  file_permission = "0600"
}

resource "local_file" "vscode_mcp_config" {
  filename        = "${path.module}/.vscode/mcp.json"
  content         = jsonencode(local.vscode_mcp_config)
  file_permission = "0644"
}
