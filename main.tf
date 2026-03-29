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

locals {
  normalized_healthcheck_path = startswith(var.healthcheck_path, "/") ? var.healthcheck_path : "/${var.healthcheck_path}"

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

  provisioner "local-exec" {
    command = "docker build -t ${var.image_tag} -f Dockerfile ."
  }
}

resource "docker_container" "mcp_server" {
  name  = var.container_name
  image = var.image_tag

  depends_on = [terraform_data.mcp_image_build]

  restart = "unless-stopped"
  env     = local.env_vars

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
  count           = var.enable_ssh ? 1 : 0
  filename        = "${path.module}/.env"
  content         = join("\n", [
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
