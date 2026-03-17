# Requirements Document

## Introduction

A PowerShell wrapper script that securely retrieves bearer tokens from Windows Credential Manager (Generic Credentials) and injects them as environment variables before launching MCP server processes. This allows Kiro's `mcp.json` configuration to point to the wrapper script instead of the MCP server directly, keeping secrets out of plain-text config files. The wrapper uses the `CredentialManager` PowerShell module to read credentials, sets the `BEARER_TOKEN` environment variable, and then executes the real MCP server process with the token available in its environment.

## Glossary

- **Wrapper**: The PowerShell script (`mcp-credential-wrapper.ps1`) that reads credentials and launches the MCP server process
- **Credential_Manager**: The Windows Credential Manager, accessed via the `CredentialManager` PowerShell module, which stores Generic Credentials
- **Generic_Credential**: A credential entry stored in Windows Credential Manager of type "Generic", identified by a target name
- **MCP_Server**: The downstream Model Context Protocol server process that the Wrapper launches
- **MCP_Config**: The `mcp.json` configuration file used by Kiro to define how MCP servers are started
- **Bearer_Token**: The secret token retrieved from Credential_Manager and passed to the MCP_Server via the `BEARER_TOKEN` environment variable
- **Target_Name**: The identifier used to look up a specific Generic_Credential in Credential_Manager

## Requirements

### Requirement 1: Credential Retrieval

**User Story:** As a developer, I want the Wrapper to read bearer tokens from Windows Credential Manager, so that secrets are never stored in plain-text configuration files.

#### Acceptance Criteria

1. WHEN a Target_Name parameter is provided, THE Wrapper SHALL retrieve the corresponding Generic_Credential from Credential_Manager using the `Get-StoredCredential` cmdlet
2. WHEN the Generic_Credential is found, THE Wrapper SHALL extract the password field as the Bearer_Token
3. IF the Generic_Credential for the given Target_Name does not exist, THEN THE Wrapper SHALL write an error message identifying the missing Target_Name and exit with a non-zero exit code
4. IF the CredentialManager PowerShell module is not installed, THEN THE Wrapper SHALL write an error message stating the module is required and exit with a non-zero exit code

### Requirement 2: Environment Variable Injection

**User Story:** As a developer, I want the Wrapper to set the bearer token as an environment variable, so that the MCP server process can read it without any code changes.

#### Acceptance Criteria

1. WHEN the Bearer_Token is successfully retrieved, THE Wrapper SHALL set the `BEARER_TOKEN` environment variable to the retrieved Bearer_Token value in the current process scope
2. THE Wrapper SHALL set the environment variable before launching the MCP_Server process
3. IF the retrieved Bearer_Token is empty or whitespace-only, THEN THE Wrapper SHALL write an error message stating the credential has an empty password and exit with a non-zero exit code

### Requirement 3: MCP Server Process Execution

**User Story:** As a developer, I want the Wrapper to launch the real MCP server process after setting the token, so that the server runs with the credential available in its environment.

#### Acceptance Criteria

1. WHEN the `BEARER_TOKEN` environment variable is set, THE Wrapper SHALL execute the MCP_Server command specified by the remaining command-line arguments
2. THE Wrapper SHALL pass all arguments after the Target_Name to the MCP_Server process unchanged
3. THE Wrapper SHALL inherit the `BEARER_TOKEN` environment variable to the child MCP_Server process
4. WHEN the MCP_Server process exits, THE Wrapper SHALL propagate the MCP_Server exit code as its own exit code
5. IF the MCP_Server command is not provided, THEN THE Wrapper SHALL write an error message stating the server command is required and exit with a non-zero exit code
6. IF the MCP_Server process fails to start, THEN THE Wrapper SHALL write an error message identifying the failed command and exit with a non-zero exit code

### Requirement 4: MCP Configuration Integration

**User Story:** As a developer, I want to configure Kiro's `mcp.json` to use the Wrapper instead of the MCP server directly, so that credential injection is transparent to the MCP framework.

#### Acceptance Criteria

1. THE MCP_Config SHALL specify `pwsh` (or `powershell`) as the command and include the Wrapper script path as the first argument
2. THE MCP_Config SHALL include the Target_Name as a Wrapper argument before the MCP_Server command and its arguments
3. WHEN Kiro reads the MCP_Config, THE MCP_Config entry SHALL be a valid MCP server definition that Kiro can launch

### Requirement 5: Custom Environment Variable Name

**User Story:** As a developer, I want to optionally specify a custom environment variable name instead of `BEARER_TOKEN`, so that I can support MCP servers that expect tokens under different variable names.

#### Acceptance Criteria

1. WHERE an `--env-var` parameter is provided, THE Wrapper SHALL use the specified name instead of `BEARER_TOKEN` as the environment variable name
2. WHERE the `--env-var` parameter is not provided, THE Wrapper SHALL default to `BEARER_TOKEN` as the environment variable name
3. IF the `--env-var` value is empty or whitespace-only, THEN THE Wrapper SHALL write an error message and exit with a non-zero exit code

### Requirement 6: Multiple Credential Support

**User Story:** As a developer, I want to pass multiple credentials from Credential Manager as separate environment variables, so that I can support MCP servers that require more than one secret.

#### Acceptance Criteria

1. WHERE multiple `--credential` parameters are provided (each as a `TargetName=ENV_VAR_NAME` pair), THE Wrapper SHALL retrieve each Generic_Credential and set the corresponding environment variable
2. IF any of the specified Generic_Credentials do not exist, THEN THE Wrapper SHALL write an error message identifying all missing Target_Names and exit with a non-zero exit code
3. WHEN multiple credentials are specified, THE Wrapper SHALL set all environment variables before launching the MCP_Server process

### Requirement 7: Secure Token Handling

**User Story:** As a developer, I want the Wrapper to handle tokens securely in memory, so that secrets are not inadvertently leaked.

#### Acceptance Criteria

1. THE Wrapper SHALL NOT write the Bearer_Token value to standard output, standard error, or any log file
2. THE Wrapper SHALL NOT include the Bearer_Token value in any error messages
3. IF the `-Verbose` or `-Debug` flags are active, THE Wrapper SHALL mask the Bearer_Token value in any diagnostic output (e.g., display `****` instead of the actual token)
