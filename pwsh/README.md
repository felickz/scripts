# PowerShell scripts

| Folder | Contents |
| --- | --- |
| [ADO](ADO/) | Azure DevOps, Advanced Security and Azure Boards |
| [AI/Ollama](AI/Ollama/) | Local model benchmarks, GPU telemetry and VS Code model configuration |
| [GitHub](GitHub/) | GitHub CLI, security alerts, CodeQL, Actions, Copilot and repository administration |
| [NuGet](NuGet/) | Feed authentication and package vulnerabilities |
| [Security](Security/) | CERT C rule export |

On Windows, use [Install-GhAw.ps1](GitHub/Install-GhAw.ps1) with PowerShell 7 to install the GitHub Agentic Workflows extension from a public release. The installer checks the release SHA-256 checksum before installing and leaves GitHub authentication unchanged.
