#Requires -Modules Pester

<#
.SYNOPSIS
    Pester v5+ tests for mcp-credential-wrapper.ps1
.DESCRIPTION
    Property-based and unit tests for the MCP Credential Wrapper script.
    Uses a lightweight Test-Property helper for property-based testing.
#>

# --- Test Suite ---

Describe 'mcp-credential-wrapper' {

    BeforeAll {
        # --- Lightweight Property-Based Testing Helper ---
        function Test-Property {
            param(
                [scriptblock]$Generator,
                [scriptblock]$Assertion,
                [int]$Iterations = 10
            )
            for ($i = 0; $i -lt $Iterations; $i++) {
                $inputValue = & $Generator
                & $Assertion $inputValue
            }
        }

        # Define stub for Get-StoredCredential so Pester can mock it
        # (the real cmdlet comes from the CredentialManager module which may not be installed in CI)
        if (-not (Get-Command Get-StoredCredential -ErrorAction SilentlyContinue)) {
            function global:Get-StoredCredential {
                param([string]$Target, [string]$Type)
                return $null
            }
        }

        # Mock Get-Module so the module availability check passes during dot-source
        Mock Get-Module { return @{ Name = 'CredentialManager'; Version = '2.0' } } -ParameterFilter { $Name -eq 'CredentialManager' }

        # Mock Get-StoredCredential as a safe default (returns $null)
        Mock Get-StoredCredential { return $null }

        # Dot-source the wrapper script to load its functions into scope
        . "$PSScriptRoot/mcp-credential-wrapper.ps1"
    }

    BeforeEach {
        # Reset mocks to defaults before each test
        Mock Get-Module { return @{ Name = 'CredentialManager'; Version = '2.0' } } -ParameterFilter { $Name -eq 'CredentialManager' }
        Mock Get-StoredCredential { return $null }
    }

    # Placeholder Describe blocks for property and unit tests (added in later tasks)

    Context 'Property Tests' {
        # Property tests will be added by tasks 2.2, 3.3, 3.4, 3.5, 5.3, 5.4, 5.5, 6.2, 7.2

        It 'Property 1: Credential-to-environment round trip' -Tag 'Feature: mcp-credential-wrapper', 'Property 1: Credential-to-environment round trip' {
            # **Validates: Requirements 1.1, 1.2, 2.1, 6.1**
            # For any credential entry, the wrapper should set the corresponding
            # environment variable to the exact password value from Credential Manager.

            # Shared state for the mock to read the current password
            $script:_prop1Password = 'initial'

            # Set up mock at the It-block level so Pester recognizes it
            Mock Get-StoredCredential {
                $secPwd = ConvertTo-SecureString -String $script:_prop1Password -AsPlainText -Force
                return [PSCustomObject]@{ Password = $secPwd }
            }

            Test-Property -Generator {
                # Random alphanumeric target name (5-15 chars)
                $targetLen = Get-Random -Minimum 5 -Maximum 16
                $targetName = -join ((65..90) + (97..122) + (48..57) | Get-Random -Count $targetLen | ForEach-Object { [char]$_ })

                # Random uppercase alphanumeric env var name with underscores (5-15 chars)
                $envLen = Get-Random -Minimum 5 -Maximum 16
                $envChars = (65..90) + (48..57) + @(95) # A-Z, 0-9, _
                $envVarName = -join ($envChars | Get-Random -Count $envLen | ForEach-Object { [char]$_ })
                # Ensure starts with a letter
                $envVarName = [char](Get-Random -Minimum 65 -Maximum 91) + $envVarName.Substring(1)

                # Random non-whitespace password (5-30 chars)
                $pwdLen = Get-Random -Minimum 5 -Maximum 31
                $pwdChars = (33..126) # printable non-space ASCII
                $password = -join ($pwdChars | Get-Random -Count $pwdLen | ForEach-Object { [char]$_ })

                @{
                    TargetName = $targetName
                    EnvVarName = $envVarName
                    Password   = $password
                }
            } -Assertion {
                param($testCase)

                $targetName = $testCase.TargetName
                $envVarName = $testCase.EnvVarName
                $password   = $testCase.Password

                # Update the script-scoped password so the mock returns the right value
                $script:_prop1Password = $password

                # Build credential entry and call Set-CredentialEnvironment
                $credEntry = @{ TargetName = $targetName; EnvVarName = $envVarName }
                Set-CredentialEnvironment -Credentials @($credEntry)

                # Assert the env var was set to the exact password value
                $actual = [System.Environment]::GetEnvironmentVariable($envVarName, 'Process')
                $actual | Should -BeExactly $password -Because "env var '$envVarName' should contain the exact password for target '$targetName'"

                # Clean up the env var
                [System.Environment]::SetEnvironmentVariable($envVarName, $null, 'Process')
            }
        }

        It 'Property 2: Whitespace token rejection' -Tag 'Feature: mcp-credential-wrapper', 'Property 2: Whitespace token rejection' {
            # **Validates: Requirements 2.3**
            # For any credential whose password is empty or composed entirely of
            # whitespace characters, Get-CredentialToken should throw and the error
            # message should NOT contain the actual token value.

            $script:_prop2Password = ''

            Mock Get-StoredCredential {
                $secPwd = ConvertTo-SecureString -String $script:_prop2Password -AsPlainText -Force
                return [PSCustomObject]@{ Password = $secPwd }
            }

            Test-Property -Generator {
                # Generate random whitespace-only passwords: empty, spaces, tabs, mixed
                $len = Get-Random -Minimum 0 -Maximum 6
                if ($len -eq 0) { return '' }
                $wsChars = @(' ', "`t")
                -join (1..$len | ForEach-Object { $wsChars | Get-Random })
            } -Assertion {
                param($whitespacePassword)

                # Verify generator only produces whitespace-only strings
                [string]::IsNullOrWhiteSpace($whitespacePassword) | Should -BeTrue -Because "generator must only produce whitespace-only strings"

                # Update the script-scoped password so the mock returns this value
                $script:_prop2Password = $whitespacePassword

                # Get-CredentialToken should throw for whitespace-only passwords
                { Get-CredentialToken -TargetName 'TestTarget' } | Should -Throw -Because "whitespace-only password (length $($whitespacePassword.Length)) should be rejected"

                # Verify the error message does not expose the raw token value.
                # For whitespace tokens with length > 1, check the exact sequence
                # doesn't appear quoted or delimited in the error message.
                # Single-char whitespace is indistinguishable from normal text spacing.
                if ($whitespacePassword.Length -gt 1) {
                    try {
                        Get-CredentialToken -TargetName 'TestTarget'
                    }
                    catch {
                        $_.Exception.Message | Should -Not -BeLike "*'$whitespacePassword'*" -Because "error message must not contain the quoted token value"
                    }
                }
            }
        }

        It 'Property 3: Missing credential identification' -Tag 'Feature: mcp-credential-wrapper', 'Property 3: Missing credential identification' {
            # **Validates: Requirements 1.3, 6.2**
            # For any set of requested target names where one or more do not exist
            # in Credential Manager, the error output should mention every missing
            # target name and the wrapper should exit with a non-zero exit code.

            $scriptPath = "$PSScriptRoot/mcp-credential-wrapper.ps1"

            Test-Property -Generator {
                # Generate 2-5 random alphanumeric target names
                $count = Get-Random -Minimum 2 -Maximum 6
                $targets = @()
                for ($t = 0; $t -lt $count; $t++) {
                    $len = Get-Random -Minimum 5 -Maximum 13
                    $name = -join ((65..90) + (97..122) + (48..57) | Get-Random -Count $len | ForEach-Object { [char]$_ })
                    # Ensure starts with a letter
                    $name = [char](Get-Random -Minimum 65 -Maximum 91) + $name.Substring(1)
                    $targets += $name
                }

                # Randomly mark some as missing (at least 1 must be missing)
                $existing = @()
                $missing = @()
                foreach ($tgt in $targets) {
                    if ((Get-Random -Minimum 0 -Maximum 2) -eq 0) {
                        $missing += $tgt
                    } else {
                        $existing += $tgt
                    }
                }
                # Ensure at least 1 is missing
                if ($missing.Count -eq 0) {
                    $moveIdx = Get-Random -Minimum 0 -Maximum $existing.Count
                    $missing += $existing[$moveIdx]
                    $existing = @($existing | Where-Object { $_ -ne $missing[0] })
                }

                @{
                    Targets  = $targets
                    Existing = $existing
                    Missing  = $missing
                }
            } -Assertion {
                param($testCase)

                $targets  = $testCase.Targets
                $existing = $testCase.Existing
                $missing  = $testCase.Missing

                # Build credential entries for Set-CredentialEnvironment
                $credEntries = @()
                foreach ($tgt in $targets) {
                    $credEntries += @{ TargetName = $tgt; EnvVarName = "ENV_$tgt" }
                }

                # Build the list of existing target names as a comma-separated string
                $existingList = $existing -join ','

                # Build credential entries JSON-like string for the child process
                $credEntriesStr = ($targets | ForEach-Object {
                    "@{ TargetName = '$_'; EnvVarName = 'ENV_$_' }"
                }) -join ', '

                # Run in a child process because Set-CredentialEnvironment calls
                # exit 1 on failure, which would kill the test runner.
                # Dot-source the script to load functions, override Get-StoredCredential
                # to return valid creds for existing targets and $null for missing ones,
                # then call Set-CredentialEnvironment directly.
                $cmd = @"
function Get-Module { param([switch]`$ListAvailable, [string]`$Name) return @{ Name = 'CredentialManager'; Version = '2.0' } }
function Get-StoredCredential { param([string]`$Target, [string]`$Type) return `$null }
. '$scriptPath'
`$existingTargets = @('$existingList' -split ',')
function Get-StoredCredential {
    param([string]`$Target, [string]`$Type)
    if (`$existingTargets -contains `$Target) {
        `$secPwd = ConvertTo-SecureString -String 'ValidPassword123' -AsPlainText -Force
        return [PSCustomObject]@{ Password = `$secPwd }
    }
    return `$null
}
Set-CredentialEnvironment -Credentials @($credEntriesStr)
"@
                $output = & pwsh -NoProfile -NonInteractive -Command $cmd 2>&1
                $exitCode = $LASTEXITCODE

                # Assert non-zero exit code
                $exitCode | Should -Not -Be 0 -Because "wrapper should exit non-zero when credentials are missing: $($missing -join ', ')"

                # Collect all output as strings
                $allOutput = $output | ForEach-Object { if ($_ -is [string]) { $_ } else { $_.ToString() } }
                $joinedOutput = $allOutput -join "`n"

                # Assert every missing target name appears in the error output
                foreach ($missingTarget in $missing) {
                    $joinedOutput | Should -Match ([regex]::Escape($missingTarget)) -Because "error output should mention missing target '$missingTarget'"
                }

                # Clean up any env vars that may have been set
                foreach ($tgt in $existing) {
                    [System.Environment]::SetEnvironmentVariable("ENV_$tgt", $null, 'Process')
                }
            }
        }

        It 'Property 4: Server argument pass-through' -Tag 'Feature: mcp-credential-wrapper', 'Property 4: Server argument pass-through' {
            # **Validates: Requirements 3.1, 3.2**
            # For any sequence of server command arguments, the child MCP server
            # process should receive those exact arguments in the same order, unchanged.

            $scriptPath = "$PSScriptRoot/mcp-credential-wrapper.ps1"

            # Create a temporary helper script that writes received args to a temp file
            $echoScript = Join-Path ([System.IO.Path]::GetTempPath()) 'echo-args.ps1'
            $argsOutFile = Join-Path ([System.IO.Path]::GetTempPath()) 'echo-args-output.txt'
            Set-Content -Path $echoScript -Value "Set-Content -Path '$argsOutFile' -Value (`$args -join '|')"

            try {
                Test-Property -Generator {
                    # Generate 1-5 random alphanumeric arguments
                    $count = Get-Random -Minimum 1 -Maximum 6
                    $args_ = @()
                    for ($a = 0; $a -lt $count; $a++) {
                        $len = Get-Random -Minimum 3 -Maximum 12
                        $arg = -join ((65..90) + (97..122) + (48..57) | Get-Random -Count $len | ForEach-Object { [char]$_ })
                        $args_ += $arg
                    }
                    $args_
                } -Assertion {
                    param($serverArgs)

                    # Ensure serverArgs is always an array
                    if ($serverArgs -is [string]) { $serverArgs = @($serverArgs) }

                    # Clean up output file from previous iteration
                    Remove-Item -Path $argsOutFile -ErrorAction SilentlyContinue

                    # Build the argument list string for embedding in the child command
                    $argsStr = ($serverArgs | ForEach-Object { "'$_'" }) -join ', '

                    $cmd = @"
function Get-Module { param([switch]`$ListAvailable, [string]`$Name) return @{ Name = 'CredentialManager'; Version = '2.0' } }
function Get-StoredCredential {
    param([string]`$Target, [string]`$Type)
    `$secPwd = ConvertTo-SecureString -String 'TestToken123' -AsPlainText -Force
    return [PSCustomObject]@{ Password = `$secPwd }
}
. '$scriptPath'
Set-CredentialEnvironment -Credentials @(@{ TargetName = 'TestTarget'; EnvVarName = 'BEARER_TOKEN' })
`$serverArgsList = @($argsStr)
`$fullCommand = @('pwsh', '-NoProfile', '-File', '$echoScript') + `$serverArgsList
Start-McpServer -Command `$fullCommand | Out-Null
"@
                    & pwsh -NoProfile -NonInteractive -Command $cmd 2>&1 | Out-Null

                    # Read what the echo script captured
                    $argsOutFile | Should -Exist -Because "echo script should have written the output file"
                    $actual = (Get-Content -Path $argsOutFile -Raw).Trim()

                    $expected = $serverArgs -join '|'
                    $actual | Should -BeExactly $expected -Because "server should receive arguments [$($serverArgs -join ', ')] in order, unchanged"
                }
            }
            finally {
                Remove-Item -Path $echoScript -ErrorAction SilentlyContinue
                Remove-Item -Path $argsOutFile -ErrorAction SilentlyContinue
            }
        }

        It 'Property 5: Exit code propagation' -Tag 'Feature: mcp-credential-wrapper', 'Property 5: Exit code propagation' {
            # **Validates: Requirements 3.4**
            # For any exit code returned by the child MCP server process (0–255),
            # the wrapper should exit with that same exit code.

            $scriptPath = "$PSScriptRoot/mcp-credential-wrapper.ps1"

            Test-Property -Generator {
                # Generate a random exit code between 0 and 255
                Get-Random -Minimum 0 -Maximum 256
            } -Assertion {
                param($exitCode)

                # Run the wrapper in a child process with:
                # - Get-Module override for CredentialManager
                # - Get-StoredCredential mock returning a valid credential
                # - Server command: pwsh -NoProfile -Command "exit $exitCode"
                $cmd = @"
function Get-Module { param([switch]`$ListAvailable, [string]`$Name) return @{ Name = 'CredentialManager'; Version = '2.0' } }
function Get-StoredCredential {
    param([string]`$Target, [string]`$Type)
    `$secPwd = ConvertTo-SecureString -String 'ValidToken123' -AsPlainText -Force
    return [PSCustomObject]@{ Password = `$secPwd }
}
. '$scriptPath'
Set-CredentialEnvironment -Credentials @(@{ TargetName = 'TestTarget'; EnvVarName = 'BEARER_TOKEN' })
`$code = Start-McpServer -Command @('pwsh', '-NoProfile', '-Command', "exit $exitCode")
exit `$code
"@
                & pwsh -NoProfile -NonInteractive -Command $cmd 2>&1 | Out-Null
                $actual = $LASTEXITCODE

                $actual | Should -Be $exitCode -Because "wrapper should propagate exit code $exitCode from child process"
            }
        }

        It 'Property 9: Failed command produces error' -Tag 'Feature: mcp-credential-wrapper', 'Property 9: Failed command produces error' {
            # **Validates: Requirements 3.6**
            # For any non-existent command provided as the MCP server command,
            # the wrapper should write an error identifying the failed command
            # and exit with a non-zero exit code.

            $scriptPath = "$PSScriptRoot/mcp-credential-wrapper.ps1"

            Test-Property -Generator {
                # Generate a random non-existent command name
                $len = Get-Random -Minimum 5 -Maximum 16
                $suffix = -join ((65..90) + (97..122) + (48..57) | Get-Random -Count $len | ForEach-Object { [char]$_ })
                "nonexistent_cmd_$suffix"
            } -Assertion {
                param($cmdName)

                # Run the wrapper in a child process with:
                # - Get-Module override for CredentialManager
                # - Get-StoredCredential mock returning a valid credential
                # - Dot-source the script, call Set-CredentialEnvironment, then Start-McpServer with the non-existent command
                $cmd = @"
function Get-Module { param([switch]`$ListAvailable, [string]`$Name) return @{ Name = 'CredentialManager'; Version = '2.0' } }
function Get-StoredCredential {
    param([string]`$Target, [string]`$Type)
    `$secPwd = ConvertTo-SecureString -String 'ValidToken123' -AsPlainText -Force
    return [PSCustomObject]@{ Password = `$secPwd }
}
. '$scriptPath'
Set-CredentialEnvironment -Credentials @(@{ TargetName = 'TestTarget'; EnvVarName = 'BEARER_TOKEN' })
`$code = Start-McpServer -Command @('$cmdName')
exit `$code
"@
                $output = & pwsh -NoProfile -NonInteractive -Command $cmd 2>&1
                $exitCode = $LASTEXITCODE

                # Assert non-zero exit code
                $exitCode | Should -Not -Be 0 -Because "wrapper should exit non-zero for non-existent command '$cmdName'"

                # Collect all output as strings and check the command name appears in error output
                $allOutput = $output | ForEach-Object { if ($_ -is [string]) { $_ } else { $_.ToString() } }
                $joinedOutput = $allOutput -join "`n"
                $joinedOutput | Should -Match ([regex]::Escape($cmdName)) -Because "error output should identify the failed command '$cmdName'"
            }
        }

        It 'Property 8: Token secrecy in output streams' -Tag 'Feature: mcp-credential-wrapper', 'Property 8: Token secrecy in output streams' {
            # **Validates: Requirements 7.1, 7.2, 7.3**
            # For any token value retrieved from Credential Manager, that value should
            # never appear in the wrapper's standard output, standard error, or
            # verbose/debug output streams. The mask '****' should appear instead.

            $scriptPath = "$PSScriptRoot/mcp-credential-wrapper.ps1"

            Test-Property -Generator {
                # Generate a distinctive random non-whitespace token: SECRET_ + 8-20 random printable ASCII chars
                $len = Get-Random -Minimum 8 -Maximum 21
                $chars = (33..126) | ForEach-Object { [char]$_ }
                $randomPart = -join ($chars | Get-Random -Count $len)
                "SECRET_$randomPart"
            } -Assertion {
                param($tokenValue)

                # Run the wrapper in a child process with -Verbose and -Debug,
                # capturing ALL output streams via *>&1
                $cmd = @"
function Get-Module { param([switch]`$ListAvailable, [string]`$Name) return @{ Name = 'CredentialManager'; Version = '2.0' } }
function Get-StoredCredential {
    param([string]`$Target, [string]`$Type)
    `$secPwd = ConvertTo-SecureString -String '$($tokenValue -replace "'", "''")' -AsPlainText -Force
    return [PSCustomObject]@{ Password = `$secPwd }
}
. '$scriptPath'
`$VerbosePreference = 'Continue'
`$DebugPreference = 'Continue'
Set-CredentialEnvironment -Credentials @(@{ TargetName = 'TestTarget'; EnvVarName = 'BEARER_TOKEN' }) -Verbose -Debug
Start-McpServer -Command @('pwsh', '-NoProfile', '-Command', 'exit 0') -Verbose -Debug
"@
                $output = & pwsh -NoProfile -NonInteractive -Command $cmd *>&1 2>&1

                # Collect all output as strings
                $allOutput = $output | ForEach-Object { if ($_ -is [string]) { $_ } else { $_.ToString() } }
                $joinedOutput = $allOutput -join "`n"

                # Assert the raw token value does NOT appear anywhere in the output
                $joinedOutput | Should -Not -Match ([regex]::Escape($tokenValue)) -Because "token value '$($tokenValue.Substring(0, [Math]::Min(10, $tokenValue.Length)))...' must never appear in any output stream"

                # Assert the mask '****' appears in the output (confirming masking is active)
                $joinedOutput | Should -Match '\*\*\*\*' -Because "masked token placeholder '****' should appear in verbose/debug output"
            }
        }

        It 'Property 6: Custom environment variable name' -Tag 'Feature: mcp-credential-wrapper', 'Property 6: Custom environment variable name' {
            # **Validates: Requirements 5.1**
            # For any valid environment variable name provided via --env-var,
            # the wrapper should use that name instead of BEARER_TOKEN when
            # setting the credential in the environment.

            $script:_prop6Password = 'initial'

            Mock Get-StoredCredential {
                $secPwd = ConvertTo-SecureString -String $script:_prop6Password -AsPlainText -Force
                return [PSCustomObject]@{ Password = $secPwd }
            }

            Test-Property -Generator {
                # Generate a random valid env var name: uppercase letters + digits + underscores,
                # starting with a letter, 5-15 chars. Must NOT be "BEARER_TOKEN".
                do {
                    $len = Get-Random -Minimum 5 -Maximum 16
                    $envChars = (65..90) + (48..57) + @(95) # A-Z, 0-9, _
                    $name = [char](Get-Random -Minimum 65 -Maximum 91) + `
                        (-join ($envChars | Get-Random -Count ($len - 1) | ForEach-Object { [char]$_ }))
                } while ($name -eq 'BEARER_TOKEN')

                # Random non-whitespace password (5-30 chars)
                $pwdLen = Get-Random -Minimum 5 -Maximum 31
                $pwdChars = (33..126) # printable non-space ASCII
                $password = -join ($pwdChars | Get-Random -Count $pwdLen | ForEach-Object { [char]$_ })

                @{
                    EnvVarName = $name
                    Password   = $password
                }
            } -Assertion {
                param($testCase)

                $envVarName = $testCase.EnvVarName
                $password   = $testCase.Password

                # Update the script-scoped password so the mock returns the right value
                $script:_prop6Password = $password

                # Ensure BEARER_TOKEN is clean before the test
                [System.Environment]::SetEnvironmentVariable('BEARER_TOKEN', $null, 'Process')

                # Build credential entry with the custom env var name and call Set-CredentialEnvironment
                $credEntry = @{ TargetName = 'TestTarget'; EnvVarName = $envVarName }
                Set-CredentialEnvironment -Credentials @($credEntry)

                # Assert the custom env var is set to the correct password value
                $actual = [System.Environment]::GetEnvironmentVariable($envVarName, 'Process')
                $actual | Should -BeExactly $password -Because "env var '$envVarName' should contain the exact password"

                # Assert BEARER_TOKEN is NOT set — confirming the custom name was used instead
                $bearerValue = [System.Environment]::GetEnvironmentVariable('BEARER_TOKEN', 'Process')
                $bearerValue | Should -BeNullOrEmpty -Because "BEARER_TOKEN should not be set when a custom env var name '$envVarName' is used"

                # Clean up env vars
                [System.Environment]::SetEnvironmentVariable($envVarName, $null, 'Process')
                [System.Environment]::SetEnvironmentVariable('BEARER_TOKEN', $null, 'Process')
            }
        }

        It 'Property 7: Empty env-var name rejection' -Tag 'Feature: mcp-credential-wrapper', 'Property 7: Empty env-var name rejection' {
            # **Validates: Requirements 5.3**
            # Whitespace-only (or empty) --env-var values must be rejected with non-zero exit
            # and the server must never be launched.

            $scriptPath = "$PSScriptRoot/mcp-credential-wrapper.ps1"

            Test-Property -Generator {
                # Build a random whitespace-only string from spaces, tabs, and empty
                $len = Get-Random -Minimum 0 -Maximum 6
                if ($len -eq 0) { return '' }
                $chars = @(' ', "`t")
                -join (1..$len | ForEach-Object { $chars | Get-Random })
            } -Assertion {
                param($envVarValue)

                # Verify generator only produces whitespace-only strings
                [string]::IsNullOrWhiteSpace($envVarValue) | Should -BeTrue -Because "generator must only produce whitespace-only strings"

                # Run the wrapper in a child process so exit 1 doesn't kill the test runner.
                # Pass the env-var value via an environment variable to avoid quoting issues.
                $env:__TEST_ENVVAR_VALUE = $envVarValue
                $output = & pwsh -NoProfile -NonInteractive -Command "& '$scriptPath' -TargetName 'TestTarget' -EnvVar `$env:__TEST_ENVVAR_VALUE -- echo test" 2>&1
                $exitCode = $LASTEXITCODE
                Remove-Item Env:__TEST_ENVVAR_VALUE -ErrorAction SilentlyContinue

                $exitCode | Should -Not -Be 0 -Because "--env-var of whitespace-only (length $($envVarValue.Length)) should be rejected"

                # The server command ('echo test') must not have been executed
                $stdoutLines = $output | ForEach-Object { if ($_ -is [string]) { $_ } else { $_.ToString() } }
                $stdoutLines | Should -Not -Contain 'test' -Because "server must not launch when env-var is invalid"
            }
        }
    }

    Context 'Unit Tests' {
        # Unit tests will be added by tasks 2.3, 5.6

        BeforeAll {
            $unitScriptPath = "$PSScriptRoot/mcp-credential-wrapper.ps1"
        }

        It 'Credential with missing = produces error and exit 1' -Tag 'Feature: mcp-credential-wrapper', 'Unit: credential-format' {
            # Validates: Requirements 3.5, 6.1
            # Override Get-Module in the child process so the CredentialManager check passes
            $cmd = @"
function Get-Module { param([switch]`$ListAvailable, [string]`$Name) return @{ Name = 'CredentialManager'; Version = '2.0' } }
& '$unitScriptPath' -Credential 'TargetNameNoEquals' -- echo test
"@
            $output = & pwsh -NoProfile -NonInteractive -Command $cmd 2>&1
            $exitCode = $LASTEXITCODE

            $exitCode | Should -Be 1 -Because "--credential without = should be rejected"
            $allOutput = $output | ForEach-Object { $_.ToString() }
            $joined = $allOutput -join "`n"
            $joined | Should -Match 'Invalid --credential format' -Because "error should describe the invalid format"
        }

        It 'Missing server command produces error and exit 1' -Tag 'Feature: mcp-credential-wrapper', 'Unit: missing-server-command' {
            # Validates: Requirements 5.2
            # Override Get-Module in the child process so the CredentialManager check passes
            $cmd = @"
function Get-Module { param([switch]`$ListAvailable, [string]`$Name) return @{ Name = 'CredentialManager'; Version = '2.0' } }
& '$unitScriptPath' -TargetName 'SomeTarget'
"@
            $output = & pwsh -NoProfile -NonInteractive -Command $cmd 2>&1
            $exitCode = $LASTEXITCODE

            $exitCode | Should -Be 1 -Because "missing server command should be rejected"
            $allOutput = $output | ForEach-Object { $_.ToString() }
            $joined = $allOutput -join "`n"
            $joined | Should -Match 'Server command is required' -Because "error should state server command is required"
        }

        It 'Default env var name is BEARER_TOKEN when --env-var not provided' -Tag 'Feature: mcp-credential-wrapper', 'Unit: default-env-var' {
            # Validates: Requirements 5.2
            # Dot-source the script to inspect the $EnvVar default without triggering main execution
            $result = & pwsh -NoProfile -NonInteractive -Command ". '$unitScriptPath'; Write-Output `$EnvVar" 2>&1

            $plainOutput = $result | ForEach-Object { if ($_ -is [string]) { $_ } else { $_.ToString() } }
            $plainOutput | Should -Contain 'BEARER_TOKEN' -Because "default env var should be BEARER_TOKEN"
        }

        It 'Module not installed produces error mentioning CredentialManager and exit 1' -Tag 'Feature: mcp-credential-wrapper', 'Unit: module-not-installed' {
            # Validates: Requirements 1.4
            # Override Get-Module to return $null (simulating CredentialManager not installed),
            # then run the wrapper with valid arguments and assert it fails with exit 1
            # and the error mentions the CredentialManager module.
            $cmd = @"
function Get-Module { param([switch]`$ListAvailable, [string]`$Name) return `$null }
& '$unitScriptPath' -TargetName 'TestTarget' -- echo test
"@
            $output = & pwsh -NoProfile -NonInteractive -Command $cmd 2>&1
            $exitCode = $LASTEXITCODE

            $exitCode | Should -Be 1 -Because "missing CredentialManager module should cause exit 1"
            $allOutput = $output | ForEach-Object { $_.ToString() }
            $joined = $allOutput -join "`n"
            $joined | Should -Match 'CredentialManager' -Because "error should mention the CredentialManager module"
        }
    }

    Context 'Test Infrastructure Sanity' {
        It 'dot-sourced functions are available' {
            Get-Command Test-CredentialManagerModule | Should -Not -BeNullOrEmpty
            Get-Command Get-CredentialToken | Should -Not -BeNullOrEmpty
            Get-Command Set-CredentialEnvironment | Should -Not -BeNullOrEmpty
            Get-Command Start-McpServer | Should -Not -BeNullOrEmpty
        }

        It 'Test-Property helper runs generator and assertion for 10 iterations' {
            $counter = @{ Count = 0 }
            Test-Property -Generator { Get-Random -Minimum 1 -Maximum 1000 } -Assertion {
                param($val)
                $counter.Count++
                $val | Should -BeGreaterThan 0
            }
            $counter.Count | Should -Be 10
        }
    }
}
