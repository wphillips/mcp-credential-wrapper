<#
.SYNOPSIS
    MCP Credential Wrapper - Retrieves bearer tokens from Windows Credential Manager
    and injects them as environment variables before launching an MCP server process.

.DESCRIPTION
    Acts as a transparent proxy between Kiro's mcp.json configuration and the actual
    MCP server process. Keeps secrets out of plain-text configuration files.

.PARAMETER TargetName
    The Windows Credential Manager target name for a single credential lookup.

.PARAMETER EnvVar
    The environment variable name to use. Defaults to BEARER_TOKEN.

.PARAMETER Credential
    One or more TargetName=ENV_VAR_NAME pairs for multiple credential support.

.PARAMETER ServerCommand
    The MCP server command and arguments to launch.
#>
[CmdletBinding()]
param(
    [Parameter(Position=0)]
    [string]$TargetName,

    [string]$EnvVar = "BEARER_TOKEN",

    [string[]]$Credential,

    [Parameter(ValueFromRemainingArguments)]
    [string[]]$ServerCommand
)

# --- Module Availability Check ---

function Test-CredentialManagerModule {
    $module = Get-Module -ListAvailable -Name CredentialManager
    if (-not $module) {
        Write-Error "The CredentialManager PowerShell module is required but not installed. Install it with: Install-Module CredentialManager"
        exit 1
    }
}

# --- Credential Retriever ---

function Get-CredentialToken {
    param(
        [Parameter(Mandatory)]
        [string]$TargetName
    )

    $credential = Get-StoredCredential -Target $TargetName -Type Generic

    if (-not $credential) {
        throw "Credential not found for target '$TargetName'. Ensure a Generic Credential with this target name exists in Windows Credential Manager."
    }

    $plainTextPassword = [System.Net.NetworkCredential]::new('', $credential.Password).Password

    if ([string]::IsNullOrWhiteSpace($plainTextPassword)) {
        throw "Credential for target '$TargetName' has an empty or whitespace-only password."
    }

    # Detect raw-bytes-as-UTF-16 encoding issue: some tools (e.g. gh CLI) store
    # tokens as raw bytes in Credential Manager. When read as UTF-16, each pair
    # of ASCII bytes becomes a single character with a value > 127.
    $hasNonAscii = $false
    foreach ($ch in $plainTextPassword.ToCharArray()) {
        if ([int]$ch -gt 127) { $hasNonAscii = $true; break }
    }
    if ($hasNonAscii) {
        Write-Verbose "Detected non-ASCII characters in credential for '$TargetName'; decoding as raw bytes"
        $bytes = [System.Text.Encoding]::Unicode.GetBytes($plainTextPassword)
        $plainTextPassword = [System.Text.Encoding]::ASCII.GetString($bytes)

        if ([string]::IsNullOrWhiteSpace($plainTextPassword)) {
            throw "Credential for target '$TargetName' has an empty or whitespace-only password after byte decoding."
        }
    }

    Write-Verbose "Retrieved credential for target '$TargetName'"
    Write-Debug "Credential for target '$TargetName' has value: ****"

    return $plainTextPassword
}

# --- Environment Injector ---

function Set-CredentialEnvironment {
    param(
        [Parameter(Mandatory)]
        [hashtable[]]$Credentials
        # Each: @{ TargetName = "..."; EnvVarName = "..." }
    )

    $failures = @()
    $successTokens = @()

    foreach ($entry in $Credentials) {
        try {
            $token = Get-CredentialToken -TargetName $entry.TargetName
            $successTokens += @{
                EnvVarName = $entry.EnvVarName
                Token      = $token
            }
        }
        catch {
            $failures += $entry.TargetName
        }
    }

    if ($failures.Count -gt 0) {
        $failedNames = $failures -join ', '
        Write-Error "Failed to retrieve credentials for the following targets: $failedNames"
        exit 1
    }

    foreach ($item in $successTokens) {
        [System.Environment]::SetEnvironmentVariable($item.EnvVarName, $item.Token, 'Process')
        Write-Verbose "Set environment variable '$($item.EnvVarName)' (value: ****)"
        Write-Debug "Environment variable '$($item.EnvVarName)' set for credential (value: ****)"
    }
}

# --- Process Launcher ---

function Start-McpServer {
    param(
        [Parameter(Mandatory)]
        [string[]]$Command
    )

    Write-Verbose "Launching MCP server: $($Command[0])"
    Write-Debug "MCP server arguments: $($Command[1..($Command.Count - 1)] -join ' ')"

    try {
        if ($Command.Count -eq 1) {
            & $Command[0]
        } else {
            $cmdArgs = $Command[1..($Command.Count - 1)]
            & $Command[0] @cmdArgs
        }
    }
    catch {
        Write-Error "Failed to start MCP server command '$($Command[0])': $_"
        return 1
    }

    $childExitCode = $LASTEXITCODE
    if ($null -eq $childExitCode) {
        $childExitCode = 0
    }

    return $childExitCode
}

# --- Main Execution ---

# Only run main execution when invoked directly (not dot-sourced)
if ($MyInvocation.InvocationName -ne '.') {
    # Check module availability first
    Write-Verbose "Checking CredentialManager module availability..."
    Test-CredentialManagerModule

    # --- Argument Parsing ---
    Write-Verbose "Parsing command-line arguments..."

    # Validate $EnvVar is not empty/whitespace
    if ([string]::IsNullOrWhiteSpace($EnvVar)) {
        Write-Error "The --env-var value must not be empty or whitespace-only."
        exit 1
    }

    # Validate $ServerCommand is not empty
    if (-not $ServerCommand -or $ServerCommand.Count -eq 0) {
        Write-Error "Server command is required. Provide the MCP server command and arguments after the wrapper parameters."
        exit 1
    }

    # Build unified credentials array
    $ParsedCredentials = @()

    # Parse --credential values
    if ($Credential) {
        foreach ($entry in $Credential) {
            if ($entry -notmatch '^([^=]+)=([^=]+)$') {
                Write-Error "Invalid --credential format: '$entry'. Expected format: TargetName=ENV_VAR_NAME"
                exit 1
            }
            $ParsedCredentials += @{
                TargetName = $Matches[1]
                EnvVarName = $Matches[2]
            }
        }
    }

    # Parse single $TargetName + $EnvVar into a credential entry when provided
    if ($TargetName) {
        $ParsedCredentials += @{
            TargetName = $TargetName
            EnvVarName = $EnvVar
        }
    }

    # Validate at least one credential is specified
    if ($ParsedCredentials.Count -eq 0) {
        Write-Error "No credentials specified. Provide a TargetName or use --credential parameters."
        exit 1
    }

    Write-Verbose "Retrieving credentials..."
    Set-CredentialEnvironment -Credentials $ParsedCredentials
    Write-Verbose "Launching MCP server process..."
    $exitCode = Start-McpServer -Command $ServerCommand
    exit $exitCode
}
