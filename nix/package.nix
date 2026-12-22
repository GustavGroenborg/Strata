{
  lib,
  stdenvNoCC,
  python312,
  bash,
  rocmPackages,
  rocmEnv,
  strataEngine,
  strataEngineQ4Lite ? null,
  strataVision,
  strataVisionHip,
  strataComponents,
  srcRoot,
  strataVersion,
  engineVersion,
  enableMonitor ? true,
}:

let
  pythonEnv = python312.withPackages (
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
      zstandard
    ])
    ++ lib.optional enableMonitor ps.textual
  );
in
stdenvNoCC.mkDerivation {
  pname = "strata";
  version = strataVersion;

  src = lib.fileset.toSource {
    root = srcRoot;
    fileset = lib.fileset.unions [
      (lib.fileset.difference
        (lib.fileset.fileFilter (file: !(file.hasExt "pyc")) (srcRoot + "/terminal"))
        (lib.fileset.unions [
          (lib.fileset.maybeMissing (srcRoot + "/terminal/tests"))
          (lib.fileset.maybeMissing (srcRoot + "/terminal/tools/vision"))
        ])
      )
      (lib.fileset.fileFilter (file: !(file.hasExt "pyc")) (
        srcRoot + "/engine/third_party/strata-gguf-py"
      ))
    ];
  };

  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;
  dontPatchELF = true;

  passAsFile = [ "strataWrapper" ];

  strataWrapper = ''
    #!${bash}/bin/bash
    set -euo pipefail
    export STRATA_PYTHON="${pythonEnv}/bin/python3"
    export PYTHONNOUSERSITE=1
    export STRATA_NO_HANDOVER=1
    export STRATA_COMPONENTS_DIR="''${STRATA_COMPONENTS_DIR:-${strataComponents}/share/strata/components}"
    export STRATA_INSTALL_DIR="''${STRATA_INSTALL_DIR:-''${XDG_DATA_HOME:-$HOME/.local/share}/strata/install}"
    export ROCM_PATH="''${ROCM_PATH:-${rocmEnv}}"
    if [ -d "${rocmEnv}/lib/rocblas/library" ]; then
      export ROCBLAS_TENSILE_LIBPATH="''${ROCBLAS_TENSILE_LIBPATH:-${rocmEnv}/lib/rocblas/library}"
    fi
    if [ -d "${rocmEnv}/lib/hipblaslt/library" ]; then
      export HIPBLASLT_TENSILE_LIBPATH="''${HIPBLASLT_TENSILE_LIBPATH:-${rocmEnv}/lib/hipblaslt/library}"
    fi
    export PATH="@out@/bin:${rocmPackages.rocminfo}/bin:''${PATH:-}"
    exec "@out@/share/strata/terminal/bin/strata" "$@"
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/bin" "$out/share/strata"
    cp -r terminal "$out/share/strata/terminal"
    chmod -R u+w "$out/share/strata/terminal"
    mkdir -p "$out/share/strata/terminal/third_party"
    cp -r engine/third_party/strata-gguf-py "$out/share/strata/terminal/third_party/strata-gguf-py"
    chmod -R u+w "$out/share/strata/terminal/third_party/strata-gguf-py"
    printf '%s\n' "${engineVersion}" > "$out/share/strata/terminal/VERSION"
    chmod 0755 "$out/share/strata/terminal/bin/strata"

    substitute "$strataWrapperPath" "$out/bin/strata" --replace-fail "@out@" "$out"
    chmod 0755 "$out/bin/strata"

    ln -s "${strataEngine}/bin/strata-device" "$out/bin/strata-device"
    if [ -x "${strataEngine}/bin/tune_hipblaslt" ]; then
      ln -s "${strataEngine}/bin/tune_hipblaslt" "$out/bin/tune_hipblaslt"
    fi

    runHook postInstall
  '';

  passthru = {
    inherit rocmEnv pythonEnv;
    engine = strataEngine;
    engineQ4Lite = strataEngineQ4Lite;
    vision = strataVision;
    visionHip = strataVisionHip;
    components = strataComponents;
  };

  meta = {
    description = "Strata local LLM inference terminal and HIP engine (AMD RX 7800 XT / ROCm)";
    mainProgram = "strata";
    platforms = [ "x86_64-linux" ];
  };
}
