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
              strataVision
              strataVisionHip
              sourceRev
              variant
              rocmArchs
              portable
              enableInkling
              enableHy4
              ;
            srcRoot = ./.;
            version = engineVersion;
          };
        in
        pkgs.callPackage ./nix/package.nix {
          inherit
            rocmEnv
            strataEngine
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
          touch "$out"
        '';
      };
    };
}
