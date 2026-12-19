{ pkgs, inputs, config, ... }:
let
  herdrSkill = "${inputs.herdr-src}/skills/herdr";

  # `clauded` as a real binary, not just a zsh alias, so herdr panes,
  # non-interactive shells and other agents can launch it too.
  clauded = pkgs.writeShellScriptBin "clauded" ''
    export CLAUDE_CODE_NO_FLICKER=1
    exec "$HOME/.local/bin/claude" --dangerously-skip-permissions "$@"
  '';

  # tqdm-style progress line -> this machine's Discord thread (or any target).
  #   zprog 3 8 "label" ["detail"]      (ZPROG_TO overrides the target)
  zprog = pkgs.writeShellScriptBin "zprog" ''
    d=$1; t=$2; label=$3; detail=''${4:-}
    w=24; f=$(( d * w / t )); pct=$(( d * 100 / t ))
    bar=$(printf '%*s' "$f" "" | tr ' ' '█')$(printf '%*s' "$((w-f))" "" | tr ' ' '░')
    msg=$(printf '`%3d%%|%s| %d/%d` %s' "$pct" "$bar" "$d" "$t" "$label")
    [ -n "$detail" ] && msg="$msg"$'\n'"↳ $detail"
    exec hermes send -q --to "''${ZPROG_TO:-discord}" "$msg"
  '';
in
{
  home.packages = [
    pkgs.herdr # 0.9.1 from nixpkgs (binary cache, no cargo build)
    clauded
    zprog
  ];

  # One pinned skill, linked into every agent that lives here.
  home.file = {
    ".claude/skills/herdr".source = herdrSkill;
    ".codex/skills/herdr".source = herdrSkill;
    ".agents/skills/herdr".source = herdrSkill; # open skills-CLI location
    ".hermes/skills/autonomous-ai-agents/herdr".source = herdrSkill;
  };

  # The herd's home: an always-on headless herdr server. Panes (and the agents
  # in them) survive SSH drops, Discord turns ending, and client detaches.
  # Attach from anywhere with `herdr` (or `et zephyr` then `herdr`).
  systemd.user.services.herdr-server = {
    Unit = {
      Description = "herdr headless server (agent terminal runtime)";
      After = [ "network-online.target" ];
      # Don't take the agents down with a server restart caused by `hm switch`.
      X-RestartIfChanged = false;
    };
    Service = {
      ExecStart = "${pkgs.herdr}/bin/herdr server";
      Environment = [
        "SHELL=/run/current-system/sw/bin/zsh"
        "PATH=${config.home.homeDirectory}/.local/bin:${config.home.homeDirectory}/.nix-profile/bin:/etc/profiles/per-user/sidbin/bin:/run/wrappers/bin:/run/current-system/sw/bin"
      ];
      WorkingDirectory = config.home.homeDirectory;
      Restart = "on-failure";
      RestartSec = 3;
    };
    Install.WantedBy = [ "default.target" ];
  };

  # Phone-readable artifacts + sign-off inbox, on the tailnet only.
  # 127.0.0.1:8484 is published as https://zephyr.<tailnet>.ts.net via
  # `tailscale serve --bg 8484` (tailscale persists that config itself).
  systemd.user.services.zephyr-site = {
    Unit.Description = "zephyr artifacts + sign-off inbox";
    Service = {
      ExecStart = "${pkgs.python3}/bin/python3 %h/zephyr/scripts/site.py";
      Restart = "on-failure";
    };
    Install.WantedBy = [ "default.target" ];
  };

  # ~/.config/herdr/config.toml is left writable on purpose: herdr persists
  # onboarding/UI state there. Pin keys here via xdg.configFile once settled.
}
