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
  enableHip ? false,
  rocmArchs ? [ "gfx1101" ],
  portable ? true,
  enableHipBlasLt ? rocmEnv.enableHipBlasLt,
}:

let
  buildStdenv = if enableHip then (rocmPackages.rocmClangStdenv or stdenv) else stdenv;
  archList = lib.concatStringsSep ";" rocmArchs;
in
buildStdenv.mkDerivation {
  pname = if enableHip then "strata-vision-hip" else "strata-vision";
  inherit version;

  src = lib.fileset.toSource {
    root = srcRoot;
    fileset = lib.fileset.unions [
      (srcRoot + "/terminal/tools/vision")
      (srcRoot + "/engine/cmake/strata_symbols.cmake")
      (srcRoot + "/engine/third_party/stb")
      (srcRoot + "/engine/include/strata/core/kpack_path.hpp")
    ];
  };

  nativeBuildInputs = [
    cmake
    ninja
    patchelf
  ] ++ lib.optionals enableHip [
    rocmPackages.llvm.clang
    rocmPackages.llvm.lld
  ];

  buildInputs = lib.optional enableHip rocmEnv;

  hardeningDisable = lib.optionals enableHip [
    "fortify"
    "stackprotector"
    "zerocallusedregs"
  ];

  cmakeDir = "../terminal/tools/vision";

  env = lib.optionalAttrs enableHip {
    HIP_PLATFORM = "amd";
    HIP_COMPILER = "clang";
    HIP_RUNTIME = "rocclr";
    ROCM_PATH = "${rocmEnv}";
    HIP_PATH = "${rocmEnv}";
  };

  preConfigure = lib.optionalString enableHip ''
    if [ -d "${rocmEnv.deviceLibs}/amdgcn/bitcode" ]; then
      BITCODE_DIR="${rocmEnv.deviceLibs}/amdgcn/bitcode"
    elif [ -d "${rocmEnv.deviceLibs}/lib/llvm/amdgcn/bitcode" ]; then
      BITCODE_DIR="${rocmEnv.deviceLibs}/lib/llvm/amdgcn/bitcode"
    else
      BITCODE_DIR="$(dirname "$(find "${rocmEnv.deviceLibs}" -name 'oclc_abi_version_*.bc' | head -n 1)")"
    fi

    cmakeFlagsArray+=(
      "-DCMAKE_HIP_FLAGS=--rocm-path=${rocmEnv} --rocm-device-lib-path=$BITCODE_DIR"
    )
  '';

  cmakeFlags = [
    "-DCMAKE_BUILD_TYPE=Release"
    "-DSTRATA_VISION_CUDA=OFF"
    "-DSTRATA_VISION_HIP=${if enableHip then "ON" else "OFF"}"
    "-DSTRATA_PORTABLE=${if portable then "ON" else "OFF"}"
  ]
  ++ lib.optionals enableHip [
    "-DSTRATA_VISION_HIP_ARCHS=${archList}"
    "-DCMAKE_HIP_COMPILER=${rocmEnv.hipCompiler}"
    "-DCMAKE_HIP_COMPILER_ROCM_ROOT=${rocmEnv}"
    "-DCMAKE_PREFIX_PATH=${rocmEnv}"
  ]
  ++ lib.optional (enableHip && !enableHipBlasLt) "-DCMAKE_DISABLE_FIND_PACKAGE_hipblaslt=ON";

  ninjaFlags = [ "strata-vision" ];

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/bin"
    ${if enableHip then ''
      install -m755 bin/strata-vision-hip "$out/bin/"
    '' else ''
      install -m755 bin/strata-vision "$out/bin/"
    ''}

    runHook postInstall
  '';

  postFixup = lib.optionalString enableHip ''
    patchelf --add-rpath "${rocmEnv.libPath}" "$out/bin/strata-vision-hip"
  '';

  meta = {
    description =
      if enableHip then
        "Strata GPU vision reader built for AMD ROCm"
      else
        "Strata CPU vision reader";
    platforms = [ "x86_64-linux" ];
  };
}
