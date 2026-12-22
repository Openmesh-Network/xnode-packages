{
  inputs = {
    xnode-builders.url = "github:Openmesh-Network/xnode-builders";
  };

  outputs =
    inputs:
    let
      name = "selkies";
      version = "2.3.1";
    in
    (inputs.xnode-builders.lib.builders.rust {
      inherit name version;
      skipTests = true; # the test suite is not set up for the Nix sandbox
      getArgs =
        { pkgs, ... }:
        let
          upstream = pkgs.fetchFromGitHub {
            owner = "selkies-project";
            repo = "selkies";
            tag = version;
            hash = "sha256-+T54UXIoqd7KVGVVzaxzVeKxzeezEkmE4UqlxOgyhsY=";
          };

          modules =
            dir:
            pkgs.importNpmLock.buildNodeModules {
              npmRoot = upstream + "/web/${dir}";
              inherit (pkgs) nodejs;
            };

          # Answers gendb.ts's requests with the nixpkgs copy of the controller DB
          offlineFetch = pkgs.writeText "offline-fetch.mjs" ''
            import fs from "node:fs";
            const db = fs.readFileSync("${pkgs.sdl_gamecontrollerdb}/share/gamecontrollerdb.txt");
            globalThis.fetch = async (url) =>
              String(url).includes("/commits/")
                ? Response.json({ sha: "0".repeat(40) })
                : new Response(db);
          '';

          # Same steps as scripts/ci/build-web.sh; the server embeds dist/web
          src = pkgs.stdenv.mkDerivation {
            name = "selkies-src-with-web-${version}";
            src = upstream;
            nativeBuildInputs = [ pkgs.nodejs ];
            dontConfigure = true;
            dontFixup = true;

            buildPhase = ''
              export HOME=$TMPDIR
              cp -r ${modules "selkies-web-core"}/node_modules web/selkies-web-core/
              cp -r ${modules "selkies-dashboard"}/node_modules web/selkies-dashboard/
              chmod -R u+w web/*/node_modules

              # --ignore-scripts skips postbuild (gendb.ts), which downloads
              (cd web/selkies-web-core && npm run build --ignore-scripts)
              (cd web/selkies-web-core && node --import ${offlineFetch} gendb.ts)
              (cd web/selkies-dashboard && SELKIES_INJECT=1 npm run build)

              mkdir -p dist
              cp -r web/selkies-dashboard/dist dist/web
              printf '%s' '{"name":"Selkies","short_name":"Selkies","display":"fullscreen","background_color":"#000000","theme_color":"#000000","icons":[{"src":"icon-512.png","type":"image/png","sizes":"512x512"}],"start_url":"."}' > dist/web/manifest.json
              cp docs/assets/logo/icon-512x512.png dist/web/icon-512.png
              cp docs/assets/logo/favicon.ico dist/web/favicon.ico
              test -f dist/web/index.html
              rm -rf web/*/node_modules web/*/dist
            '';

            installPhase = "cp -r . $out";
          };

          runtimeLibs = with pkgs; [
            libGL
            libgbm
            libva
            wayland
            libxkbcommon
            libpulseaudio
            vulkan-loader
            libx11
            libxcb
          ];
        in
        {
          inherit src;

          # Added to the runpath of every binary by xnode-builders
          rpath = map (p: "${pkgs.lib.getLib p}/lib") runtimeLibs ++ [ "/run/opengl-driver/lib" ];

          override.common.crane.buildPackage = {
            pname = name;
            inherit version;
            # Fetch git dependencies as fixed-output derivations, so evaluation needs no host git
            cargoVendorDir = (inputs.xnode-builders.inputs.crane.mkLib pkgs).vendorCargoDeps {
              inherit src;
              outputHashes = {
                "git+https://github.com/pop-os/cosmic-text?rev=b07cb90a872cb9fec7fea1c72d734f81907fe3ad#b07cb90a872cb9fec7fea1c72d734f81907fe3ad" =
                  "sha256-QG9XYbOC1muER6nT/Ey+5oeI4MjWhUCdYaxNugcSlAM=";
                "git+https://github.com/selkies-project/smithay?rev=08af580401ddaafda3353f0da6dc0c0558a4d884#08af580401ddaafda3353f0da6dc0c0558a4d884" =
                  "sha256-EyY4Po+L052LaWyo6UGVKUF4XguCkDhTpgfwlQLsBf0=";
              };
            };
            # The default source filter would drop dist/web, patches, headers, etc.
            inherit src;
            cargoExtraArgs = "--locked -p selkies -p selkies-desktop";
            nativeBuildInputs = with pkgs; [
              pkg-config
              cmake
              nasm
              rustPlatform.bindgenHook
            ];
            dontUseCmakeConfigure = true;
            buildInputs =
              runtimeLibs
              ++ (with pkgs; [
                dav1d
                libde265
                libopus
                libdrm
                libinput
                udev
                pixman
                x264
                x265
                libvpx
                svt-av1
              ]);
          };
        };
      module = {
        network = false;
        storage = false;
        userService = true;
      };
    });
}
