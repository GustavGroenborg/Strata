{
  description = "Strata local inference engine and terminal built with AMD ROCm (gfx1101 / RX 7800 XT)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
  };

  outputs =
    { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs { inherit system; };
      inherit (pkgs) lib;

      engineLines = lib.splitString "\n" (builtins.readFile ./engine/CMakeLists.txt);
      engineVerRe = "project\\(strata VERSION ([0-9]+\\.[0-9]+\\.[0-9]+).*";
      engineVerLine = lib.findFirst (line: builtins.match engineVerRe line != null) null engineLines;
      engineVersion =
        if engineVerLine != null then
          builtins.elemAt (builtins.match engineVerRe engineVerLine) 0
        else
          "0.1.70";

      cliLines = lib.splitString "\n" (builtins.readFile ./terminal/strata_cli/__init__.py);
      cliVerRe = "PRODUCT_VERSION = \"([^\"]+)\".*";
      cliVerLine = lib.findFirst (line: builtins.match cliVerRe line != null) null cliLines;
      strataVersion =
        if cliVerLine != null then
          builtins.elemAt (builtins.match cliVerRe cliVerLine) 0
        else
          "0.2.23";

      sourceRev = self.shortRev or self.dirtyShortRev or "dirty";

      mkStrata = lib.makeOverridable (
        {
          rocmArchs ? [ "gfx1101" ],
          variant ? "rx7800xt",
          enableHipBlasLt ? true,
          portable ? true,
          enableInkling ? true,
          enableHy4 ? false,
          enableQwen4 ? true,
          enableMonitor ? true,
        }:
        let
          rocmEnv = pkgs.callPackage ./nix/rocm-env.nix {
            inherit enableHipBlasLt;
          };

          strataEngine = pkgs.callPackage ./nix/engine.nix {
            inherit
              rocmEnv
              sourceRev
              rocmArchs
              portable
              enableHipBlasLt
              enableInkling
              enableHy4
              ;
            srcRoot = ./.;
            version = engineVersion;
          };

          strataEngineQ4Lite =
            if enableQwen4 then
              pkgs.callPackage ./nix/engine.nix {
                inherit
                  rocmEnv
                  sourceRev
                  rocmArchs
                  portable
                  enableHipBlasLt
                  ;
                srcRoot = ./.;
                version = engineVersion;
                geometry = "q4_lite";
                enableInkling = false;
                enableHy4 = false;
              }
            else
              null;

          strataVision = pkgs.callPackage ./nix/vision.nix {
            inherit
              rocmEnv
              rocmArchs
              portable
              enableHipBlasLt
              ;
            srcRoot = ./.;
            version = engineVersion;
            enableHip = false;
          };

          strataVisionHip = pkgs.callPackage ./nix/vision.nix {
            inherit
              rocmEnv
              rocmArchs
              portable
              enableHipBlasLt
              ;
            srcRoot = ./.;
            version = engineVersion;
            enableHip = true;
          };

          strataComponents = pkgs.callPackage ./nix/components.nix {
            inherit
              rocmEnv
              strataEngine
              strataEngineQ4Lite
              strataVision
              strataVisionHip
              sourceRev
              variant
              rocmArchs
              portable
              enableInkling
              enableHy4
              enableQwen4
              ;
            srcRoot = ./.;
            version = engineVersion;
          };
        in
        pkgs.callPackage ./nix/package.nix {
          inherit
            rocmEnv
            strataEngine
            strataEngineQ4Lite
            strataVision
            strataVisionHip
            strataComponents
            strataVersion
            engineVersion
            enableMonitor
            ;
          srcRoot = ./.;
        }
      );

      strata = mkStrata { };
    in
    {
      packages.${system} = {
        default = strata;
        inherit strata;
        rocm-env = strata.rocmEnv;
        strata-engine = strata.engine;
        strata-engine-q4-lite = strata.engineQ4Lite;
        strata-vision = strata.vision;
        strata-vision-hip = strata.visionHip;
        strata-components = strata.components;
      };

      apps.${system}.default = {
        type = "app";
        program = "${strata}/bin/strata";
      };

      devShells.${system}.default = pkgs.callPackage ./nix/devshell.nix {
        rocmEnv = strata.rocmEnv;
      };

      checks.${system} = {
        cli-smoke = pkgs.runCommand "strata-cli-smoke" { } ''
          ver="$("${strata}/bin/strata" --version)"
          echo "$ver"
          case "$ver" in
            *"${strataVersion}"*"${engineVersion}"*) ;;
            *) echo "unexpected --version output: $ver" >&2; exit 1 ;;
          esac
          "${strata}/bin/strata" --help > /dev/null
          geo="$("${strata.engineQ4Lite}/bin/strata" --geometry)"
          echo "q4_lite geometry: $geo"
          test "$geo" = "q4_lite"
          eng_json="$(STRATA_ENGINE_BACKEND=hip "${strata}/bin/strata" components engine --output json)"
          PYTHONPATH="${strata}/share/strata/terminal" \
            STRATA_COMPONENTS_DIR="${strata.components}/share/strata/components" \
            ENG_JSON="$eng_json" \
            "${strata.pythonEnv}/bin/python3" - <<'PY'
          import json, os, sys
          import zstandard
          from strata_control import qwen4_family

          _ = zstandard.ZstdDecompressor()
          tools_dir = "${strata}/share/strata/terminal/tools"
          sys.path.insert(0, tools_dir)
          from _paths import add_gguf_py
          add_gguf_py()
          import gguf
          gguf_root = "${strata}/share/strata/terminal/third_party/strata-gguf-py"
          assert os.path.realpath(gguf.__file__).startswith(os.path.realpath(gguf_root) + os.sep), (
              f"unexpected gguf location: {gguf.__file__}"
          )
          print("zstandard and gguf checks passed:", zstandard.__version__, gguf.__file__)

          data = json.loads(os.environ["ENG_JSON"])
          shapes = {row["shape"]: row for row in data.get("shapes") or []}
          assert "q4_lite" in shapes, f"q4_lite missing from shapes: {list(shapes)}"
          assert shapes["q4_lite"].get("usable") is True, f"q4_lite not usable: {shapes['q4_lite']}"
          ready = qwen4_family.tier_engine_ready("Compact", "hip")
          assert ready is True, f"tier_engine_ready returned {ready!r}"
          print("q4_lite check passed:", shapes["q4_lite"]["engine"]["version"])
          PY
          touch "$out"
        '';
      };
    };
}
