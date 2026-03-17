# Design Document: MCP Credential Wrapper

## Overview

The MCP Credential Wrapper is a PowerShell script (`mcp-credential-wrapper.ps1`) that acts as a transparent proxy between Kiro's `mcp.json` configuration and the actual MCP server process. It retrieves bearer tokens from Windows Credential Manager using the `CredentialManager` PowerShell module, injects them as environment variables, and then launches the downstream MCP server process. This keeps secrets out of plain-text configuration files while requiring zero changes to the MCP server itself.

The script supports:
- Single credential retrieval via positional `TargetName` parameter
- Multiple credentials via `--credential TargetName=ENV_VAR_NAME` pairs
- Custom environment variable naming via `--env-var`
- Secure token handling with masking in verbose/debug output
- Exit code propagation from the child MCP server process

## Architecture

The wrapper follows a simple linear pipeline architecture:

```mermaid
flowchart LR
    A[Kiro mcp.json] -->|launches| B[pwsh mcp-credential-wrapper.ps1]
    B -->|1. Parse args| C[Argument Parser]
    C -->|2. Retrieve| D[Credential Retriever]
    D -->|Get-StoredCredential| E[Windows Credential Manager]
    D -->|3. Inject| F[Environment Injector]
    F -->|4. Launch| G[Process Launcher]
    G -->|exec| H[MCP Server Process]
    H -->|exit code| G
    G -->|propagate| B
```

### Execution Flow

```mermaid
sequenceDiagram
    participant Kiro
    participant Wrapper as mcp-credential-wrapper.ps1
    participant CredMgr as Windows Credential Manager
    participant MCP as MCP Server Process

    Kiro->>Wrapper: Launch with args (TargetName, --env-var, --credential, -- server args)
    Wrapper->>Wrapper: Validate CredentialManager module is available
    Wrapper->>Wrapper: Parse arguments
    Wrapper->>CredMgr: Get-StoredCredential -Target <TargetName>
    CredMgr-->>Wrapper: Credential (or null)
    alt Credential not found
        Wrapper-->>Kiro: Error + exit code 1
    end
    Wrapper->>Wrapper: Extract password, validate non-empty
    Wrapper->>Wrapper: Set $env:BEARER_TOKEN (or custom name)
    Wrapper->>MCP: Start-Process / & operator with remaining args
    MCP-->>Wrapper: Exit code
    Wrapper-->>Kiro: Propagate exit code
```

### Design Decisions

1. **PowerShell script (not binary)**: Keeps the solution lightweight, editable, and auditable. No compilation step needed.
2. **CredentialManager module dependency**: Uses the well-established `CredentialManager` PowerShell module rather than raw Win32 API calls via `[System.Runtime.InteropServices.Marshal]`. This provides a clean, tested API surface.
3. **Direct process invocation via `&` operator**: Rather than `Start-Process`, the wrapper uses PowerShell's call operator (`&`) to run the MCP server. This keeps stdin/stdout/stderr connected (required for MCP's stdio transport) and naturally inherits environment variables.
4. **Environment-scoped variables**: Credentials are set in the process-level environment (`$env:VAR_NAME`), which is automatically inherited by child processes. No explicit passing needed.

## Components and Interfaces

### Component 1: Argument Parser

Parses the command-line arguments into a structured configuration object.

**Interface:**
```powershell
# Input: Raw script parameters
param(
    [Parameter(Position=0)]
    [string]$TargetName,

    [string]$EnvVar = "BEARER_TOKEN",

    [string[]]$Credential,

    [Parameter(ValueFromRemainingArguments)]
    [string[]]$ServerCommand
)

# Output: Parsed configuration hashtable
@{
    SingleTarget = $TargetName          # string or $null
    EnvVarName   = $EnvVar              # string, default "BEARER_TOKEN"
    Credentials  = @(                    # array of hashtables
        @{ TargetName = "..."; EnvVarName = "..." }
    )
    ServerCommand = $ServerCommand       # string array
}
```

**Validation Rules:**
- If both `$TargetName` and `$Credential` are provided, `$Credential` takes precedence and `$TargetName` is used with `$EnvVar` as an additional credential entry.
- `$ServerCommand` must not be empty.
- Each `--credential` value must match the pattern `TargetName=ENV_VAR_NAME`.
- `$EnvVar` must not be empty or whitespace-only.

### Component 2: Credential Retriever

Retrieves credentials from Windows Credential Manager.

**Interface:**
```powershell
function Get-CredentialToken {
    param(
        [Parameter(Mandatory)]
        [string]$TargetName
    )
    # Returns: [string] password value
    # Throws: If credential not found or password is empty
}
```

**Behavior:**
- Calls `Get-StoredCredential -Target $TargetName -Type Generic`
- Extracts the `Password` property as a `[string]` (converting from `SecureString` via `NetworkCredential`)
- Validates the password is not empty/whitespace
- Never outputs the token value to any stream

### Component 3: Environment Injector

Sets environment variables in the current process scope.

