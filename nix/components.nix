{
  lib,
  stdenvNoCC,
  python3,
  rocmEnv,
  strataEngine,
  strataVision,
  strataVisionHip,
  srcRoot,
  version,
  sourceRev ? "dirty",
  variant ? "rx7800xt",
  rocmArchs ? [ "gfx1101" ],
  portable ? true,
  enableInkling ? true,
  enableHy4 ? false,
}:

stdenvNoCC.mkDerivation {
  pname = "strata-components";
  inherit version;

  src = lib.fileset.toSource {
    root = srcRoot;
    fileset = srcRoot + "/terminal/strata_control";
  };

  nativeBuildInputs = [ python3 ];

  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;
  dontPatchELF = true;
  doInstallCheck = true;

  env = {
    STRATA_COMP_VERSION = version;
    STRATA_COMP_SOURCE_REV = sourceRev;
    STRATA_COMP_VARIANT = variant;
    STRATA_COMP_ARCHS = lib.concatStringsSep ";" rocmArchs;
    STRATA_COMP_PORTABLE = if portable then "1" else "0";
    STRATA_COMP_ROCM_ENV = "${rocmEnv}";
    STRATA_COMP_HIPBLASLT_ON = if rocmEnv.enableHipBlasLt then "1" else "0";
    STRATA_COMP_INKLING_ON = if enableInkling then "1" else "0";
    STRATA_COMP_HY4_ON = if enableHy4 then "1" else "0";
  };

  passAsFile = [ "stageScript" ];

  stageScript = ''
    import hashlib
    import json
    import os
    import sys
    from pathlib import Path

    sys.path.insert(0, str(Path.cwd() / "terminal"))
    from strata_control import engine_component as ec
    from strata_control import hipblaslt_tuning
    from strata_control import shape_engine

    out_root = Path(os.environ["out"]) / "share" / "strata" / "components"
    version = os.environ["STRATA_COMP_VERSION"]
    source_rev = os.environ["STRATA_COMP_SOURCE_REV"]
    variant = os.environ["STRATA_COMP_VARIANT"]
    archs = [a for a in os.environ["STRATA_COMP_ARCHS"].split(";") if a]
    portable = os.environ["STRATA_COMP_PORTABLE"] == "1"
    rocm_env = os.environ["STRATA_COMP_ROCM_ENV"]
    hipblaslt_on = os.environ["STRATA_COMP_HIPBLASLT_ON"] == "1"
    inkling_on = os.environ["STRATA_COMP_INKLING_ON"] == "1"
    hy4_on = os.environ["STRATA_COMP_HY4_ON"] == "1"

    folder_name = f"{version}-linux-x86_64-hip-{variant}"
    build_id = f"{source_rev}+nix-rocm"

    def sha256_file(path: Path) -> str:
        digest = hashlib.sha256()
        with path.open("rb") as fh:
            for block in iter(lambda: fh.read(1 << 20), b""):
                digest.update(block)
        return digest.hexdigest()

    def write_manifest(pkg_dir: Path, component_id: str, entrypoint: str, *, shape: str = "") -> None:
        files_rel = []
        for path in sorted(pkg_dir.rglob("*")):
            if path.is_symlink() or not path.is_file():
                continue
            rel = path.relative_to(pkg_dir).as_posix()
            if rel == ec.MANIFEST:
                continue
            files_rel.append(rel)
        if entrypoint not in files_rel:
            raise RuntimeError(f"missing entrypoint {entrypoint} in {pkg_dir}")
        ordered = [entrypoint] + [rel for rel in files_rel if rel != entrypoint]
        entries = [
            {
                "path": rel,
                "sha256": sha256_file(pkg_dir / rel),
                "bytes": (pkg_dir / rel).stat().st_size,
            }
            for rel in ordered
        ]
        manifest = {
            "schema_version": ec.SCHEMA_VERSION,
            "id": component_id,
            "name": component_id,
            "version": version,
            "platform": "linux-x86_64",
            "backend": "hip",
            "archs": archs,
            "min_driver": {},
            "build_id": build_id,
            "variant": variant,
            "entrypoint": entrypoint,
            "files": entries,
            "signature": None,
            "local": False,
        }
        if shape:
            manifest["shape"] = shape
        (pkg_dir / ec.MANIFEST).write_text(json.dumps(manifest, indent=1) + "\n", encoding="utf-8")

    main_dir = out_root / "engine" / folder_name
    build_json = {
        "version": version,
        "source": f"nix-rocm {source_rev}",
        "variant": variant,
        "archs": archs,
        "portable": portable,
        "vision": "gpu",
        "vision_cpu": "strata-vision",
        "vision_gpu": "strata-vision-hip",
        "vision_archs": archs,
    }
    if hipblaslt_on:
        lt_ver = hipblaslt_tuning.version_from_header(rocm_env)
        if lt_ver is not None:
            build_json["hipblaslt_version"] = lt_ver
    (main_dir / "BUILD.json").write_text(json.dumps(build_json, indent=1) + "\n", encoding="utf-8")
    write_manifest(main_dir, ec.COMPONENT_ID, "strata")
    ec.verify(ec.read_manifest(main_dir, ec.COMPONENT_ID), full=True)
    if hipblaslt_on and "hipblaslt_version" in build_json:
        problems = hipblaslt_tuning.check_stage(main_dir, archs)
        if problems:
            raise SystemExit("hipblaslt stage check failed:\n" + "\n".join(problems))

    shapes_enabled = []
    if inkling_on:
        shapes_enabled.append((shape_engine.INKLING_SHAPE, "strata-inkling"))
    if hy4_on:
        shapes_enabled.append((shape_engine.HY4_SHAPE, "strata-hy4"))

    for shape_name, entrypoint in shapes_enabled:
        comp_id = shape_engine.component_id(shape_name)
        sdir = out_root / "shapes" / shape_name / "engine" / folder_name
        s_build = {
            "version": version,
            "source": f"nix-rocm {source_rev}",
            "variant": variant,
            "archs": archs,
            "portable": portable,
            "shape": shape_name,
        }
        (sdir / "BUILD.json").write_text(json.dumps(s_build, indent=1) + "\n", encoding="utf-8")
        write_manifest(sdir, comp_id, entrypoint, shape=shape_name)
        ec.verify(ec.read_manifest(sdir, comp_id), full=True)
  '';

  installPhase = ''
    runHook preInstall

    comp_root="$out/share/strata/components"
    pkg_name="${version}-linux-x86_64-hip-${variant}"
    main_dir="$comp_root/engine/$pkg_name"

    mkdir -p "$main_dir"
    # Copy regular files (engine_component.verify explicitly rejects symlinks).
    install -m755 "${strataEngine}/bin/strata" "$main_dir/strata"
    install -m755 "${strataEngine}/bin/strata-device" "$main_dir/strata-device"
    install -m755 "${strataVision}/bin/strata-vision" "$main_dir/strata-vision"
    install -m755 "${strataVisionHip}/bin/strata-vision-hip" "$main_dir/strata-vision-hip"

    ${lib.optionalString enableInkling ''
      ink_dir="$comp_root/shapes/inkling2/engine/$pkg_name"
      mkdir -p "$ink_dir"
      install -m755 "${strataEngine}/bin/strata-inkling" "$ink_dir/strata-inkling"
    ''}

    ${lib.optionalString enableHy4 ''
      hy4_dir="$comp_root/shapes/hy4/engine/$pkg_name"
      mkdir -p "$hy4_dir"
      install -m755 "${strataEngine}/bin/strata-hy4" "$hy4_dir/strata-hy4"
    ''}

    python3 "$stageScriptPath"

    runHook postInstall
  '';

  installCheckPhase = ''
    runHook preInstallCheck

    PYTHONPATH="$PWD/terminal" python3 - <<'PY'
    import os
    from pathlib import Path
    from strata_control import engine_component as ec
    from strata_control import shape_engine

    root = Path(os.environ["out"]) / "share" / "strata" / "components"
    folder = f"{os.environ['STRATA_COMP_VERSION']}-linux-x86_64-hip-{os.environ['STRATA_COMP_VARIANT']}"

    main_dir = root / "engine" / folder
    ec.verify(ec.read_manifest(main_dir, ec.COMPONENT_ID), full=True)

    if os.environ["STRATA_COMP_INKLING_ON"] == "1":
        ink_dir = root / "shapes" / "inkling2" / "engine" / folder
        ec.verify(ec.read_manifest(ink_dir, shape_engine.component_id("inkling2")), full=True)

    if os.environ["STRATA_COMP_HY4_ON"] == "1":
        hy4_dir = root / "shapes" / "hy4" / "engine" / folder
        ec.verify(ec.read_manifest(hy4_dir, shape_engine.component_id("hy4")), full=True)
    PY

    runHook postInstallCheck
  '';

  meta = {
    description = "Immutable Strata HIP engine component directory with verified manifests";
    platforms = [ "x86_64-linux" ];
  };
}
