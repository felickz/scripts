# Local Ollama benchmarks

Run these scripts from this folder in **PowerShell 7 on Windows** with an NVIDIA GPU. They call Ollama at `127.0.0.1:11434` and use `nvidia-smi` and NVML for GPU telemetry. GPU power readings exclude the rest of the PC.

## Compare models

Start Ollama and use `ollama list` to check which models are installed. Pull any missing models you want to compare. Close other inference clients and wait for `ollama ps` to show no loaded models.

```powershell
./Compare-LocalModels.ps1 -Models 'gpt-oss:20b','gemma4:26b','gemma4:31b'
```

Pass a subset of these names to test fewer models. The script warms up each model, runs three 256-token coding samples with a 4096-token context, and unloads it. It appends to `Model-Comparison-<speed>.csv` and `Power-<speed>.csv`. Compare median TPS across the three samples per model. The buffer fields are estimates parsed from the local Ollama server log and can vary by runtime version.

## Compare memory settings

Run the first command before changing memory settings. Run the second after rebooting with the new settings.

```powershell
./Ollama-Benchmark.ps1 -Phase before
./Ollama-Benchmark.ps1 -Phase after
```

This tests `gpt-oss:20b` with automatic GPU placement and again with 10 GPU layers. Check the reported GPU share because automatic placement depends on available VRAM. Runs 1–3 are timed samples. Run 0 warms up the model, and extra automatic runs exercise sustained GPU load. Each phase writes a timestamped folder with timings, telemetry and sample text. The after phase compares against the most recently modified before folder. Keep the driver, model version and background workload consistent. Use a separate stability test for RAM.

## Optional VS Code model

```powershell
ollama create gpt-oss:20b-vscode -f ./Modelfile.vscode
```

This creates a separate name with a 65,536-token context default. Select it in VS Code and check `ollama ps` after sending a prompt. Larger windows require more memory.
