# modules/lab.nix — one NixOS module = the whole Hermes lab node.
#
#   synapse (sqlite, open registration, server_name lab.local, :8008)
#   + fake OpenAI-compatible LLM (127.0.0.1:8000)
#   + hermes-agent via its own nixosModules.default
#       gateway  -> Matrix adapter logged in as @hermes:lab.local
#       backend  -> `hermes dashboard` on 127.0.0.1:9119
#
# Shared by checks.gateway-matrix (runNixOSTest) and apps.lab (build-vm style).
# Every hermes knob is a normal `services.hermes-agent.*` option, so adding a
# service to the lab = setting an option here (see README "Add a service").
{ hermes-agent }:
{ config, lib, pkgs, ... }:
let
  serverName = "lab.local";
  botUser = "hermes";
  botPassword = "hermes-lab-pw";
  stub = ../stubs/openai_stub.py;
  matrixDm = pkgs.writers.writePython3Bin "matrix-dm" { doCheck = false; } (builtins.readFile ../stubs/matrix_dm.py);
in
{
  imports = [ hermes-agent.nixosModules.default ];

  options.lab = {
    serverName = lib.mkOption { type = lib.types.str; default = serverName; readOnly = true; };
    botMxid = lib.mkOption { type = lib.types.str; default = "@${botUser}:${serverName}"; readOnly = true; };
  };

  config = {
    networking.hostName = "hermes-lab";
    networking.firewall.allowedTCPPorts = [ 8008 9119 ];
    environment.systemPackages = [ matrixDm pkgs.curl pkgs.jq pkgs.sqlite ];

    # ── Matrix homeserver ────────────────────────────────────────────────
    services.matrix-synapse = {
      enable = true;
      settings = {
        server_name = serverName;
        public_baseurl = "http://127.0.0.1:8008/";
        database.name = "sqlite3";
        enable_registration = true;
        enable_registration_without_verification = true;
        report_stats = false;
        suppress_key_server_warning = true;
        trusted_key_servers = [ ];
        presence.enabled = false;
        # test traffic is bursty; don't let ratelimits flake the test
        rc_message = { per_second = 1000; burst_count = 1000; };
        rc_registration = { per_second = 1000; burst_count = 1000; };
        rc_login = {
          address = { per_second = 1000; burst_count = 1000; };
          account = { per_second = 1000; burst_count = 1000; };
          failed_attempts = { per_second = 1000; burst_count = 1000; };
        };
        rc_joins = {
          local = { per_second = 1000; burst_count = 1000; };
          remote = { per_second = 1000; burst_count = 1000; };
        };
        rc_invites = {
          per_room = { per_second = 1000; burst_count = 1000; };
          per_user = { per_second = 1000; burst_count = 1000; };
        };
        listeners = [{
          port = 8008;
          bind_addresses = [ "0.0.0.0" ];
          type = "http";
          tls = false;
          x_forwarded = false;
          resources = [{ names = [ "client" ]; compress = false; }];
        }];
      };
    };

    # Register the bot account before the gateway starts (idempotent).
    systemd.services.lab-matrix-bootstrap = {
      description = "Register the Hermes bot account on the lab synapse";
      after = [ "matrix-synapse.service" ];
      requires = [ "matrix-synapse.service" ];
      before = [ "hermes-agent.service" ];
      wantedBy = [ "multi-user.target" ];
      path = [ pkgs.curl matrixDm ];
      serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
      script = ''
        for _ in $(seq 1 120); do
          curl -fsS http://127.0.0.1:8008/_matrix/client/versions >/dev/null && break
          sleep 0.5
        done
        matrix-dm register ${botUser} ${botPassword}
      '';
    };

    # ── Fake LLM ─────────────────────────────────────────────────────────
    systemd.services.lab-llm-stub = {
      description = "OpenAI-compatible canned-reply LLM stub";
      wantedBy = [ "multi-user.target" ];
      before = [ "hermes-agent.service" ];
      environment = { STUB_HOST = "127.0.0.1"; STUB_PORT = "8000"; };
      serviceConfig = {
        ExecStart = "${pkgs.python3}/bin/python3 ${stub}";
        DynamicUser = true;
        Restart = "always";
      };
    };

    # ── Hermes Agent (its own NixOS module) ──────────────────────────────
    services.hermes-agent = {
      enable = true;
      addToSystemPackages = true;
      settings.model = {
        provider = "custom";
        default = "lab-stub";
        base_url = "http://127.0.0.1:8000/v1";
        api_key = "lab-stub-key";
        context_length = 262144;
      };
      # Test-only, non-secret values. Real deployments use environmentFiles.
      environment = {
        MATRIX_HOMESERVER = "http://127.0.0.1:8008";
        MATRIX_USER_ID = config.lab.botMxid;
        MATRIX_PASSWORD = botPassword;
        MATRIX_E2EE_MODE = "off";
        MATRIX_ALLOWED_USERS = "@alice:${serverName}";
        MATRIX_REACTIONS = "false";
        MATRIX_DM_AUTO_THREAD = "false";
      };
      backend.mode = "dashboard"; # hermes-backend.service on 127.0.0.1:9119
    };
    systemd.services.hermes-agent = {
      after = [ "lab-matrix-bootstrap.service" "lab-llm-stub.service" ];
      wants = [ "lab-matrix-bootstrap.service" "lab-llm-stub.service" ];
    };

    virtualisation = {
      memorySize = 4096;
      cores = 4;
      diskSize = 8192;
    };
    system.stateVersion = "26.05";
  };
}
