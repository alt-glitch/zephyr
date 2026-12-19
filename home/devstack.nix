{ config, lib, tsHost, ... }:
# Local dev for the Nous repos, assembled from existing tools:
#   worktrunk (`wt`)        worktrees, lifecycle hooks, per-branch ports (hash_port), list
#   direnv + nix-direnv     each worktree's flake devShell, cached and GC-rooted
#   labs/hermes-dev         hermes-agent stack (process-compose-flake): gateway + fake LLM, hot reload
#   live-local.sh           hermes-portal's own stack (docker + next dev, port block per worktree)
#   tailscale serve         a stack's UI on https://<tailnet host>:<same port>, tailnet only
#   labs/hermes-e2e         NixOS VM checks (--override-input hermes-agent path:<worktree>)
#
#   wt switch -c <branch>   create (dir <repo>.wt/<branch>), direnv allow, warm the devShell
#   wt dev / wt dev-down    stack for this worktree (+ tailnet URL)
#   wt list                 worktrees, ahead/behind, CI, URL
#   wt remove               stack down, worktree gone, branch deleted if merged
let
  hermesDevState = "\${XDG_STATE_HOME:-$HOME/.local/state}/hermes-dev/{{ worktree_name }}";
  liveLocal = "apps/nous-account-service/scripts/live-local.sh";

  serveOn = port: "tailscale serve --bg --yes --https=${port} http://127.0.0.1:${port} >/dev/null";
  serveOff = port: "tailscale serve --https=${port} off >/dev/null 2>&1 || true";

  agentDown = ''
    ${serveOff "{{ branch | hash_port }}"}
    process-compose -U -u "${hermesDevState}/pc.sock" down 2>/dev/null || true
    wt config state vars clear url >/dev/null 2>&1 || true
  '';
  portalPort = ''$(direnv exec . ${liveLocal} env 2>/dev/null | sed -n "s/^export APP_PORT='\([0-9]*\)'/\1/p")'';
  # live-local's own `down` keeps its compose project running for fast restarts;
  # dev-down stops it (volumes kept), removing the worktree deletes it.
  portalCompose = ''$(direnv exec . ${liveLocal} env 2>/dev/null | sed -n "s/^export COMPOSE_PROJECT='\(.*\)'/\1/p")'';
  portalDown = compose: ''
    p=${portalPort}; [ -n "$p" ] && { ${serveOff "$p"}; }
    c=${portalCompose}
    [ -f apps/nous-account-service/.scratch/live-local/ports.env ] && direnv exec . ${liveLocal} down || true
    [ -n "$c" ] && docker compose -p "$c" ${compose} >/dev/null 2>&1 || true
    wt config state vars clear url >/dev/null 2>&1 || true
  '';
  # worktrunk's own agent skills, from the installed package (never drifts from the binary).
  wtSkills = "${config.programs.worktrunk.package}/share/skills/worktrunk";
in
{
  home.file = lib.mergeAttrsList (map (dir: {
    "${dir}/worktrunk".source = "${wtSkills}/worktrunk";
    "${dir}/wt-switch-create".source = "${wtSkills}/wt-switch-create";
  }) [ ".hermes/skills/autonomous-ai-agents" ".claude/skills" ".codex/skills" ".agents/skills" ]);

  programs.worktrunk = {
    enable = true;
    enableZshIntegration = true; # `wt switch` cd's the shell

    settings = {
      # Matches the existing layout: <repo>.wt/<name> next to the main checkout.
      worktree-path = "{{ repo_path }}/../{{ repo }}.wt/{{ branch | sanitize }}";

      # Every repo: trust its .envrc and build the devShell before the shell lands there.
      pre-start.devshell = "if [ -f .envrc ]; then direnv allow && direnv exec . true; fi";

      # `wt new <branch>`: branch from the freshly fetched remote default branch,
      # not the (often stale) local one that `wt switch -c` uses.
      aliases.new = "git fetch -q {{ remote }} && wt switch --create {{ args[0] }} --base {{ remote }}/{{ default_branch }}";

      # `[list] url` is project-config only; the dev aliases record the URL instead.
      list.custom-columns.URL.template = "{{ vars.url | default('') }}";

      projects."github.com/NousResearch/hermes-agent" = {
        aliases.dev = ''
          ${serveOn "{{ branch | hash_port }}"}
          HERMES_DEV_PORT={{ branch | hash_port }} direnv exec . nix run ~/zephyr/labs/hermes-dev -- -D
          wt config state vars set url=https://${tsHost}:{{ branch | hash_port }}
        '';
        aliases.dev-down = agentDown;
        pre-remove.stack = agentDown + ''rm -rf "${hermesDevState}"'';
      };

      projects."github.com/NousResearch/hermes-portal" = {
        pre-start.deps = "direnv exec . pnpm install --frozen-lockfile";
        aliases.dev = ''
          direnv exec . env NEXT_ALLOWED_DEV_ORIGINS=${tsHost} ${liveLocal} up --no-stripe
          p=${portalPort}
          ${serveOn "$p"}
          wt config state vars set url=https://${tsHost}:$p
        '';
        aliases.dev-down = portalDown "stop";
        pre-remove.stack = portalDown "down -v";
      };
    };
  };
}
