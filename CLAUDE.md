# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Purpose

A PowerShell script that compacts WSL2 `.vhdx` virtual disk files to reclaim wasted space after files are deleted inside Linux. It works by running `fstrim` inside the distro, shutting down WSL, then shrinking the `.vhdx` using either Hyper-V (`Optimize-VHD`) or `diskpart`.

## Running the Script

Must be run as Administrator in PowerShell:

```powershell
.\wsl-disk-compact.ps1
```

There are no build steps, tests, or linters.

## Architecture

Single file: `wsl-disk-compact.ps1` (~141 lines), structured as a linear sequence:

1. **Distro discovery** — reads `HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Lxss` registry to find installed WSL2 distros and their `ext4.vhdx` paths (avoids fragile `wsl --list` output parsing)
2. **Selection & confirmation** — interactive prompt if multiple distros; detects compact method (`Optimize-VHD` if Hyper-V available, else `diskpart`)
3. **fstrim** — `wsl -d <name> -u root -- fstrim -v /` (non-fatal if it fails)
4. **WSL shutdown** — `wsl --shutdown` + 2s wait to release the VHDX lock
5. **Compact** — `Optimize-VHD -Mode Full` or `diskpart` script via stdin
6. **Report** — before/after size diff in MB

## Key Conventions

- `Set-StrictMode -Version Latest` and `$ErrorActionPreference = 'Stop'` throughout
- `fstrim` must use `-u root` to run with root privileges inside WSL
- The `diskpart` fallback pipes a multi-line string to `diskpart` via stdin (no temp files)
- Color-coded output: White for headers, Cyan for echoed commands, Green for savings summary
