---
description: Development workflow covering prerequisites, setup, testing, and git conventions
inclusion: auto
---

# Development Workflow

## Getting Started

### Prerequisites

- PowerShell 7+ (`pwsh`)
- Windows PowerShell 5.1 (`powershell.exe`) for Credential Manager access
- CredentialManager module: `Install-Module CredentialManager -Scope CurrentUser`
- Pester v5+ for testing: `Install-Module Pester -Scope CurrentUser -Force`

### Running Tests

```powershell
# Run all tests
pwsh -NoProfile -Command "Invoke-Pester -Path './mcp-credential-wrapper.Tests.ps1' -Output Detailed"

# Run specific property test
pwsh -NoProfile -Command "Invoke-Pester -Path './mcp-credential-wrapper.Tests.ps1' -TagFilter 'Property 1: Credential-to-environment round trip' -Output Detailed"

# Run with pass/fail summary
pwsh -NoProfile -Command "Invoke-Pester -Path './mcp-credential-wrapper.Tests.ps1' -PassThru | Select-Object TotalCount, PassedCount, FailedCount"
```

## Git Workflow

### Branching

- Create a feature branch BEFORE starting spec work: `feat/{spec-name}`
- For bugfix specs, use `fix/{spec-name}`
- Branch from `main` unless specified otherwise

### Spec Files

- Spec files (`.kiro/specs/`) are committed to the repo for documentation
- `.kiro/specs/*/.config.kiro` files are gitignored (internal config)
- `.kiro/settings/` is gitignored (local settings)

### Commits

- Use conventional commit messages:
  - `feat: <description>` for new features
  - `fix: <description>` for bug fixes
  - `chore: <description>` for infrastructure or maintenance
  - `test: <description>` for test-only changes
- Keep commits atomic — one logical change per commit
- Include spec name or task reference in commit body when relevant

### Pre-Commit Checklist

- [ ] All tests pass
- [ ] No secrets or credentials in code
- [ ] No personal identifiers (usernames, emails, paths) hardcoded
- [ ] Code follows PowerShell coding standards
- [ ] New code has test coverage
- [ ] Documentation updated if needed

## Debugging

### Verbose Output

Run the wrapper with `-Verbose` to see execution flow:

```powershell
pwsh -File mcp-credential-wrapper.ps1 "MyTarget" -Verbose -- node server.js
```

### Debug Output

Use `-Debug` for detailed internal state (token values are masked):

```powershell
pwsh -File mcp-credential-wrapper.ps1 "MyTarget" -Verbose -Debug -- node server.js
```

### Common Issues

**CredentialManager module not found in pwsh**

The module may only be installed in Windows PowerShell. Install in both:

```powershell
# Windows PowerShell
powershell -Command "Install-Module CredentialManager -Scope CurrentUser -Force"

# PowerShell Core
pwsh -Command "Install-Module CredentialManager -Scope CurrentUser -Force"
```

**Credential returns garbled characters**

Some tools (like `gh` CLI) store tokens as raw bytes. The wrapper auto-detects and decodes this. If you see non-ASCII characters in verbose output, the byte decoding path is being used — this is expected.

**Tests spawn child processes and are slow**

Property tests 3-9 run in child `pwsh` processes to test exit codes and error handling without killing the test runner. This is by design but adds ~2-3 seconds per iteration.
