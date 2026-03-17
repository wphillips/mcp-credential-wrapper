---
description: Coding standards for PowerShell scripts, naming conventions, and code style
inclusion: auto
---

# Coding Standards

## PowerShell Guidelines

### Strict Mode and CmdletBinding

Always use `[CmdletBinding()]` on scripts and advanced functions:

```powershell
# ✅ Good
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$TargetName
)

# ❌ Bad - no CmdletBinding, no parameter attributes
param($TargetName)
```

### Explicit Parameter Types

Always declare parameter types explicitly:

```powershell
# ✅ Good
param(
    [string]$Name,
    [int]$Count,
    [switch]$Force
)

# ❌ Bad - untyped parameters
param($Name, $Count, $Force)
```

### Function Structure

Functions should follow this pattern:

```powershell
function Verb-Noun {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$RequiredParam,

        [string]$OptionalParam = "default"
    )

    # Validation
    # Core logic
    # Return value
}
```

### Private by Default

Only export functions that are part of the public API. Use the dot-source guard pattern to prevent main execution during testing:

```powershell
# Only run main execution when invoked directly (not dot-sourced)
if ($MyInvocation.InvocationName -ne '.') {
    # Main execution here
}
```

## Naming Conventions

### Functions

Use approved PowerShell verbs with PascalCase nouns:

```powershell
# ✅ Good
function Get-CredentialToken { }
function Set-CredentialEnvironment { }
function Test-CredentialManagerModule { }
function Start-McpServer { }

# ❌ Bad
function getToken { }
function set_env { }
function check-module { }
```

### Variables

- Use PascalCase for parameters and script-scoped variables
- Use camelCase for local variables within functions
- Boolean variables should start with `Is`, `Has`, `Should`

```powershell
# ✅ Good
$ParsedCredentials = @()
$hasNonAscii = $false
$IsValid = $true

# ❌ Bad
$parsed_credentials = @()
$non_ascii = $false
$valid = $true
```

### Constants

Use PascalCase (PowerShell convention) or UPPER_SNAKE_CASE for true constants:

```powershell
$DefaultEnvVar = "BEARER_TOKEN"
```

## Error Handling

### Use throw for Recoverable Errors

```powershell
# ✅ Good - caller can catch
throw "Credential not found for target '$TargetName'."

# ❌ Bad - terminates entire script
exit 1  # Only use in main execution block
```

### Use Write-Error + exit for Fatal Errors in Main

```powershell
# In main execution block only
if ($failures.Count -gt 0) {
    Write-Error "Failed to retrieve credentials for: $failedNames"
    exit 1
}
```

### Graceful Degradation

Collect all failures before reporting, don't fail on the first one:

```powershell
# ✅ Good - collect all failures
$failures = @()
foreach ($entry in $Credentials) {
    try { $token = Get-CredentialToken -TargetName $entry.TargetName }
    catch { $failures += $entry.TargetName }
}
if ($failures.Count -gt 0) { Write-Error "Failed: $($failures -join ', ')" }
```

## Security

### Never Log Secrets

Use masking in verbose/debug output:

```powershell
# ✅ Good
Write-Verbose "Set environment variable '$EnvVarName' (value: ****)"
Write-Debug "Credential for target '$TargetName' has value: ****"

# ❌ Bad - exposes secret
Write-Verbose "Token value: $token"
Write-Debug "Password: $plainTextPassword"
```

## Documentation

### Comment-Based Help

All scripts should have synopsis, description, and parameter docs:

```powershell
<#
.SYNOPSIS
    Brief description of what the script does.

.DESCRIPTION
    Detailed description of behavior.

.PARAMETER Name
    Description of the parameter.
#>
```

### Inline Comments

Use inline comments for non-obvious logic:

```powershell
# Detect raw-bytes-as-UTF-16 encoding issue: some tools (e.g. gh CLI) store
# tokens as raw bytes in Credential Manager.
$hasNonAscii = $false
foreach ($ch in $plainTextPassword.ToCharArray()) {
    if ([int]$ch -gt 127) { $hasNonAscii = $true; break }
}
```
