# zephyr

NixOS + home-manager flake for `zephyr` (ASUS ROG Zephyrus GU603H), the user environment, custom CLI derivations, and VM test labs.

Host-private modules (guest accounts, AdGuard Home credentials, sops secrets, Tailscale MagicDNS hostname, private user services) live in a separate private flake input (`zephyr-private`) so this repository stays public without leaking personal or network details.

```
hosts/zephyr/        NixOS configuration (hardware, hardening, CA trust)
home/                home-manager modules (CLI, shell, devstack, memory, services, agents)
pkgs/                custom package derivations (shot-scraper, tiger-cli, xurl)
labs/                NixOS VM and dev-stack flakes (hermes-e2e, hermes-dev)
scripts/             local utilities (zephyr-reap.sh, site.py)
```

## Apply

| layer  | who         | command |
|--------|-------------|---------|
| home   | anyone      | `home-manager switch --flake ~/zephyr` (or `nix build '.#homeConfigurations.sidbin.activationPackage' -o result-hm && ./result-hm/activate`) |
| system | human, sudo | `nh os switch` (alias `rebuild`; `nh` points at `~/zephyr`) |

Agents never switch the system layer. System proposals are built on a `proposed/<name>` branch, diffed with `nvd diff /run/current-system result-sys-proposed`, and switched by hand. `main` matches the deployed system.

## Develop

Local worktree dev flows are wired through `home/devstack.nix`:

```sh
wt new sid/my-fix      # worktrunk: worktree at <repo>.wt/sid-my-fix from origin/main,
                       #   direnv allow + devShell warmed
wt dev                 # starts the worktree's local stack and publishes it on the tailnet
wt list                # worktrees: ahead/behind, CI, URL
wt dev-down; wt remove # stack down; worktree + merged branch removed
nix build ~/zephyr/labs/hermes-e2e#checks.x86_64-linux.gateway-matrix \
  --override-input hermes-agent git+file://$PWD
```

## Rules

- Secrets never go in Nix strings (`/nix/store` is world-readable). Use sops or `EnvironmentFile=%h/.config/<x>/env` (`0600`).
- Private host modules, guest accounts, password hashes, Tailscale hostnames, and personal operational notes belong in `zephyr-private`, never in this public repo.
- Docker publishes on `127.0.0.1` by default (Docker DNAT bypasses the NixOS firewall). Pass `-p 0.0.0.0:P:P` to expose explicitly.
- `nixpkgs` is pinned to one rev across system and home-manager so both layers share store paths. Bump it with `nix flake update nixpkgs`, then build both layers.
