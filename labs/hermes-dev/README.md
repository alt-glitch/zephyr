# hermes-dev

hermes-agent's dev stack as a [process-compose-flake](https://github.com/Platonic-Systems/process-compose-flake)
module: a fake OpenAI-compatible LLM (`../hermes-e2e/stubs/openai_stub.py`) and
the gateway from the current worktree's source, restarted on `.py/.yaml/.toml`
edits by watchexec. Prototype of an upstream `nix run .#dev` in hermes-agent's
own flake (it already uses flake-parts, so the module ports as-is).

Normally driven through worktrunk (`home/devstack.nix`):

```sh
wt new sid/my-fix         # worktree from origin/main, devShell warmed
wt dev                    # this stack, detached, port = {{ branch | hash_port }}, published on the tailnet
wt list                   # URL column
wt dev-down               # or: wt remove (its pre-remove hook stops the stack)
```

By hand, from a worktree whose devShell is loaded (direnv):

```sh
HERMES_DEV_PORT=16613 nix run ~/zephyr/labs/hermes-dev           # TUI
HERMES_DEV_PORT=16613 nix run ~/zephyr/labs/hermes-dev -- -D     # detached
S=~/.local/state/hermes-dev/<worktree-dir>
curl -H "Authorization: Bearer $(<$S/api.key)" http://127.0.0.1:16613/v1/models
process-compose -U -u $S/pc.sock process list      # / process logs gateway / down
```

| | |
|---|---|
| Code | the worktree's own devShell (uv2nix editable venv): `hermes` on PATH is that checkout |
| State | `~/.local/state/hermes-dev/<worktree-dir>/`: `home/` (HERMES_HOME), `runtime/`, `api.key`, `pc.sock`, `pc.log` |
| Ports | `$HERMES_DEV_PORT` = gateway `api_server` (bearer key), `+1` = fake LLM |
| Reload | watchexec restarts the gateway; `tests/ web/ ui-tui/ apps/ website/` are ignored |
| Env | inherited from the caller (minus `HERMES_SESSION_*`/`INVOCATION_ID`), so export overrides before `wt dev` |

Against a local portal stack (`wt dev` in a hermes-portal worktree first):

```sh
eval "$(cd <portal-worktree> && direnv exec . apps/nous-account-service/scripts/live-local.sh env)"
HERMES_PORTAL_BASE_URL=http://127.0.0.1:$APP_PORT TOOL_GATEWAY_DOMAIN=localhost:$TG_PORT TOOL_GATEWAY_SCHEME=http wt dev
```

The only handwritten part is `cli.preHook` in `flake.nix` (state dir, key,
ports, seed config). Hermetic counterpart: `../hermes-e2e` (NixOS VM checks),
runnable against any worktree:
`nix build ~/zephyr/labs/hermes-e2e#checks.x86_64-linux.gateway-matrix --override-input hermes-agent git+file://<worktree>`.