**Interface:**
```powershell
function Set-CredentialEnvironment {
    param(
        [Parameter(Mandatory)]
        [hashtable[]]$Credentials
        # Each: @{ TargetName = "..."; EnvVarName = "..." }
    )
    # Side effect: Sets $env:<EnvVarName> for each credential
    # Throws: If any credential retrieval fails
}
```

**Behavior:**
- Iterates over all credential entries
- Calls `Get-CredentialToken` for each
- Sets `$env:<EnvVarName>` to the retrieved token
- If any credential fails, collects all failures and reports them before exiting

### Component 4: Process Launcher

Launches the MCP server process and propagates its exit code.

**Interface:**
```powershell
function Start-McpServer {
    param(
        [Parameter(Mandatory)]
        [string[]]$Command
    )
    # Returns: [int] exit code from the child process
    # Throws: If the command fails to start
}
```

**Behavior:**
- Uses `& $Command[0] $Command[1..n]` to invoke the MCP server
- Captures `$LASTEXITCODE` after execution
- Returns the exit code for the wrapper to propagate via `exit`

## Data Models

### Parsed Configuration

```powershell
# Internal configuration object after argument parsing
[PSCustomObject]@{
    Credentials   = [hashtable[]]  # Array of @{ TargetName; EnvVarName }
    ServerCommand = [string[]]     # Command + arguments for MCP server
}
```

### Credential Entry

```powershell
@{
    TargetName  = [string]  # Windows Credential Manager target name
    EnvVarName  = [string]  # Environment variable name to set
}
```

### MCP Configuration Entry (mcp.json)

```json
{
  "mcpServers": {
    "my-mcp-server": {
      "command": "pwsh",
      "args": [
        "-File",
        "C:/path/to/mcp-credential-wrapper.ps1",
        "MyCredentialTarget",
        "--",
        "node",
        "server.js"
      ]
    }
  }
}
```

Multi-credential example:

```json
{
  "mcpServers": {
    "my-mcp-server": {
      "command": "pwsh",
      "args": [
        "-File",
        "C:/path/to/mcp-credential-wrapper.ps1",
        "--credential", "ApiToken=API_TOKEN",
        "--credential", "DbPassword=DB_PASSWORD",
        "--",
        "node",
        "server.js"
      ]
    }
  }
}
```

### Error Exit Codes

| Code | Meaning |
|------|---------|
| 1    | CredentialManager module not installed |
| 1    | Credential not found in Credential Manager |
| 1    | Retrieved credential has empty password |
| 1    | Missing server command |
| 1    | Invalid `--env-var` value |
| 1    | Invalid `--credential` format |
| *N*  | MCP server exited with code *N* (propagated) |


## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions of a system — essentially, a formal statement about what the system should do. Properties serve as the bridge between human-readable specifications and machine-verifiable correctness guarantees.*

### Property 1: Credential-to-environment round trip

*For any* set of credential entries (single via `TargetName` or multiple via `--credential`), and for any password value stored in Windows Credential Manager under those target names, the wrapper should set each corresponding environment variable to the exact password value retrieved from the credential.

**Validates: Requirements 1.1, 1.2, 2.1, 6.1**

### Property 2: Whitespace token rejection

*For any* credential whose password is empty or composed entirely of whitespace characters, the wrapper should reject it with a non-zero exit code and not launch the MCP server process.

**Validates: Requirements 2.3**

### Property 3: Missing credential identification

*For any* set of requested target names where one or more do not exist in Credential Manager, the wrapper's error output should mention every missing target name and the wrapper should exit with a non-zero exit code.

**Validates: Requirements 1.3, 6.2**

### Property 4: Server argument pass-through

*For any* sequence of server command arguments provided after the wrapper's own parameters, the child MCP server process should receive those exact arguments in the same order, unchanged.

**Validates: Requirements 3.1, 3.2**

### Property 5: Exit code propagation

*For any* exit code returned by the child MCP server process (0 through 255), the wrapper should exit with that same exit code.

**Validates: Requirements 3.4**

### Property 6: Custom environment variable name

*For any* valid (non-empty, non-whitespace) environment variable name provided via `--env-var`, the wrapper should use that name instead of `BEARER_TOKEN` when setting the credential in the environment.

**Validates: Requirements 5.1**

### Property 7: Empty env-var name rejection

*For any* string composed entirely of whitespace (including empty string) provided as the `--env-var` value, the wrapper should reject it with a non-zero exit code and not launch the MCP server process.

**Validates: Requirements 5.3**

### Property 8: Token secrecy in output streams

*For any* token value retrieved from Credential Manager, that value should never appear in the wrapper's standard output, standard error, or verbose/debug output streams. When verbose or debug mode is active, the token should be replaced with a mask (e.g., `****`).

**Validates: Requirements 7.1, 7.2, 7.3**

### Property 9: Failed command produces error

*For any* non-existent or non-executable command provided as the MCP server command, the wrapper should write an error message that identifies the failed command and exit with a non-zero exit code.

**Validates: Requirements 3.6**

## Error Handling

### Error Categories

