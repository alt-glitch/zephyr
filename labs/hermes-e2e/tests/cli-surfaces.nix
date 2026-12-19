# tests/cli-surfaces.nix — stdio JSON-RPC surfaces against the same lab node:
#   hermes mcp serve (MCP server), hermes-acp (ACP: initialize -> session/new ->
#   session/prompt answered by the fake LLM), tui_gateway (gateway.ready + RPC).
{ pkgs, hermes-agent }:
let
  stdioRpc = pkgs.writers.writePython3Bin "stdio-rpc" { doCheck = false; } (builtins.readFile ../stubs/stdio_rpc.py);
  mcpReqs = pkgs.writeText "mcp.jsonl" ''
    {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"lab","version":"0"}}}
    {"jsonrpc":"2.0","method":"notifications/initialized"}
    {"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}
  '';
  acpReqs = pkgs.writeText "acp.jsonl" ''
    {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":1,"clientCapabilities":{"fs":{"readTextFile":false,"writeTextFile":false},"terminal":false}}}
    {"jsonrpc":"2.0","id":2,"method":"session/new","params":{"cwd":"/tmp","mcpServers":[]}}
    {"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"sessionId":"$SESSION","prompt":[{"type":"text","text":"ping over acp"}]}}
  '';
  tuiReqs = pkgs.writeText "tui.jsonl" ''
    {"jsonrpc":"2.0","id":1,"method":"session.list","params":{}}
  '';
in
pkgs.testers.runNixOSTest {
  name = "hermes-cli-surfaces";
  nodes.machine = { ... }: {
    imports = [ (import ../modules/lab.nix { inherit hermes-agent; }) ];
    environment.systemPackages = [ stdioRpc ];
  };

  testScript = ''
    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("lab-llm-stub.service")
    machine.wait_until_succeeds("curl -fsS http://127.0.0.1:8000/v1/models")
    run = "runuser -u hermes -- env HOME=/var/lib/hermes HERMES_HOME=/var/lib/hermes/.hermes "

    with subtest("hermes mcp serve: initialize + tools/list"):
        print(machine.succeed(run + "stdio-rpc --timeout 90 ${mcpReqs} -- hermes mcp serve 2>&1"))

    with subtest("hermes-acp: initialize -> session/new -> session/prompt via fake LLM"):
        print(machine.succeed(
            run + "stdio-rpc --timeout 120 --expect LAB-STUB-REPLY ${acpReqs} -- hermes-acp 2>&1"
        ))
        machine.succeed("curl -fsS http://127.0.0.1:8000/_stub/requests | grep -F 'ping over acp'")

    with subtest("tui_gateway: gateway.ready + session.list"):
        py = machine.succeed("sed -n \"s/^export HERMES_PYTHON='\\(.*\\)'$/\\1/p\" $(readlink -f $(command -v hermes))").strip()
        print(machine.succeed(
            run + f"stdio-rpc --timeout 90 --wait-first ${tuiReqs} -- {py} -m tui_gateway.entry 2>&1"
        ))
  '';
}
