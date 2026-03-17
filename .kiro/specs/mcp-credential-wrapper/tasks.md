# Implementation Plan: MCP Credential Wrapper

## Overview

Implement a PowerShell wrapper script (`mcp-credential-wrapper.ps1`) that retrieves bearer tokens from Windows Credential Manager and injects them as environment variables before launching an MCP server process. Implementation follows the design's linear pipeline: argument parsing → credential retrieval → environment injection → process launch. Tests use Pester v5+ with a lightweight property-testing helper.

## Tasks

- [x] 1. Create project structure and test infrastructure
  - [x] 1.1 Create `mcp-credential-wrapper.ps1` script file with param block and placeholder functions
    - Define the `param()` block with `$TargetName`, `$EnvVar`, `$Credential`, and `$ServerCommand` parameters as specified in the design
    - Add stub functions: `Get-CredentialToken`, `Set-CredentialEnvironment`, `Start-McpServer`
    - Add module availability check for `CredentialManager`
    - _Requirements: 1.1, 1.4_

  - [x] 1.2 Create Pester test file `mcp-credential-wrapper.Tests.ps1` with `Test-Property` helper
    - Implement the lightweight `Test-Property` function (generator + assertion, 100 iterations)
    - Set up `BeforeAll` / `BeforeEach` blocks that dot-source the wrapper script
    - Set up common mocks for `Get-StoredCredential` and `Get-Module`
    - _Requirements: (test infrastructure)_

- [x] 2. Implement argument parsing and validation
  - [x] 2.1 Implement argument parsing logic in the main script body
    - Parse `$TargetName` + `$EnvVar` into a credential entry when provided
    - Parse each `--credential` value into `TargetName=ENV_VAR_NAME` pairs; error on invalid format
    - Merge single-target and multi-credential entries into a unified `$Credentials` array
    - Validate `$EnvVar` is not empty/whitespace when provided
    - Validate `$ServerCommand` is not empty
    - Write errors to stderr via `Write-Error` and `exit 1` on validation failure
    - _Requirements: 1.1, 3.5, 5.1, 5.2, 5.3, 6.1_

  - [x] 2.2 Write property test: Empty env-var name rejection (Property 7)
    - **Property 7: Empty env-var name rejection**
    - Generate random whitespace-only strings for `--env-var`
    - Assert the wrapper exits non-zero and does not launch the server
    - **Validates: Requirements 5.3**

  - [x] 2.3 Write unit tests for argument parsing edge cases
    - Test `--credential` with missing `=` produces error and exit 1
    - Test missing server command produces error and exit 1
    - Test default env var name is `BEARER_TOKEN` when `--env-var` not provided
    - _Requirements: 3.5, 5.2, 6.1_

- [x] 3. Implement credential retrieval
  - [x] 3.1 Implement `Get-CredentialToken` function
    - Call `Get-StoredCredential -Target $TargetName -Type Generic`
    - Convert `SecureString` password to plain text via `[System.Net.NetworkCredential]`
    - Validate password is not empty/whitespace; throw on failure
    - Never output the token value to any stream
    - _Requirements: 1.1, 1.2, 1.3, 2.3, 7.1, 7.2_

  - [x] 3.2 Implement `Set-CredentialEnvironment` function
    - Iterate over all credential entries, call `Get-CredentialToken` for each
    - Collect all failures (missing credentials, empty passwords) before reporting
    - Set `$env:<EnvVarName>` for each successful retrieval
    - On any failure, write error listing all missing/invalid target names and exit 1
    - _Requirements: 2.1, 2.2, 6.1, 6.2_

  - [x] 3.3 Write property test: Credential-to-environment round trip (Property 1)
    - **Property 1: Credential-to-environment round trip**
    - Generate random target names, env var names, and password values
    - Mock `Get-StoredCredential` to return the generated password
    - Assert the corresponding env var is set to the exact password value
    - **Validates: Requirements 1.1, 1.2, 2.1, 6.1**

  - [x] 3.4 Write property test: Whitespace token rejection (Property 2)
    - **Property 2: Whitespace token rejection**
    - Generate passwords composed of whitespace characters (spaces, tabs, empty)
    - Assert the wrapper exits non-zero and does not launch the server
    - **Validates: Requirements 2.3**

  - [x] 3.5 Write property test: Missing credential identification (Property 3)
    - **Property 3: Missing credential identification**
    - Generate random sets of target names, mock some as missing
    - Assert every missing target name appears in the error output
    - Assert the wrapper exits non-zero
    - **Validates: Requirements 1.3, 6.2**

