{
  description = "Devbox, Macbox & Immobox";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # The assistant's speech runtime only: sherpa-onnx >= 1.13.5 (1.13.3 drops
    # subwords with streaming Nemotron, k2-fsa/sherpa-onnx#3785) and the Kokoro
    # sidecar's Python bindings. Pinned to an exact nixos-unstable commit
    # because moving `nixpkgs` past it currently fails evaluation (the
    # forgejo-runner module). Drop this input once `nixpkgs` reaches 1.13.5+.
    nixpkgsSpeech.url = "github:NixOS/nixpkgs/02c087f3fe673c9e317f206a627cb6b910336dbe";
    claudeCode = {
      url = "github:sadjow/claude-code-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    codexCli = {
      url = "github:sadjow/codex-cli-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    piMono = {
      url = "github:lukasl-dev/pi-mono.nix";
      # pi-mono pins the nixpkgs revision its package expression targets.
      # Following the host input can break the package when nixpkgs removes
      # an attribute before pi-mono has adapted (for example typescript-go).
    };
    nix-darwin = {
      url = "github:nix-darwin/nix-darwin";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixos-lima = {
      url = "github:nixos-lima/nixos-lima/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Personal assistant app (Pandeck: server + web UI). No nixpkgs.follows: the
    # package is built against its own pinned nixpkgs (exactly what its Nix CI
    # validates), keeping the pnpm dependency hash stable.
    #
    # Pinned to a release tag or an exact commit, never to a moving branch:
    # this line together with flake.lock IS the record of which assistant
    # devbox runs, so a plain `make switch` reproduces production instead of
    # rolling it back, and `make update` re-locks the same revision rather than
    # dragging the assistant forward. Move it only with `make pandeck REF=...`
    # (scripts/pandeck-deploy), which pins, switches, commits the bump and
    # queues the unit's restart (restartIfChanged = false), keeping the dotfiles
    # history the deploy history. Roll back by deploying an older ref; a release with a
    # migration also needs the DATA_DIR backup from before it.
    personalAssistant = {
      url = "git+https://github.com/thasso/pandeck.git?ref=main&rev=eff11e84c5eb88ab597a442a8ad29d1e33d3d918";
    };
  };

  outputs = { self, nixpkgs, nixpkgsSpeech, claudeCode, codexCli, piMono, nix-darwin, home-manager, nixos-lima, sops-nix, disko, personalAssistant, ... }:
    let
      overlays = { nixpkgs.overlays = [
        claudeCode.overlays.default
        codexCli.overlays.default
        # nixpkgs removed `libz` (an unmaintained zlib fork); codex-cli-nix
        # still asks for it. Drop once upstream switches to zlib.
        (final: prev: { codex = prev.codex.override { libz = final.zlib; }; })
        piMono.overlays.default
        (final: prev: { gogcli = final.callPackage ./pkgs/gogcli.nix {}; })
        (final: prev: { tempomat = final.callPackage ./pkgs/tempomat.nix {}; })
        # coder CLI pinned to the version of the Coder server we log into
        # (devbox.internal.castlabs.com); the CLI warns on every command when
        # client and server differ. Bump together with the server.
        (final: prev: {
          coder = prev.coder.overrideAttrs (_old: rec {
            version = "2.37.9";
            src = final.fetchurl {
              url = "https://github.com/coder/coder/releases/download/v${version}/coder_${version}_${
                { x86_64-linux = "linux_amd64.tar.gz"; aarch64-linux = "linux_arm64.tar.gz";
                  aarch64-darwin = "darwin_arm64.zip"; }
                  .${final.stdenv.hostPlatform.system}}";
              hash = {
                x86_64-linux = "sha256-TjlNXDmeC7uRlJUuB/p/89qJPIi8CrVch2OK/iDPcA4=";
                aarch64-linux = "sha256-V7Wj0E+rGnDZcv75F2eqW2iJTodTMQywVJtujs3fj/A=";
                aarch64-darwin = "sha256-Lv/KvT6TRvDgU7om95JRuEsAC5rSYrEOmgrMEt0hLjs=";
              }.${final.stdenv.hostPlatform.system};
            };
          });
        })
        # Speech weights for the assistant's dictation and voice conversation.
        # Host packages because the app owns no weights — see the files' own
        # headers for why they are fetchzips (fixed-output ⇒ their paths cannot
        # churn on `make update`).
        (final: prev: {
          stt-model-parakeet-tdt-600m-v2-int8 =
            final.callPackage ./pkgs/stt-model-parakeet-tdt-600m-v2-int8.nix {};
          stt-model-nemotron-streaming-en-560ms-int8 =
            final.callPackage ./pkgs/stt-model-nemotron-streaming-en-560ms-int8.nix {};
          tts-model-kokoro-v1-fp32 =
            final.callPackage ./pkgs/tts-model-kokoro-v1-fp32.nix {};
        })
        # The speech runtime from nixpkgsSpeech (see that input). The Python env
        # comes whole from the same revision, so its bindings match its CLI.
        (final: prev:
          let speechPkgs = nixpkgsSpeech.legacyPackages.${final.stdenv.hostPlatform.system};
          in {
            sherpa-onnx = speechPkgs.sherpa-onnx;
            sherpa-onnx-python = speechPkgs.python3.withPackages (p: [ p.sherpa-onnx ]);
          })
        # direnv's test suite hangs on Darwin (special chars in test dir names)
        (final: prev: {
          direnv = prev.direnv.overrideAttrs (_old:
            prev.lib.optionalAttrs prev.stdenv.hostPlatform.isDarwin {
              doCheck = false;
            });
        })
        # weasyprint has a flaky pixel-rendering test (test_unicode_range) that
        # fails on a 1-pixel color diff; skip its test suite.
        (final: prev: {
          python3Packages = prev.python3Packages // {
            weasyprint = prev.python3Packages.weasyprint.overridePythonAttrs (_old: {
              doCheck = false;
            });
          };
        })
        # worktrunk has Darwin sandbox/process-table-sensitive tests that can
        # fail even though the package builds successfully.
        (final: prev: {
          worktrunk = prev.worktrunk.overrideAttrs (_old:
            prev.lib.optionalAttrs prev.stdenv.hostPlatform.isDarwin {
              doCheck = false;
            });
        })
        # shaka-packager 3.9.3 builds with -Werror, and abseil-cpp
        # 20260817.0 deprecated the Base64Escape(view, std::string*) overload
        # it still calls, so the source no longer compiles. nixpkgs fixed this
        # in PR #569302 by pinning the package to abseil-cpp_202601 (the branch
        # shaka vendors upstream), but nixos-unstable has not advanced past that
        # commit yet. Demoting the one warning class keeps protobuf/abseil on
        # the cached default versions instead of rebuilding them against the
        # older abseil. Drop this once the channel includes 8de7916.
        (final: prev: {
          shaka-packager = prev.shaka-packager.overrideAttrs (old: {
            env = (old.env or { }) // {
              NIX_CFLAGS_COMPILE = toString [
                (old.env.NIX_CFLAGS_COMPILE or "")
                "-Wno-error=deprecated-declarations"
              ];
            };
          });
        })
        # herdr vendors libghostty-vt, whose zig build shells out to
        # xcrun/xcode-select (SDK detection) and Apple's libtool (fat archive),
        # and needs the macOS SDK headers — none of which the nixpkgs build
        # wires up on Darwin, so it fails with DarwinSdkNotFound. Provide the
        # SDK and cctools/xcbuild toolchain so the aarch64-darwin build works.
        (final: prev: prev.lib.optionalAttrs prev.stdenv.hostPlatform.isDarwin {
          herdr = prev.herdr.overrideAttrs (old: {
            nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ prev.xcbuild prev.cctools ];
            buildInputs = (old.buildInputs or [ ]) ++ [ prev.apple-sdk ];
            SDKROOT = "${prev.apple-sdk.sdkroot}";
            DEVELOPER_DIR = "${prev.apple-sdk}";
          });
        })
      ]; };
      homeManagerConfig = {
        home-manager.useGlobalPkgs = true;
        home-manager.useUserPackages = true;
        home-manager.users.thasso = import ./home/thasso.nix;
      };
      serverHomeManagerConfig = {
        home-manager.useGlobalPkgs = true;
        home-manager.useUserPackages = true;
        home-manager.users.thasso = import ./home/base.nix;
      };
    in {
      # ── NixOS (Linux) ──────────────────────────────────────────
      nixosConfigurations.devbox = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          overlays
          sops-nix.nixosModules.sops
          personalAssistant.nixosModules.default
          ./hosts/devbox/configuration.nix
          # The source this very system is built from, so an agent-started
          # Pandeck deploy rebuilds it rather than the (writable) checkout.
          { services.my-pandeck-deploy.flake = "path:${self.sourceInfo.outPath}?dir=nix"; }
          home-manager.nixosModules.home-manager
          homeManagerConfig
        ];
      };

      # ── NixOS (Lima VM) ────────────────────────────────────────
      nixosConfigurations.limabox = nixpkgs.lib.nixosSystem {
        system = "aarch64-linux";
        specialArgs = { inherit nixos-lima; };
        modules = [
          overlays
          sops-nix.nixosModules.sops
          ./hosts/limabox/configuration.nix
          home-manager.nixosModules.home-manager
          homeManagerConfig
        ];
      };

      # ── NixOS (Hetzner VPS) ────────────────────────────────────
      nixosConfigurations.immobox = nixpkgs.lib.nixosSystem {
        system = "aarch64-linux";
        modules = [
          overlays
          sops-nix.nixosModules.sops
          disko.nixosModules.disko
          ./hosts/immobox/configuration.nix
          home-manager.nixosModules.home-manager
          serverHomeManagerConfig
        ];
      };

      # ── nix-darwin (macOS) ─────────────────────────────────────
      darwinConfigurations.macbox = nix-darwin.lib.darwinSystem {
        system = "aarch64-darwin";
        modules = [
          overlays
          sops-nix.darwinModules.sops
          ./hosts/macbox/configuration.nix
          home-manager.darwinModules.home-manager
          homeManagerConfig
        ];
      };
    };
}
