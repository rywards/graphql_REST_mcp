import os
from fastapi import FastAPI
from fastmcp import FastMCP

APP_NAME = os.getenv("APP_NAME", "local-mcp-server")

app = FastAPI(title=APP_NAME)
mcp = FastMCP(APP_NAME)


@app.get("/health")
async def health():
    return {"status": "ok"}


# Mount the MCP server at /mcp
app.mount("/mcp", mcp.http_app())
