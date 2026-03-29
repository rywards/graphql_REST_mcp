variable "app_name" {
  description = "Logical application name exposed to the container as APP_NAME."
  type        = string
  default     = "local-mcp-server"
}

variable "scaffold_runtime_files" {
  description = "When true, Terraform bootstraps missing runtime files (Dockerfile, requirements, app/main.py, scripts) without overwriting existing files."
  type        = bool
  default     = true
}

variable "image_tag" {
  description = "Docker image tag to build and run locally."
  type        = string
  default     = "local-mcp-server:dev"
}

variable "container_name" {
  description = "Docker container name used for local runs."
  type        = string
  default     = "local-mcp-server"
}

variable "container_restart_policy" {
  description = "Docker restart policy for the MCP container. Use always to auto-start across Docker restarts."
  type        = string
  default     = "always"

  validation {
    condition     = contains(["no", "on-failure", "always", "unless-stopped"], var.container_restart_policy)
    error_message = "container_restart_policy must be one of: no, on-failure, always, unless-stopped."
  }
}

variable "host_port" {
  description = "Host port mapped from the container service port."
  type        = number
  default     = 8000
}

variable "container_port" {
  description = "Container service port exposed by your MCP server."
  type        = number
  default     = 8000
}

variable "app_module" {
  description = "Python module path for the app entrypoint (for example app.main:app)."
  type        = string
  default     = "app.main:app"
}

variable "healthcheck_path" {
  description = "HTTP path used for container healthcheck."
  type        = string
  default     = "/health"
}

variable "healthcheck_interval" {
  description = "Docker healthcheck interval duration."
  type        = string
  default     = "30s"
}

variable "healthcheck_timeout" {
  description = "Docker healthcheck timeout duration."
  type        = string
  default     = "5s"
}

variable "healthcheck_retries" {
  description = "Docker healthcheck retries before unhealthy status."
  type        = number
  default     = 3
}

variable "healthcheck_start_period" {
  description = "Docker healthcheck start period duration."
  type        = string
  default     = "10s"
}

variable "secret_env_map" {
  description = "Sensitive environment variables to inject into the container (KEY => VALUE)."
  type        = map(string)
  default     = {}
  sensitive   = true
}

variable "rebuild_watch_files" {
  description = "Relative file paths that trigger Docker image rebuild when file content changes."
  type        = list(string)
  default = [
    "Dockerfile",
    "requirements.txt",
    "app/main.py",
    "scripts/entrypoint.sh",
    "scripts/require-password-change.sh"
  ]
}

variable "container_entrypoint" {
  description = "Optional container entrypoint override. Leave empty to use Dockerfile default."
  type        = list(string)
  default     = []
}

variable "container_command" {
  description = "Optional container command override. Leave empty to use Dockerfile default."
  type        = list(string)
  default     = []
}

variable "mcp_server_name" {
  description = "Server name written to .vscode/mcp.json for Copilot Chat tool discovery."
  type        = string
  default     = "local-mcp-server"
}

variable "mcp_path" {
  description = "HTTP MCP endpoint path exposed by the containerized server."
  type        = string
  default     = "/mcp"
}

variable "graphql_timeout_seconds" {
  description = "Default timeout in seconds for GraphQL upstream calls."
  type        = number
  default     = 30
}

variable "rest_timeout_seconds" {
  description = "Default timeout in seconds for REST upstream calls."
  type        = number
  default     = 30
}

variable "enable_ssh" {
  description = "Enable SSH access to container. When true, Terraform generates a root password in .env and publishes an SSH port."
  type        = bool
  default     = false
}

variable "ssh_host_port" {
  description = "Host port mapped to container SSH port when enable_ssh is true."
  type        = number
  default     = 2222
}

variable "ssh_container_port" {
  description = "Container SSH port."
  type        = number
  default     = 22
}

variable "ssh_root_password" {
  description = "Initial root password used when enable_ssh is true. Must be changed on first SSH login."
  type        = string
  default     = "default"
  sensitive   = true

  validation {
    condition     = length(var.ssh_root_password) > 0
    error_message = "ssh_root_password must not be empty."
  }
}
