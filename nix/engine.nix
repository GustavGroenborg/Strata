{
  lib,
  stdenv,
  cmake,
  ninja,
  patchelf,
  rocmPackages,
  rocmEnv,
  srcRoot,
  version,
  sourceRev ? "dirty",
  rocmArchs ? [ "gfx1101" ],
  portable ? true,
  enableHipBlasLt ? rocmEnv.enableHipBlasLt,
  enableInkling ? true,
  enableHy4 ? false,
  geometry ? null,
}:

let
  rocmStdenv = rocmPackages.rocmClangStdenv or stdenv;
  archList = lib.concatStringsSep ";" rocmArchs;
  isShape = geometry != null;
  shapeSlug = lib.replaceStrings [ "_" ] [ "-" ] geometry;
in
rocmStdenv.mkDerivation {
  pname = if isShape then "strata-engine-${shapeSlug}" else "strata-engine";
  inherit version;

  src = lib.fileset.toSource {
    root = srcRoot;
    fileset = lib.fileset.unions [
      (srcRoot + "/engine")
      (srcRoot + "/terminal/tools/hip/tune_hipblaslt.cpp")
      (srcRoot + "/terminal/tools/hip/tune_rocblas.cpp")
    ];
  };

  nativeBuildInputs = [
    cmake
    ninja
    patchelf
    rocmPackages.llvm.clang
    rocmPackages.llvm.lld
  ];

  buildInputs = [ rocmEnv ];

  hardeningDisable = [
    "fortify"
    "stackprotector"
    "zerocallusedregs"
  ];

  cmakeDir = "../engine";

  env = {
    HIP_PLATFORM = "amd";
    HIP_COMPILER = "clang";
    HIP_RUNTIME = "rocclr";
    ROCM_PATH = "${rocmEnv}";
    HIP_PATH = "${rocmEnv}";
  };

  preConfigure = ''
    printf '%s\n' "${sourceRev}" > BUILD_ID

    if [ -d "${rocmEnv.deviceLibs}/amdgcn/bitcode" ]; then
      BITCODE_DIR="${rocmEnv.deviceLibs}/amdgcn/bitcode"
    elif [ -d "${rocmEnv.deviceLibs}/lib/llvm/amdgcn/bitcode" ]; then
      BITCODE_DIR="${rocmEnv.deviceLibs}/lib/llvm/amdgcn/bitcode"
    else
      BITCODE_DIR="$(dirname "$(find "${rocmEnv.deviceLibs}" -name 'oclc_abi_version_*.bc' | head -n 1)")"
    fi

    cmakeFlagsArray+=(
      "-DCMAKE_HIP_FLAGS=--rocm-path=${rocmEnv} --rocm-device-lib-path=$BITCODE_DIR"
      "-DSTRATA_ROCM_BITCODE_PATH=$BITCODE_DIR"
    )
  '';

  cmakeFlags = [
    "-DCMAKE_BUILD_TYPE=Release"
    "-DSTRATA_ENABLE_HIP=ON"
    "-DSTRATA_ENABLE_CUDA=OFF"
    "-DSTRATA_BUILD_TESTS=OFF"
    "-DSTRATA_PORTABLE=${if portable then "ON" else "OFF"}"
    "-DCMAKE_HIP_ARCHITECTURES=${archList}"
    "-DCMAKE_HIP_COMPILER=${rocmEnv.hipCompiler}"
    "-DCMAKE_HIP_COMPILER_ROCM_ROOT=${rocmEnv}"
    "-DCMAKE_PREFIX_PATH=${rocmEnv}"
    "-DSTRATA_ROCM_PATH=${rocmEnv}"
    "-DSTRATA_HIP_CXX=${rocmEnv.hipCompiler}"
    "-DSTRATA_INK_HIP_EXTRA_FLAGS=-fPIC"
    "-DSTRATA_BUILD_INKLING=${if (!isShape && enableInkling) then "ON" else "OFF"}"
    "-DSTRATA_BUILD_INKLING2=${if (!isShape && enableInkling) then "ON" else "OFF"}"
    "-DSTRATA_BUILD_HY4=${if (!isShape && enableHy4) then "ON" else "OFF"}"
  ]
  ++ lib.optional isShape "-DSTRATA_GEOMETRY=${geometry}"
  ++ lib.optional (!enableHipBlasLt) "-DCMAKE_DISABLE_FIND_PACKAGE_hipblaslt=ON";

  ninjaFlags =
    if isShape then
      [ "strata" ]
    else
      [
        "strata"
        "strata-device"
      ]
      ++ lib.optional enableInkling "strata-inkling"
      ++ lib.optional enableHy4 "strata-hy4"
      ++ lib.optional enableHipBlasLt "tune_hipblaslt";

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/bin"
    ${if isShape then ''
      install -m755 strata "$out/bin/"
    '' else ''
      install -m755 strata strata-device "$out/bin/"
      ${lib.optionalString enableInkling ''
        if [ -x src/inkling2/strata-inkling ]; then
          install -m755 src/inkling2/strata-inkling "$out/bin/"
        else
          install -m755 strata-inkling "$out/bin/"
        fi
      ''}
      ${lib.optionalString enableHy4 ''
        install -m755 strata-hy4 "$out/bin/"
      ''}
      ${lib.optionalString enableHipBlasLt ''
        install -m755 tune_hipblaslt "$out/bin/"
      ''}
    ''}

    runHook postInstall
  '';

  postFixup = ''
    for bin in "$out"/bin/*; do
      [ -f "$bin" ] && patchelf --add-rpath "${rocmEnv.libPath}" "$bin"
    done
  '';

  passthru = {
    inherit
      rocmArchs
      portable
      enableHipBlasLt
      enableInkling
      enableHy4
      geometry
      ;
  };

  meta = {
    description =
      if isShape then
        "Strata HIP inference engine (${geometry} geometry) built for AMD ROCm"
      else
        "Strata HIP inference engine built for AMD ROCm";
    platforms = [ "x86_64-linux" ];
  };
}
