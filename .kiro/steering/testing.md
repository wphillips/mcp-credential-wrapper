---
description: Testing guidelines for Pester tests, property-based testing, and test conventions
inclusion: auto
---

# Testing Guidelines

## Framework

- Pester v5+ for all tests
- Lightweight `Test-Property` helper for property-based testing
- All tests in `mcp-credential-wrapper.Tests.ps1`

## Running Tests

```powershell
# Run all tests
Invoke-Pester -Path './mcp-credential-wrapper.Tests.ps1' -Output Detailed

# Run by tag
Invoke-Pester -TagFilter 'Property 1: Credential-to-environment round trip'

# Run unit tests only
Invoke-Pester -TagFilter 'Unit: *'
```

## Test Structure

Use Arrange-Act-Assert with descriptive `It` block names:

```powershell
It 'should [expected behavior] when [condition]' {
    # Arrange
    Mock Get-StoredCredential { return [PSCustomObject]@{ Password = $secPwd } }

    # Act
    $result = Get-CredentialToken -TargetName 'TestTarget'

    # Assert
    $result | Should -BeExactly 'expected-value'
}
```

## Property-Based Testing

The `Test-Property` helper runs a generator + assertion for N iterations:

```powershell
Test-Property -Generator {
    # Return random test input
    @{ TargetName = 'RandomName'; Password = 'RandomPassword' }
} -Assertion {
    param($testCase)
    # Assert invariant holds for this input
    $result | Should -BeExactly $testCase.Password
}
```

### Property Test Patterns

- Generator produces random valid inputs
- Assertion checks an invariant that must hold for ALL inputs
- Default 10 iterations per property
- Use script-scoped variables to communicate with mocks

### When to Use Property Tests

- Round-trip correctness (credential → env var)
- Rejection of invalid inputs (whitespace tokens, empty env vars)
- Preservation of data through transformations (argument pass-through)
- Security invariants (token never appears in output)

## Bugfix Testing Methodology

### Exploration Tests

- Written BEFORE the fix
- Encode the expected correct behavior
- MUST FAIL on unfixed code to confirm the bug exists

### Preservation Tests

- Written BEFORE the fix
- Capture existing correct behavior for non-buggy inputs
- MUST PASS on unfixed code to establish baseline

### Verification

- After fix: exploration tests should PASS (bug is fixed)
- After fix: preservation tests should still PASS (no regressions)

## Mocking Strategy

### Get-StoredCredential

Always mock this — never hit real Credential Manager in tests:

```powershell
# Default safe mock (returns null)
Mock Get-StoredCredential { return $null }

# Mock returning a valid credential
Mock Get-StoredCredential {
    $secPwd = ConvertTo-SecureString -String 'TestPassword' -AsPlainText -Force
    return [PSCustomObject]@{ Password = $secPwd }
}
```

### Get-Module

Mock to simulate CredentialManager module presence/absence:

```powershell
# Module available
Mock Get-Module { return @{ Name = 'CredentialManager'; Version = '2.0' } }

# Module not installed
Mock Get-Module { return $null }
```

### Child Process Tests

Tests that verify exit codes or error output run in child `pwsh` processes to avoid killing the test runner:

```powershell
$output = & pwsh -NoProfile -NonInteractive -Command $cmd 2>&1
$exitCode = $LASTEXITCODE
```

## Testing Checklist

When adding new functionality:

- [ ] Property tests for invariants
- [ ] Unit tests for edge cases
- [ ] Error handling tests
- [ ] Security tests (no token leakage)
- [ ] All existing tests still pass
