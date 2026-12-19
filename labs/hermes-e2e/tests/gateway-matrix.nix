# tests/gateway-matrix.nix — Matrix DM round-trip through the Hermes gateway.
#
# alice (fresh synapse user) DMs @hermes:lab.local -> gateway (mautrix) ->
# agent -> fake LLM -> canned reply -> Matrix. Also asserts the dashboard
# backend answers HTTP. Interactive: nix run .#checks.x86_64-linux.gateway-matrix.driverInteractive
{ pkgs, hermes-agent }:
pkgs.testers.runNixOSTest {
  name = "hermes-gateway-matrix";
  nodes.machine = import ../modules/lab.nix { inherit hermes-agent; };

  testScript = ''
    import time
    t0 = time.monotonic()
    def mark(msg):
        print(f"[lab +{time.monotonic() - t0:6.1f}s] {msg}")

    machine.start()
    machine.wait_for_unit("multi-user.target")
    mark("multi-user.target reached")

    with subtest("synapse + fake LLM are up"):
        machine.wait_for_unit("matrix-synapse.service")
        machine.wait_for_open_port(8008)
        machine.wait_until_succeeds("curl -fsS http://127.0.0.1:8008/_matrix/client/versions")
        machine.wait_for_unit("lab-llm-stub.service")
        machine.wait_until_succeeds("curl -fsS http://127.0.0.1:8000/v1/models | grep -q lab-stub")
        machine.wait_for_unit("lab-matrix-bootstrap.service")
        mark("synapse, stub, bot account ready")

    with subtest("hermes gateway logs into synapse via Matrix adapter"):
        machine.wait_until_succeeds("systemctl is-active --quiet hermes-agent.service", timeout=120)
        # INFO lines go to $HERMES_HOME/logs/*.log, not the journal (console is WARNING+).
        try:
            machine.wait_until_succeeds(
                "grep -rF 'Matrix: logged in as @hermes:lab.local' /var/lib/hermes/.hermes/logs/",
                timeout=180,
            )
        finally:
            print(machine.execute("ls -la /var/lib/hermes/.hermes/logs/; tail -n 40 /var/lib/hermes/.hermes/logs/*.log")[1])
        # server-side proof too: the bot has a device on synapse
        machine.succeed(
            "sqlite3 /var/lib/matrix-synapse/homeserver.db "
            "\"select count(*) from devices where user_id='@hermes:lab.local'\" | grep -qv '^0$'"
        )
        mark("gateway logged in to Matrix")

    with subtest("dashboard backend serves HTTP"):
        machine.wait_for_unit("hermes-backend.service")
        machine.wait_for_open_port(9119, timeout=180)
        code = machine.succeed("curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:9119/").strip()
        mark(f"dashboard GET / -> {code}")
        assert code == "200", f"dashboard returned {code}"

    with subtest("DM round-trip: alice -> bot -> fake LLM -> alice"):
        machine.succeed("matrix-dm register alice alice-pw")
        try:
            out = machine.succeed(
                "matrix-dm dm alice alice-pw @hermes:lab.local 'ping from the nixos test' 'LAB-STUB-REPLY' 180"
            )
            print(out)
        finally:
            print(machine.execute("tail -n 80 /var/lib/hermes/.hermes/logs/*.log")[1])
            print(machine.execute("journalctl -u lab-llm-stub.service --no-pager | tail -n 20")[1])
        machine.succeed("curl -fsS http://127.0.0.1:8000/_stub/requests | grep -F 'ping from the nixos test'")
        mark("DM round-trip OK")

    with subtest("gateway still healthy after the turn"):
        machine.succeed("systemctl is-active --quiet hermes-agent.service")
        machine.succeed("test \"$(systemctl show -P NRestarts hermes-agent.service)\" = 0")
        mark("done")
  '';
}
