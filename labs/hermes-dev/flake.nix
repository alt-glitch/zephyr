{
  description = "hermes-agent dev stack (prototype of an upstream `nix run .#dev`)";

  # Run from a hermes-agent worktree whose devShell is loaded (direnv), so
  # `hermes-checkout` is that worktree's editable venv (`hermes` stays the install):
  #
  #   nix run ~/zephyr/labs/hermes-dev                 # TUI
  #   nix run ~/zephyr/labs/hermes-dev -- -D           # detached (agents, worktrunk alias)
  #   process-compose -U -u $XDG_STATE_HOME/hermes-dev/<wt>/pc.sock process list|down
  #
  # Stack: fake OpenAI-compatible LLM + the gateway from THIS worktree's source,
  # restarted on .py/.yaml edits (watchexec), its api_server platform on
  # 127.0.0.1:$HERMES_DEV_PORT (bearer key in <state>/api.key). Everything is
  # off-the-shelf (process-compose-flake, watchexec, the e2e lab's LLM stub);
  # the only handwritten part is preHook: per-worktree state + ports.

  inputs = {
    # Same nixpkgs as the system and the e2e lab (store paths shared).
    nixpkgs.url = "github:NixOS/nixpkgs/e158d9ed9b51c98974c5e66e1ba1c9e0255fecaa";
    flake-parts.url = "github:hercules-ci/flake-parts";
    process-compose-flake.url = "github:Platonic-Systems/process-compose-flake";
  };

  outputs = inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [ "x86_64-linux" ];
      imports = [ inputs.process-compose-flake.flakeModule ];

      perSystem = { pkgs, lib, ... }: {
        process-compose.default = {
          cli.options.use-uds = true; # socket path comes from PC_SOCKET_PATH (preHook)

          cli.preHook = ''
            [[ -f hermes_cli/main.py ]] || { echo "hermes-dev: run from a hermes-agent worktree root" >&2; exit 1; }
            command -v hermes-checkout >/dev/null || { echo "hermes-dev: no hermes-checkout on PATH; enter the worktree's devShell (direnv) first" >&2; exit 1; }

            # A caller that is itself an agent leaks its session into children.
            unset INVOCATION_ID "''${!HERMES_SESSION_@}"

            state="''${XDG_STATE_HOME:-$HOME/.local/state}/hermes-dev/$(basename "$PWD")"
            mkdir -p "$state/home" "$state/runtime"
            [[ -s $state/api.key ]] || (umask 077; head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n' > "$state/api.key")

            port="''${HERMES_DEV_PORT:-18642}"
            export HERMES_HOME="$state/home" HERMES_RUNTIME_DIR="$state/runtime"
            API_SERVER_KEY="$(<"$state/api.key")"
            export API_SERVER_HOST=127.0.0.1 API_SERVER_PORT="$port" API_SERVER_KEY
            export STUB_PORT=$((port + 1))
            export PC_SOCKET_PATH="$state/pc.sock" PC_LOG_FILE="$state/pc.log"

            [[ -f $HERMES_HOME/config.yaml ]] || printf '%s\n' \
              'model:' '  provider: custom' '  default: lab-stub' \
              "  base_url: http://127.0.0.1:$STUB_PORT/v1" '  api_key: lab-stub-key' '  context_length: 262144' \
              > "$HERMES_HOME/config.yaml"
            echo "hermes-dev: api http://127.0.0.1:$port (key $state/api.key) · llm :$STUB_PORT · state $state" >&2
          '';

          settings.processes = {
            llm-stub = {
              command = "${pkgs.python3}/bin/python3 ${../hermes-e2e/stubs/openai_stub.py}";
              readiness_probe = {
                exec.command = "${pkgs.curl}/bin/curl -sf http://127.0.0.1:$STUB_PORT/v1/models";
                period_seconds = 1;
              };
              availability.restart = "on_failure";
            };
            gateway = {
              # The gateway has no in-process reload; restarting is the right semantic.
              command = lib.concatStringsSep " " [
                "${pkgs.watchexec}/bin/watchexec --restart --stop-signal SIGTERM --stop-timeout 15s"
                "--debounce 400ms --exts py,yaml,toml"
                "--ignore '**/tests/**' --ignore '**/node_modules/**' --ignore '**/web/**'"
                "--ignore '**/ui-tui/**' --ignore '**/apps/**' --ignore '**/website/**'"
                "-- hermes-checkout gateway run --replace --force --external-supervisor"
              ];
              depends_on.llm-stub.condition = "process_healthy";
              readiness_probe = {
                exec.command = "${pkgs.curl}/bin/curl -sf http://127.0.0.1:$API_SERVER_PORT/health";
                period_seconds = 2;
                failure_threshold = 60;
              };
              availability.restart = "on_failure";
            };
          };
        };
      };
    };
}
