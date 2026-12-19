{
  description = "Hermes Agent e2e lab: NixOS VM tests + interactive lab VM";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/e158d9ed9b51c98974c5e66e1ba1c9e0255fecaa";
    # Clean detached worktree of origin/main (never the dirty main checkout).
    # Bump with: git -C <worktree> checkout --detach origin/main && nix flake update hermes-agent
    # hermes-agent keeps its OWN nixpkgs pin so the package closure matches upstream CI.
    hermes-agent.url = "git+file:///home/sidbin/main-quests/nous-research/hermes-agent.wt/e2e-lab";
  };

  outputs = { self, nixpkgs, hermes-agent }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      lib = nixpkgs.lib;
      labModule = import ./modules/lab.nix { inherit hermes-agent; };

      # build-vm style interactive lab: host ports -> guest services
      labVm = (lib.nixosSystem {
        inherit system;
        modules = [
          "${nixpkgs}/nixos/modules/virtualisation/qemu-vm.nix"
          labModule
          ({ ... }: {
            virtualisation = {
              graphics = false;
              forwardPorts = [
                { from = "host"; host.port = 2222; guest.port = 22; }
                { from = "host"; host.port = 18008; guest.port = 8008; }
              ];
            };
            services.openssh = {
              enable = true;
              settings = { PermitRootLogin = "yes"; PasswordAuthentication = true; };
            };
            users.users.root.password = "lab";
            services.getty.autologinUser = "root";
          })
        ];
      }).config.system.build.vm;

      sshOpts = "-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o PreferredAuthentications=password -o PubkeyAuthentication=no";

      labApp = pkgs.writeShellApplication {
        name = "hermes-lab";
        runtimeInputs = [ pkgs.coreutils ];
        text = ''
          state="''${LAB_STATE_DIR:-''${XDG_STATE_HOME:-$HOME/.local/state}/hermes-e2e}"
          mkdir -p "$state"
          export NIX_DISK_IMAGE="$state/lab.qcow2"
          cat >&2 <<EOF
          ── hermes-e2e lab ────────────────────────────────────────────
           disk (delete to reset): $NIX_DISK_IMAGE
           ssh:        nix run .#ssh -- 'systemctl status hermes-agent'   (root / lab, port 2222)
           synapse:    curl http://127.0.0.1:18008/_matrix/client/versions
           dashboard:  nix run .#ssh -- -N -L 9119:127.0.0.1:9119   then open http://127.0.0.1:9119
           DM the bot: nix run .#ssh -- matrix-dm register alice alice-pw
                       nix run .#ssh -- matrix-dm dm alice alice-pw @hermes:lab.local hi LAB-STUB-REPLY
           stop:       poweroff inside the VM, or Ctrl-a x on this console
          ──────────────────────────────────────────────────────────────
          EOF
          exec ${labVm}/bin/run-hermes-lab-vm "$@"
        '';
      };

      sshApp = pkgs.writeShellApplication {
        name = "hermes-lab-ssh";
        runtimeInputs = [ pkgs.sshpass pkgs.openssh ];
        text = ''exec sshpass -p lab ssh ${sshOpts} -p "''${LAB_SSH_PORT:-2222}" root@127.0.0.1 "$@"'';
      };

      resetApp = pkgs.writeShellApplication {
        name = "hermes-lab-reset";
        text = ''
          state="''${LAB_STATE_DIR:-''${XDG_STATE_HOME:-$HOME/.local/state}/hermes-e2e}"
          rm -fv "$state/lab.qcow2"
        '';
      };
    in
    {
      checks.${system} = {
        gateway-matrix = import ./tests/gateway-matrix.nix { inherit pkgs hermes-agent; };
        cli-surfaces = import ./tests/cli-surfaces.nix { inherit pkgs hermes-agent; };
      };

      packages.${system} = {
        lab-vm = labVm;
        default = labApp;
      };

      apps.${system} = {
        lab = { type = "app"; program = lib.getExe labApp; };
        ssh = { type = "app"; program = lib.getExe sshApp; };
        reset = { type = "app"; program = lib.getExe resetApp; };
        default = self.apps.${system}.lab;
      };
    };
}