| Category | Trigger | Behavior |
|----------|---------|----------|
| Module missing | `CredentialManager` module not available | Write error to stderr, exit 1 |
| Credential not found | `Get-StoredCredential` returns `$null` | Collect all missing target names, write error listing them, exit 1 |
| Empty password | Credential exists but password is empty/whitespace | Write error naming the target (not the token), exit 1 |
| Invalid `--env-var` | Empty or whitespace-only value | Write error, exit 1 |
| Invalid `--credential` format | Value doesn't match `TargetName=ENV_VAR_NAME` | Write error showing expected format, exit 1 |
| No server command | No arguments after wrapper params | Write error stating command is required, exit 1 |
| Server launch failure | Command not found or not executable | Write error identifying the command, exit 1 |
| Server runtime failure | Child process exits non-zero | Propagate exit code (no additional error from wrapper) |

### Error Message Guidelines

- All errors go to `Write-Error` (stderr)
- Error messages must include the target name or parameter that caused the failure
- Error messages must NEVER include the actual token value
- When multiple credentials fail, all failures are reported in a single error message
- Use `$ErrorActionPreference = 'Stop'` within credential retrieval to catch exceptions

### Fail-Fast Strategy

The wrapper validates all inputs before performing any credential retrieval:
1. Check `CredentialManager` module availability
2. Validate `--env-var` is non-empty (if provided)
3. Validate all `--credential` formats
4. Validate server command is present
5. Retrieve all credentials (collecting failures)
6. Validate all passwords are non-empty
7. Set all environment variables
8. Launch server

If any step fails, the wrapper exits immediately without proceeding to later steps (except credential retrieval, which collects all failures before exiting).

## Testing Strategy

### Testing Framework

- **Unit/Example tests**: [Pester](https://pester.dev/) v5+ (the standard PowerShell testing framework)
- **Property-based tests**: Pester with a custom property-testing helper that generates random inputs and runs assertions across 100+ iterations. Since PowerShell lacks a mature PBT library like QuickCheck, we'll implement a lightweight `Test-Property` function that accepts a generator scriptblock and an assertion scriptblock, running the assertion against 100 generated inputs.

### Property-Based Test Configuration

- Minimum 100 iterations per property test
- Each property test tagged with: `Feature: mcp-credential-wrapper, Property {N}: {title}`
- Generators produce random strings for target names, env var names, token values, and server arguments
- Mocking via Pester's `Mock` for `Get-StoredCredential` and process invocation

### Unit Tests (Examples and Edge Cases)

| Test | Validates |
|------|-----------|
| Module not installed produces error and exit 1 | Req 1.4 |
| Default env var name is `BEARER_TOKEN` when `--env-var` not provided | Req 5.2 |
| No server command produces error and exit 1 | Req 3.5 |
| `--credential` with invalid format (no `=`) produces error | Req 6.1 |
| Single target name with simple server command works end-to-end | Req 1.1, 2.1, 3.1 |
| Mixed existing and missing credentials reports all missing | Req 6.2 |

### Property Tests

| Test | Tag | Validates |
|------|-----|-----------|
| Credential values round-trip to env vars | `Feature: mcp-credential-wrapper, Property 1: Credential-to-environment round trip` | Req 1.1, 1.2, 2.1, 6.1 |
| Whitespace passwords are rejected | `Feature: mcp-credential-wrapper, Property 2: Whitespace token rejection` | Req 2.3 |
| All missing targets appear in error | `Feature: mcp-credential-wrapper, Property 3: Missing credential identification` | Req 1.3, 6.2 |
| Server args pass through unchanged | `Feature: mcp-credential-wrapper, Property 4: Server argument pass-through` | Req 3.1, 3.2 |
| Exit codes propagate | `Feature: mcp-credential-wrapper, Property 5: Exit code propagation` | Req 3.4 |
| Custom env var names are used | `Feature: mcp-credential-wrapper, Property 6: Custom environment variable name` | Req 5.1 |
| Whitespace env var names are rejected | `Feature: mcp-credential-wrapper, Property 7: Empty env-var name rejection` | Req 5.3 |
| Token never in output | `Feature: mcp-credential-wrapper, Property 8: Token secrecy in output streams` | Req 7.1, 7.2, 7.3 |
| Bad commands produce error | `Feature: mcp-credential-wrapper, Property 9: Failed command produces error` | Req 3.6 |

### Mocking Strategy

Since the wrapper interacts with Windows Credential Manager and launches external processes, tests will mock:

- `Get-StoredCredential`: Return controlled credential objects or `$null`
- `Get-Module -ListAvailable`: Control whether `CredentialManager` appears installed
- Process invocation (`&` operator): Capture invoked commands and arguments, return controlled exit codes
- Output streams: Capture `Write-Error`, `Write-Verbose`, `Write-Debug` output for assertion

### Lightweight Property Test Helper

```powershell
function Test-Property {
    param(
        [scriptblock]$Generator,
        [scriptblock]$Assertion,
        [int]$Iterations = 100
    )
    for ($i = 0; $i -lt $Iterations; $i++) {
        $input = & $Generator
        & $Assertion $input
    }
}
```

This helper runs the generator to produce a random input, then passes it to the assertion. If any iteration throws, Pester reports the failure with the specific input that caused it.
