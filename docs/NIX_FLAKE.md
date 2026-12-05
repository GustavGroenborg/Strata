# Build and run Strata with the Nix flake

Use this guide to build, run and check Strata with the `flake.nix` in the repository root. It is for developers on Linux (`x86_64-linux`) who have Nix and want the pinned ROCm environment without a manual toolchain install. For the regular installer, see [Install Strata](INSTALL.md); for a source build without Nix, see [SOURCE_INSTALL.md](SOURCE_INSTALL.md).

The flake pins `nixpkgs` to `nixos-26.11` and builds the engine with AMD ROCm (gfx1101, RX 7800 XT). It targets `x86_64-linux` only.

## Quick start

| I want to… | Command |
| --- | --- |
| See what the flake offers | `nix flake show` |
| Build the whole `strata` package | `nix build` |
| Run the CLI without installing | `nix run` |
| Open a development shell | `nix develop` |
| Run the smoke check | `nix flake check` |

These commands must be run from the source folder. `nix run` with no arguments uses the flake's default app, which runs the `strata` CLI.

Building takes a long time and downloads the ROCm toolchain and model assets, so keep a terminal open and let it finish. Nothing in this page has been built or run end-to-end by the document author; the commands below are checked against the flake, not executed.

## What the flake provides

| Output | What it is |
| --- | --- |
| `packages.x86_64-linux.default` / `strata` | Full `strata` package: CLI, engine, vision encoders and component manifests |
| `packages.x86_64-linux.strata-engine` | Engine build only (`strata`, `strata-device`, optional helpers) |
| `packages.x86_64-linux.strata-vision` | CPU vision encoder |
| `packages.x86_64-linux.strata-vision-hip` | GPU vision encoder (HIP) |
| `packages.x86_64-linux.strata-components` | Component manifests and install-time verification |
| `packages.x86_64-linux.rocm-env` | ROCm toolchain and libraries (HIP compiler, tensile libs) |
| `apps.x86_64-linux.default` | The `strata` CLI (`nix run`) |
| `devShells.x86_64-linux.default` | A shell with the ROCm environment and Python dependencies |
| `checks.x86_64-linux.cli-smoke` | Smoke check run by `nix flake check` |

Build a single output directly, for example:

```bash
nix build .#strata-engine
nix build .#strata-vision-hip
```

## The smoke check

`nix flake check` runs the `cli-smoke` check. It calls `strata --version` and requires the output to contain both the CLI version and the engine version (read at eval time from `terminal/strata_cli/__init__.py` and `engine/CMakeLists.txt`). It then runs `strata --help` and writes an empty marker file. A failing version check aborts the check.

## The development shell

```bash
nix develop
```

Opens a shell with the ROCm toolchain (HIP compiler, tensile library paths), `STRATA_PYTHON`, `STRATA_HIP_ARCHS` and `STRATA_ROCM_BITCODE_PATH` exported, plus Python and the test runner. Inside the shell:

```bash
python3 -m pytest terminal/tests/terminal
```

builds the whole package, `nix build`, is also available from the shell.

## How the pieces fit

`flake.nix` composes the package from separate pieces (all under `nix/`):

| Piece | File | Notes |
| --- | --- | --- |
| `rocm-env` | `nix/rocm-env.nix` | ROCm symlink-joined environment; passthru exposes `enableHipBlasLt`, `rocmDeps`, `deviceLibs`, `hipCompiler`, `libPath` |
| `strata-engine` | `nix/engine.nix` | CMake/Ninja build of the engine; gfx1101 by default; `STRATA_ENABLE_HIP=ON`; installs `strata` and `strata-device` (plus optional `strata-inkling`, `strata-hy4` and `tune_hipblaslt`) |
| `strata-vision` | `nix/vision.nix` | CPU build of `strata-vision` (`enableHip = false`) |
| `strata-vision-hip` | `nix/vision.nix` | GPU build of `strata-vision` (`enableHip = true`) |
| `strata-components` | `nix/components.nix` | Component manifests in `share/strata/components` with install-time verification |
| `strata` | `nix/package.nix` | CLI wrapper around the pieces; puts `strata-device` and `tune_hipblaslt` on `PATH` |
| dev shell | `nix/devshell.nix` | ROCm `mkShell`; exports the ROCm/Python environment |

The wrapper sets `STRATA_PYTHON`, `PYTHONNOUSERSITE=1`, `STRATA_NO_HANDOVER=1`, `STRATA_COMPONENTS_DIR`, `STRATA_INSTALL_DIR` and `ROCM_PATH`, and optionally `ROCBLAS_TENSILE_LIBPATH` and `HIPBLASLT_TENSILE_LIBPATH`.

## Flake options (not CLI flags)

`mkStrata` accepts `rocmArchs` (default `["gfx1101"]`), `variant` (default `"rx7800xt"`), `enableHipBlasLt` (default `true`), `portable` (default `true`), `enableInkling` (default `true`), `enableHy4` (default `false`) and `enableMonitor` (default `true`). The flake itself calls `mkStrata { }` with no overrides; these are flake-internal options. They have no CLI flags and are not exposed through `nix build` arguments. Changing them requires editing `flake.nix`.

Versions are read from source at eval time, so the flake reports the current versions without hard-coding them: the engine version from `project(strata VERSION ...)` in `engine/CMakeLists.txt`, and the CLI version from `PRODUCT_VERSION` in `terminal/strata_cli/__init__.py`. Fallbacks: `0.1.70` and `0.2.23` respectively.

## Relation to other install paths

- [SOURCE_INSTALL.md](SOURCE_INSTALL.md) covers the `setup.sh`/`START-HERE.bat` source builds this flake complements. `nix develop -c ./setup.sh` is also documented there.
- `strata launch` belongs to the installed Terminal, not to the flake.
- The flake is Linux-only (`x86_64-linux`) and needs a Nix install with flakes enabled.
