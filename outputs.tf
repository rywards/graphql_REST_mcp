output "container_id" {
  description = "ID of the running MCP server container."
  value       = docker_container.mcp_server.id
}

output "container_name" {
  description = "Name of the running MCP server container."
  value       = docker_container.mcp_server.name
}

output "image_id" {
  description = "Image reference used by the running container."
  value       = docker_container.mcp_server.image
}

output "image_name" {
  description = "Docker image tag used for local build and run."
  value       = var.image_tag
}

output "base_url" {
  description = "Base URL for reaching the MCP service from your host."
  value       = "http://localhost:${var.host_port}"
}

output "health_url" {
  description = "Health endpoint URL exposed from the host."
  value       = "http://localhost:${var.host_port}${startswith(var.healthcheck_path, "/") ? var.healthcheck_path : "/${var.healthcheck_path}"}"
}

output "mapped_ports" {
  description = "Port mapping between host and container."
  value = {
    host_port      = var.host_port
    container_port = var.container_port
  }
}

output "mcp_server_url" {
  description = "HTTP URL used by VS Code mcp.json for Copilot Chat MCP tool connection."
  value       = "http://localhost:${var.host_port}${startswith(var.mcp_path, "/") ? var.mcp_path : "/${var.mcp_path}"}"
}

output "vscode_mcp_config_path" {
  description = "Workspace mcp.json path generated on apply."
  value       = local_file.vscode_mcp_config.filename
}

output "ssh_enabled" {
  description = "Whether SSH access is enabled for the MCP container."
  value       = var.enable_ssh
}

output "ssh_connection" {
  description = "SSH connection string when enable_ssh is true."
  value       = var.enable_ssh ? "ssh root@localhost -p ${var.ssh_host_port}" : null
}

output "ssh_password_file" {
  description = "Path to generated .env file containing SSH root password when enable_ssh is true."
  value       = var.enable_ssh ? local_sensitive_file.ssh_env[0].filename : null
}
