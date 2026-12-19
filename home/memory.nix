# Who dies when zephyr runs out of memory (user half; the system half is
# hosts/zephyr/memory.nix, which lets this user's manager lower OOM scores).
{ pkgs, config, ... }:
let
  reap = pkgs.writeShellApplication {
    name = "zephyr-reap";
    runtimeInputs = with pkgs; [ procps coreutils gawk gnugrep findutils git docker-client ];
    text = builtins.readFile ../scripts/zephyr-reap.sh;
  };
in
{
  home.packages = [ reap ];

  # The Hermes gateway (unit owned by `hermes gateway install`) opts out of the
  # kernel OOM killer; everything else in the user manager stays at +200.
  # Takes effect on the gateway's next start, once the manager's floor is -900.
  # OOMPolicy=continue stops systemd from SIGTERM-draining the gateway when a
  # child process inside its cgroup is OOM-killed.
  # ExecReload overrides the unit's hardcoded FHS /bin/kill on NixOS.
  xdg.configFile."systemd/user/hermes-gateway.service.d/oom.conf".text = ''
    [Service]
    OOMScoreAdjust=-900
    OOMPolicy=continue
    ExecReload=
    ExecReload=/run/current-system/sw/bin/kill -USR1 $MAINPID
  '';

  # `hermes gateway install` writes an FHS-only PATH (~/.local/bin:/usr/bin:/bin),
  # omitting /run/current-system/sw/bin. Linking systemd-run and systemctl into
  # ~/.local/bin lets the gateway isolate foreground commands and cron/kanban
  # workers into their own transient user scopes (and reap them) without
  # overriding the unit's managed Node PATH.
  home.file = {
    ".local/bin/systemd-run".source = config.lib.file.mkOutOfStoreSymlink "/run/current-system/sw/bin/systemd-run";
    ".local/bin/systemctl".source = config.lib.file.mkOutOfStoreSymlink "/run/current-system/sw/bin/systemctl";
  };

  # Hourly: kill dev servers older than 48h and orphaned workers, down idle
  # live-local stacks. `zephyr-reap --dry-run` shows what it would take.
  systemd.user.services.zephyr-reap = {
    Unit.Description = "Kill stale dev servers and orphaned workers";
    Service = {
      Type = "oneshot";
      ExecStart = "${reap}/bin/zephyr-reap";
    };
  };
  systemd.user.timers.zephyr-reap = {
    Unit.Description = "Hourly stale-process reaper";
    Timer = {
      OnCalendar = "hourly";
      Persistent = true;
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
