{
  lib,
  stdenv,
  mkShell,
  cmake,
  ninja,
  pkg-config,
  patchelf,
  git,
  python312,
  rocmPackages,
  rocmEnv,
  rocmArchs ? [ "gfx1101" ],
  enableMonitor ? true,
}:

let
  rocmStdenv = rocmPackages.rocmClangStdenv or stdenv;
  mkRocmShell = mkShell.override { stdenv = rocmStdenv; };

  devPython = python312.withPackages (
    ps:
    (with ps; [
      numpy
      jinja2
      regex
      pyyaml
      tqdm
      requests
      pillow
      psutil
      certifi
      truststore
      charset-normalizer
      idna
      urllib3
      markupsafe
      pytest
    ])
    ++ lib.optional enableMonitor ps.textual
  );

  archList = lib.concatStringsSep ";" rocmArchs;
in
mkRocmShell {
  packages = [
    cmake
    ninja
    pkg-config
    patchelf
    git
    devPython
    rocmEnv
    rocmPackages.llvm.clang
    rocmPackages.llvm.lld
  ];

  shellHook = ''
    export HIP_PLATFORM=amd
    export HIP_COMPILER=clang
    export HIP_RUNTIME=rocclr
    export ROCM_PATH="${rocmEnv}"
    export HIP_PATH="${rocmEnv}"
    export CMAKE_HIP_COMPILER="${rocmEnv.hipCompiler}"
    export STRATA_PYTHON="${devPython}/bin/python3"
    export STRATA_HIP_ARCHS="${archList}"
    if [ -d "${rocmEnv.deviceLibs}/amdgcn/bitcode" ]; then
      export STRATA_ROCM_BITCODE_PATH="${rocmEnv.deviceLibs}/amdgcn/bitcode"
    elif [ -d "${rocmEnv.deviceLibs}/lib/llvm/amdgcn/bitcode" ]; then
      export STRATA_ROCM_BITCODE_PATH="${rocmEnv.deviceLibs}/lib/llvm/amdgcn/bitcode"
    fi
    if [ -d "${rocmEnv}/lib/rocblas/library" ]; then
      export ROCBLAS_TENSILE_LIBPATH="${rocmEnv}/lib/rocblas/library"
    fi
    if [ -d "${rocmEnv}/lib/hipblaslt/library" ]; then
      export HIPBLASLT_TENSILE_LIBPATH="${rocmEnv}/lib/hipblaslt/library"
    fi
    export LD_LIBRARY_PATH="${rocmEnv.libPath}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

    echo "Strata ROCm dev shell (${archList}) — ROCM_PATH=$ROCM_PATH"
    echo "Run tests:   python3 -m pytest terminal/tests/terminal"
    echo "Build flake: nix build"
  '';
}
