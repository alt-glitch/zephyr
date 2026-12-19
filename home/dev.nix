{ pkgs, ... }:
{
  # Per-project environments: drop a flake.nix / devenv.nix + .envrc in a repo
  # (or worktree) and the shell (and any agent that cd's there) gets exactly
  # that toolchain. Nothing global to install, nothing to "remember".
  programs.direnv = {
    enable = true;
    nix-direnv.enable = true; # cached, GC-rooted dev shells — instant re-entry
    enableZshIntegration = false; # hook is sourced (build-time generated) in shell.nix
    config.global = {
      hide_env_diff = true;
      warn_timeout = "30s";
    };
  };

  home.packages = with pkgs; [
    devenv # declarative services (postgres/redis/…) per repo
    nh # nixos-rebuild / home-manager front-end with diffs
    nvd # closure diffs: "what does this switch change?"
    nix-output-monitor # `nom build` — live build graph
    nix-tree # interactive closure size explorer
    nixfmt
    just
    process-compose # what devenv uses to run service stacks
  ];
}
