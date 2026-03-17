# MCP Credential Wrapper

A PowerShell script that retrieves secrets from Windows Credential Manager and injects them as environment variables before launching an MCP server process. This keeps credentials out of plain-text `mcp.json` files while requiring zero changes to the MCP server itself.

## Prerequisites

- **PowerShell 7+** (`pwsh`)
- **CredentialManager module** — install with:
  ```powershell
  Install-Module CredentialManager -Scope CurrentUser
  ```

## Storing Credentials

Store a Generic Credential in Windows Credential Manager:

```powershell
New-StoredCredential -Target "MyCredentialTarget" -UserName "unused" -Password "your-secret-token" -Type Generic -Persist LocalMachine
```

The `Target` name is what you reference in the wrapper arguments. The `UserName` field is not used by the wrapper — only the password is retrieved.

## Usage

### Single Credential

The simplest configuration passes a single target name. The password is set as the `BEARER_TOKEN` environment variable.

```json
{
  "mcpServers": {
    "my-mcp-server": {
      "command": "pwsh",
      "args": [
        "-File", "C:/path/to/mcp-credential-wrapper.ps1",
        "MyCredentialTarget",
        "--", "node", "server.js"
      ]
    }
  }
}
```

### Custom Environment Variable Name

Use `--env-var` to set a different environment variable name instead of the default `BEARER_TOKEN`:

```json
{
  "mcpServers": {
    "my-mcp-server": {
      "command": "pwsh",
      "args": [
        "-File", "C:/path/to/mcp-credential-wrapper.ps1",
        "MyCredentialTarget",
        "--env-var", "API_KEY",
        "--", "node", "server.js"
      ]
    }
  }
}
```

### Multiple Credentials

Use `--credential` parameters to pass multiple secrets as separate environment variables:

```json
{
  "mcpServers": {
    "my-mcp-server": {
      "command": "pwsh",
      "args": [
        "-File", "C:/path/to/mcp-credential-wrapper.ps1",
        "--credential", "ApiToken=API_TOKEN",
        "--credential", "DbPassword=DB_PASSWORD",
        "--", "node", "server.js"
      ]
    }
  }
}
```

Each `--credential` value uses the format `TargetName=ENV_VAR_NAME`, where `TargetName` is the Credential Manager target and `ENV_VAR_NAME` is the environment variable set for the child process.

## Parameter Reference

| Parameter | Required | Default | Description |
|-----------|----------|---------|-------------|
| `TargetName` (positional) | No* | — | Credential Manager target name for single-credential mode |
| `--env-var` | No | `BEARER_TOKEN` | Environment variable name used with `TargetName` |
| `--credential` | No* | — | `TargetName=ENV_VAR_NAME` pair; repeatable for multiple credentials |
| `--` | Yes | — | Separator between wrapper arguments and the MCP server command |
| Server command | Yes | — | The MCP server executable and its arguments (after `--`) |

\* At least one of `TargetName` or `--credential` must be provided.

## Known Behaviors

### GitHub CLI (`gh`) Credential Encoding

The `gh` CLI stores OAuth tokens as raw bytes in Windows Credential Manager. When read via the `CredentialManager` module, these bytes are misinterpreted as UTF-16 characters (each character has a value > 127). The wrapper automatically detects this and decodes the bytes back to ASCII. No action is needed — just be aware that `gh` credentials like `gh:github.com:username` will trigger this code path.

### Stdio Transport Only

This wrapper launches a child process and passes credentials via environment variables. It works with MCP servers configured using `"command"` (stdio transport) in `mcp.json`. It does not work with HTTP transport servers configured using `"url"`, since those connect directly without a child process. For HTTP transport servers, set the environment variable at the User or System level before launching your IDE.

## Security

- Tokens are never written to stdout, stderr, or log files.
- Verbose and debug output masks token values as `****`.
- Credentials are scoped to the process environment and inherited by the child process only.
