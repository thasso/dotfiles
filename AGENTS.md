# Agent Guidelines for Dotfiles

## Overview

This is a Nix-managed dotfiles repository. The primary mechanism for all
configuration is a **Nix flake** (`nix/flake.nix`) that drives both
system-level setup (NixOS / nix-darwin) and user-level setup (Home Manager).
Almost everything — packages, shell config, git, tmux, editor wiring — is
declared in Nix. A few configurations live outside Nix as standalone trees that
are symlinked in by Home Manager.

## How to apply changes

```
make switch      # rebuild and activate the current host's configuration
make update      # update flake inputs (nixpkgs, home-manager, etc.)
```

`make switch` detects the OS and hostname and selects the right flake output
automatically.

### The personal assistant is pinned, not floating

`nix/flake.nix` pins the `personalAssistant` input (Pandeck) to a release tag
(`?ref=refs/tags/vX.Y.Z`) or an exact commit (`?ref=<branch>&rev=<sha>`), never
to a moving branch. That line plus `flake.lock` is the record of what devbox
runs, so:

- `make switch` reproduces the deployed revision.
- `make update` re-locks the same revision and cannot drag the assistant forward.
- Neither restarts the assistant, and neither even changes its unit: the unit's
  only store paths are the app package and its own drain script, both from the
  app's flake. `restartIfChanged = false` stays as a belt so anything that does
  move the unit cannot interrupt an agent turn as a side effect. A restart means
  a deploy shipped. The flip side: a moved pin takes effect only after
  `pandeck-restart`, which `make pandeck` runs. It restarts the app together
  with the running companion units from the same package, which also keep
  `restartIfChanged = false` (`services.my-pandeck-deploy.companionUnits`:
  credential gateway, vault, gateway edge, relay), in one transaction, so the
  gateway stays up until the app has drained. A new Pandeck long-running unit
  belongs in that list.
- **This host configures no packages for the assistant.** No `extraPackages`, no
  recognizer, no model. The agents' toolbox is this host's own profiles, which
  the service PATH ends in; the app declares what it needs in its
  `config/host-tools.json` and fails its own boot if the host is below a floor.
  Optional capabilities (dictation, docker, java) are discovered and degrade with
  a reason. `sherpa-onnx` in `environment.systemPackages` plus
  `speech.modelDir` is what makes dictation possible; voice conversation adds
  `speech.streamingModelDir`, `speech.ttsModelDir` and `speech.ttsPython` (the
  `pandeck-tts-python` wrapper, also in `environment.systemPackages`) —
  ordinary host config.
- Nothing here reaches into the app flake for a package. The speech weights are
  ours: `nix/pkgs/stt-model-*.nix` and `nix/pkgs/tts-model-*.nix`, our URL and
  our hash, wired through the overlay like `gogcli`/`tempomat` and handed to the
  `speech.*` options. Each is a `fetchzip` on purpose — a fixed-output path
  depends only on name and hash, so `make update` cannot move it (verified
  against two unrelated nixpkgs revisions). Never turn it into a `mkDerivation`: that is input-addressed and
  would churn the assistant's unit on every input update.
- Nothing deploys automatically: the app's GitHub CI never reaches this host.
  `make pandeck REF=<tag|branch|sha>` (default `main`; `scripts/pandeck-deploy`)
  moves the pin, switches, commits the bump here (never pushes) and queues the
  app restart, which drains running agent turns first. `make pandeck-status`
  compares the pin with the latest release and `main`. So `git log
  nix/flake.lock` is the deploy history, and rollback is deploying an older ref.
- Agents can deploy, but only reviewed code. Agent sessions cannot sudo, so a
  commit on `main` or a release tag switches through the root oneshot
  `pandeck-deploy@<sha>.service` (`nix/modules/pandeck-deploy.nix`), which a
  polkit rule lets thasso start. It fetches the public Pandeck repository
  itself, refuses anything not on `main` or tagged, and rebuilds the dotfiles source the running system
  was built from with only the pin changed, so checkout edits still need
  `make switch`. Unmerged branch commits switch this checkout with sudo: human
  only. Keep it that way: Pandeck's NixOS module is evaluated as root.
- `make pandeck` refuses a target on an unmerged branch that changes migrations,
  and a target that lacks migrations the pinned commit already ran, unless
  `ALLOW_MIGRATIONS=1`: the data directory cannot un-run a migration, so either
  case needs a `DATA_DIR` backup first.

## Nix structure (`nix/`)

```
nix/
├── flake.nix                    # Entry point — defines all hosts and wires Home Manager
├── flake.lock
├── pkgs/                        # Custom package derivations
├── hosts/
│   ├── macbox/configuration.nix # nix-darwin (macOS aarch64)
│   ├── devbox/configuration.nix # NixOS (x86_64-linux, bare metal)
│   └── limabox/configuration.nix# NixOS (aarch64-linux, Lima VM on macOS)
└── home/
    ├── thasso.nix               # Home Manager config — the bulk of user setup
    └── zsh/p10k.zsh             # Powerlevel10k prompt theme
```

### Key concepts

- **Three host configurations** share a single Home Manager user config
  (`home/thasso.nix`). Platform differences are handled with `lib.mkIf
pkgs.stdenv.isDarwin` / `lib.optionals`.
- **`home/thasso.nix`** is where most tools are configured: zsh, git, tmux,
  fzf, bat, eza, atuin, delta, ghostty, vscode, and opencode.
- **Packages** are declared in `home.packages` inside `thasso.nix`, not in the
  host configs (those only carry system-level concerns like bootloader,
  networking, SSH).
- **Overlays** in `flake.nix` add `claude-code` to nixpkgs.

### Where to find things

| What you're looking for                  | Where to look                                                   |
| ---------------------------------------- | --------------------------------------------------------------- |
| Which packages are installed             | `nix/home/thasso.nix` → `home.packages`                         |
| Shell aliases and env vars               | `nix/home/thasso.nix` → `programs.zsh`, `home.sessionVariables` |
| Git configuration                        | `nix/home/thasso.nix` → `programs.git`                          |
| Tmux configuration                       | `nix/home/thasso.nix` → `programs.tmux`                         |
| Ghostty terminal config                  | `nix/home/thasso.nix` → `programs.ghostty`                      |
| OpenCode settings                        | `nix/home/thasso.nix` → `programs.opencode`                     |
| System-level config (boot, network, SSH) | `nix/hosts/<hostname>/configuration.nix`                        |
| Custom Nix packages                      | `nix/pkgs/`                                                     |

## Standalone configurations (symlinked by Home Manager)

These directories are **not generated by Nix** — they are maintained directly
and symlinked into place via `home.file` or `xdg.configFile` entries in
`thasso.nix`.

### `nvim/` — Neovim configuration

A full Lua-based Neovim setup using lazy.nvim. Symlinked to `~/.config/nvim`.
Has its own `nvim/AGENTS.md` with detailed guidelines for plugin structure,
keybinding conventions, and the current stack.

### `opencode/` — OpenCode agents and commands

- `opencode/agent/` — Custom agent definitions (PM workflows, planning agents)
- `opencode/command/` — Slash commands (commit, review)

These are referenced from `thasso.nix` (`programs.opencode.agents`,
`programs.opencode.commands`).

### `bin/` — Helper scripts

Small shell scripts placed on `$PATH` via `home.file`:

### `lima/` — Lima VM setup

Scripts and config for creating the NixOS Lima VM (`limabox`).

## Commit style

- Subject: short, imperative ("Add tmux split bindings", not "Added...")
- Body: explain the _why_ and high-level intent, not line-by-line code changes
- Do NOT push upstream without explicit confirmation
