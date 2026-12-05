{
  lib,
  symlinkJoin,
  rocmPackages,
  enableHipBlasLt ? true,
}:

let
  rocmDeps = [
    rocmPackages.clr
    rocmPackages.hipblas
    rocmPackages.hipblas-common
    rocmPackages.rocblas
    rocmPackages.rocm-device-libs
    rocmPackages.rocm-comgr
    rocmPackages.rocm-runtime
    rocmPackages.rocminfo
  ] ++ lib.optional enableHipBlasLt rocmPackages.hipblaslt;

  selectOutputs =
    pkg:
    if pkg ? outputs then
      map (outName: pkg.${outName}) (
        builtins.filter (outName: builtins.elem outName [ "out" "bin" "lib" "dev" ]) pkg.outputs
      )
    else
      [ pkg ];

  rocmEnv = symlinkJoin {
    name = "strata-rocm-env";
    paths = lib.concatMap selectOutputs rocmDeps;

    passthru = {
      inherit enableHipBlasLt rocmDeps;
      deviceLibs = rocmPackages.rocm-device-libs;
      hipCompiler = "${rocmPackages.llvm.clang}/bin/clang++";
      libPath = lib.makeLibraryPath (
        [
          rocmEnv
          rocmPackages.clr
          rocmPackages.hipblas
          rocmPackages.rocblas
          rocmPackages.rocm-comgr
          rocmPackages.rocm-runtime
        ]
        ++ lib.optional enableHipBlasLt rocmPackages.hipblaslt
      );
    };
  };
in
rocmEnv