- [x] 4. Checkpoint
  - Ensure all tests pass, ask the user if questions arise.

- [x] 5. Implement process launcher and exit code propagation
  - [x] 5.1 Implement `Start-McpServer` function
    - Use `& $Command[0] $Command[1..n]` to invoke the MCP server
    - Capture `$LASTEXITCODE` after execution
    - Handle command-not-found / non-executable errors with `try/catch`
    - Write error identifying the failed command on launch failure
    - Return the exit code
    - _Requirements: 3.1, 3.2, 3.4, 3.6_

  - [x] 5.2 Wire main script execution flow
    - Check `CredentialManager` module availability; error and exit 1 if missing
    - Call argument parsing logic
    - Call `Set-CredentialEnvironment`
    - Call `Start-McpServer` with `$ServerCommand`
    - Propagate exit code via `exit $exitCode`
    - _Requirements: 1.4, 2.2, 3.1, 3.4_

  - [x] 5.3 Write property test: Server argument pass-through (Property 4)
    - **Property 4: Server argument pass-through**
    - Generate random sequences of server arguments (including special characters)
    - Mock process invocation to capture received arguments
    - Assert arguments are received in the same order, unchanged
    - **Validates: Requirements 3.1, 3.2**

  - [x] 5.4 Write property test: Exit code propagation (Property 5)
    - **Property 5: Exit code propagation**
    - Generate random exit codes (0–255)
    - Mock the child process to return the generated exit code
    - Assert the wrapper exits with the same code
    - **Validates: Requirements 3.4**

  - [x] 5.5 Write property test: Failed command produces error (Property 9)
    - **Property 9: Failed command produces error**
    - Generate random non-existent command names
    - Assert the wrapper writes an error identifying the command and exits non-zero
    - **Validates: Requirements 3.6**

  - [x] 5.6 Write unit tests for module-not-installed scenario
    - Mock `Get-Module -ListAvailable` to return nothing for `CredentialManager`
    - Assert error message mentions the module and exit code is 1
    - _Requirements: 1.4_

- [x] 6. Implement secure token handling
  - [x] 6.1 Add token masking for verbose and debug output
    - When `-Verbose` or `-Debug` is active, replace token values with `****` in diagnostic messages
    - Ensure `Write-Verbose` and `Write-Debug` calls never include raw token values
    - Audit all output paths (stdout, stderr, verbose, debug) to confirm no token leakage
    - _Requirements: 7.1, 7.2, 7.3_

  - [x] 6.2 Write property test: Token secrecy in output streams (Property 8)
    - **Property 8: Token secrecy in output streams**
    - Generate random token values
    - Run the wrapper with `-Verbose` and `-Debug` flags, capture all output streams
    - Assert the token value never appears in any captured output
    - **Validates: Requirements 7.1, 7.2, 7.3**

- [x] 7. Implement custom env-var name support
  - [x] 7.1 Ensure `--env-var` parameter flows through argument parsing to environment injection
    - Verify the custom name is used instead of `BEARER_TOKEN` when `--env-var` is provided
    - Verify default `BEARER_TOKEN` is used when `--env-var` is omitted
    - _Requirements: 5.1, 5.2_

  - [x] 7.2 Write property test: Custom environment variable name (Property 6)
    - **Property 6: Custom environment variable name**
    - Generate random valid env var names
    - Assert the wrapper sets the credential under the custom name, not `BEARER_TOKEN`
    - **Validates: Requirements 5.1**

- [x] 8. Create mcp.json example configuration
  - [x] 8.1 Create a sample `mcp.json` snippet or README section
    - Show single-credential configuration example
    - Show multi-credential configuration example
    - Document the `--env-var` and `--credential` parameter usage
    - _Requirements: 4.1, 4.2, 4.3_

- [x] 9. Final checkpoint
  - Ensure all tests pass, ask the user if questions arise.

## Notes

- Tasks marked with `*` are optional and can be skipped for faster MVP
- Each task references specific requirements for traceability
- Checkpoints ensure incremental validation
- Property tests validate universal correctness properties from the design document
- Unit tests validate specific examples and edge cases
- All tests use Pester v5+ with mocked `Get-StoredCredential` and process invocation
