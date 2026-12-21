# PowerShell scripts

| Folder | Contents |
| --- | --- |
| [ADO](ADO/) | Azure DevOps, Advanced Security and Azure Boards |
| [AI/Ollama](AI/Ollama/) | Local model benchmarks, GPU telemetry and VS Code model configuration |
| [GitHub](GitHub/) | GitHub CLI, security alerts, CodeQL, Actions, Copilot and repository administration |
| [NuGet](NuGet/) | Feed authentication and package vulnerabilities |
| [Security](Security/) | CERT C rule export |

The root `Count-SecretScanningPatterns.ps1` forwards to [the GitHub script](GitHub/Count-SecretScanningPatterns.ps1) for compatibility with the scheduled workflows. For other scripts, update existing paths to include their folder.
