# hermes-e2e — declarative NixOS lab for Hermes Agent

One NixOS module (`modules/lab.nix`) describes a whole Hermes deployment:
Synapse (sqlite, open registration, `server_name = lab.local`), a fake
OpenAI-compatible LLM (`stubs/openai_stub.py`, canned reply
`LAB-STUB-REPLY: …`), and Hermes Agent through its **own**
`nixosModules.default` (gateway + `hermes dashboard` backend). The same module
is booted two ways:

| Output | What | Needs |
|---|---|---|
| `checks.x86_64-linux.gateway-matrix` | `pkgs.testers.runNixOSTest`, hermetic, pass/fail | `/dev/kvm`, nix sandbox. No root, no daemon |
| `checks.x86_64-linux.cli-surfaces` | same node; `hermes mcp serve`, `hermes-acp` (prompt round-trip), `tui_gateway` over stdio JSON-RPC | same |
| `…gateway-matrix.driverInteractive` | same VM, Python REPL (`machine.succeed(...)`) | same |
| `apps.x86_64-linux.lab` (`nix run .#lab`) | long-lived build-vm with ssh + port forwards | `/dev/kvm`. No root |

Inputs: nixpkgs pinned to `e158d9ed…`; hermes-agent from the clean detached
worktree `~/main-quests/nous-research/hermes-agent.wt/e2e-lab`
(origin/main). hermes-agent keeps its own nixpkgs pin, so the hermes package
closure is exactly what upstream CI builds; only the VM OS comes from our pin.

## Agent quick reference

```bash
cd ~/zephyr/labs/hermes-e2e

# 1. Hermetic e2e test (boots VM, DMs the bot over Matrix, asserts the reply)
nix build '.#checks.x86_64-linux.gateway-matrix' -L
#    (zsh: quote the '#'. Re-run a passed test: add --rebuild)

# 2. Poke the same VM interactively from Python
nix run '.#checks.x86_64-linux.gateway-matrix.driverInteractive'
>>> machine.start(); machine.wait_for_unit("hermes-agent.service")
>>> print(machine.succeed("journalctl -u hermes-agent -n 50"))
>>> test_script()            # run the whole scripted test
>>> machine.shell_interact() # raw root shell

# 3. Long-lived lab VM (background it; serial console goes to the log)
nix run '.#lab' > /tmp/hermes-lab.log 2>&1 &
nix run '.#ssh' -- 'systemctl is-active hermes-agent hermes-backend matrix-synapse'
nix run '.#ssh' -- matrix-dm register alice alice-pw
nix run '.#ssh' -- matrix-dm dm alice alice-pw @hermes:lab.local 'hello' LAB-STUB-REPLY
curl http://127.0.0.1:18008/_matrix/client/versions           # guest synapse
nix run '.#ssh' -- -N -L 9119:127.0.0.1:9119 &                # dashboard -> http://127.0.0.1:9119
nix run '.#ssh' -- poweroff                                    # stop
nix run '.#reset'                                              # delete the disk => pristine next boot
```

Ports: host `2222`→guest ssh (root / `lab`), host `18008`→guest synapse `8008`
(host 8008 is taken by zephyr's own dev synapse). The dashboard is bound to
guest loopback on purpose (non-loopback binds turn on the auth gate + Host
check), so reach it with the ssh tunnel above.

State: the lab VM writes its root disk to
`${LAB_STATE_DIR:-~/.local/state/hermes-e2e}/lab.qcow2`; `/nix/store` is the
host store shared read-only over 9p/virtiofs, so a boot is seconds and "reset"
is just deleting that qcow2. The test VM has no persistent state at all.

## Inside the VM

- `hermes-agent.service` — `hermes gateway` (Matrix adapter, password login as `@hermes:lab.local`)
- `hermes-backend.service` — `hermes dashboard --host 127.0.0.1 --port 9119`
- `matrix-synapse.service` — `:8008`, client API only
- `lab-llm-stub.service` — `127.0.0.1:8000/v1`; `curl 127.0.0.1:8000/_stub/requests` lists every prompt it saw
- `lab-matrix-bootstrap.service` — registers the bot account before the gateway starts
- `HERMES_HOME=/var/lib/hermes/.hermes`; `hermes` is on root's PATH
- `matrix-dm` — stdlib Matrix client (`register`, `dm`) for scripting conversations
  (only `@alice:lab.local` is in `MATRIX_ALLOWED_USERS`; the bot ignores invites from anyone else)
- `stdio-rpc` (cli-surfaces VM) — sends JSONL requests to any stdio JSON-RPC server, `--expect SUBSTR`

## Add a service / scenario

Everything is a NixOS option, so:

1. **Another hermes knob** → set it in `modules/lab.nix`
   (`services.hermes-agent.settings.*`, `.environment.*`, `.mcpServers.<n>`,
   `.extraDependencyGroups`, `.backend.mode = "serve"|"dashboard"`).
2. **Another platform** (e.g. a fake Telegram/Slack API, an MCP server) →
   add a `systemd.services.lab-<name>` stub next to `lab-llm-stub`, point the
   hermes env var at it, and order `hermes-agent` after it.
3. **Another test** → copy `tests/gateway-matrix.nix`, change `testScript`
   (or add `nodes.<other>` for multi-machine; nodes share a VLAN and resolve
   each other by name), and register it under `checks` in `flake.nix`.
4. Real LLM instead of the stub → override `services.hermes-agent.settings.model`
   and pass a key via `environmentFiles` (a runtime path, not a store path).

## Bumping hermes-agent

```bash
git -C ~/main-quests/nous-research/hermes-agent.wt/e2e-lab fetch origin main
git -C ~/main-quests/nous-research/hermes-agent.wt/e2e-lab checkout --detach origin/main
nix flake update hermes-agent
```
To test a PR branch, point `inputs.hermes-agent.url` at another worktree, or
`--override-input hermes-agent git+file:///path/to/worktree`.
