# Workshop Development Cheatsheet

## What is Workshop?

Workshop manages **ephemeral container-based development environments** using LXD. Environments are defined via YAML files that compose **SDKs** (independent, connectable units of functionality) distributed through the **SDK Store**.

---

## Project Structure

```
.workshop/
├── dev.yaml          # Workshop definition
└── <name>/           # In-project SDK
    ├── sdk.yaml
    └── hooks/
        ├── setup-base
        ├── setup-project
        ├── save-state
        ├── restore-state
        ├── check-health
        └── ...
```

---

## Workshop Definition (`workshop.yaml` / `.workshop/<name>.yaml`)

```yaml
name: my-workshop
base: ubuntu@24.04                              # ubuntu@{20.04,22.04,24.04,26.04}
sdks:
  - name: go
    channel: 1.26/stable                        # <track>/<risk>/<branch>, default latest/stable
    plugs:
      cache:
        interface: mount
        workshop-target: /home/workshop/.cache
    slots:
      my-slot:
        interface: tunnel
        endpoint: 8080
  - name: project-tools                         # In-project: prefix with project-
  - name: system                                # System SDK (always present)
    plugs:
      sphinx-build:
        interface: tunnel
        endpoint: 8000
connections:                                    # Optional: manual plug↔slot links
  - plug: jupyter:venv
    slot: uv:venv
actions:                                        # Shell scripts run via `workshop run <name>`
  lint: |
    golangci-lint run
  tests: go test "$@"
```

### SDK naming prefixes
| Prefix | Source |
|--------|--------|
| (none) | SDK Store |
| `try-` | Local try area (`sdkcraft try`) |
| `project-` | `.workshop/<name>/sdk.yaml` |
| `system` | Built-in system SDK |

### Interfaces
| Interface | Use case | Key attributes |
|-----------|----------|----------------|
| `mount` | Persistent data, caches, shared dirs | `workshop-target` (plug), `workshop-source` (slot), `mode`, `uid`, `gid`, `read-only` |
| `tunnel` | Network services, ports | `endpoint` (`<host>:<port>/<protocol>`, Unix socket, abstract socket) |
| `gpu` | GPU acceleration | No attributes |
| `desktop` | Desktop access | No attributes |
| `camera` | Camera access | No attributes |
| `ssh-agent` | SSH auth forwarding | No attributes |

---

## SDK Definition (`sdkcraft.yaml` for Store, `sdk.yaml` for in-project/sketch)

```yaml
name: go
build-base: ubuntu@24.04                 # Required by sdkcraft if no `base`
base: ubuntu@24.04                       # Matches workshop base; omit for universal SDKs
title: Go SDK
summary: The Go programming language      # ≤79 chars
description: |                            # ≤100 words
  Long description.
version: "1.25.1"                         # Quoted to avoid type coercion
license: LGPL-2.1
platforms:                                # Build targets
  amd64:
    build-on: [amd64]
    build-for: [amd64]
  arm64:
    build-on: [amd64]
    build-for: [arm64]
plugs:
  mod-cache:
    interface: mount
    workshop-target: /home/workshop/go/pkg/mod
slots:
  venv:
    interface: mount
    workshop-source: /home/workshop/uv-venv
parts:
  go:
    plugin: dump
    source: https://go.dev/dl/go$CRAFT_PROJECT_VERSION.linux-$CRAFT_ARCH_BUILD_FOR.tar.gz
    source-type: tar
```

> **Note:** In-project SDKs (`sdk.yaml`) don't support `build-base`, `platforms`, or `parts`.

### Parts (craft-parts mechanism, shared with Snapcraft/Charmcraft)
- Organize by functional boundary: runtime, config, data assets, tools
- Use `plugin: dump` for pre-built binaries, `plugin: rust` for Rust, etc.
- Build-time variables: `$CRAFT_PROJECT_VERSION`, `$CRAFT_ARCH_BUILD_FOR`
- Refer to [craft-parts docs](https://canonical-craft-parts.readthedocs-hosted.com/latest/explanation/) for full details

---

## SDK Hooks

Hooks are shell scripts in `hooks/` next to the definition file. Linted with ShellCheck.

| Hook | Timing | Runs as | Purpose |
|------|--------|---------|---------|
| `setup-base` | Once at install (launch/refresh) | root | System packages, global env, one-time setup, snapshot-friendly |
| `setup-project` | After interfaces connected | `workshop` user | Project-specific config, GPU detection, dynamic setup |
| `save-state` | Before refresh | `workshop` user | Preserve SDK state |
| `restore-state` | After refresh (on success) | `workshop` user | Restore saved state |
| `check-health` | Post-launch/refresh | `workshop` user | Report health via `workshopctl set-health` |

### Health reporting
```sh
if ! output=$(ollama list 2>&1); then
  workshopctl set-health error "$output"
  exit
fi
workshopctl set-health okay
```

### Health states
| State | Meaning |
|-------|---------|
| `okay` | Ready |
| `waiting` | Pending (retried 1/s, max 10 attempts or 5s timeout → error) |
| `error` | Failed |

### Env var guidelines
- System-wide: `/etc/profile.d/<sdk>.sh`
- User-specific: `~/.profile`
- Avoid `~/.bashrc` / `~/.bash_profile` (workshop supports multiple shells)

```sh
# setup-base: system-wide
cat <<EOF >> /etc/profile.d/uv.sh
PATH="$SDK/bin:\$PATH"
EOF

# setup-project: user-specific
cat <<EOF >> ~/.profile
export UV_LINK_MODE=copy
EOF
```

### Hook lifecycle
```
workshop launch / refresh
  → setup-base (root, once)
  → connect interfaces
  → setup-project (workshop user)
  → check-health (repeated)
```

---

## CLI Quick Reference

### Workshop commands
| Command | Purpose |
|---------|---------|
| `workshop launch` | Create and start a new workshop |
| `workshop stop` | Stop a running workshop |
| `workshop start` | Start a stopped workshop |
| `workshop refresh` | Update SDKs + re-run hooks |
| `workshop remove` | Remove a workshop |
| `workshop exec` | Run a command inside the workshop |
| `workshop shell` | Open an interactive shell |
| `workshop run <name>` | Run a named action |
| `workshop info` | Show workshop details + health |
| `workshop list` | List all workshops |
| `workshop changes` | Show task/change log |
| `workshop tasks` | Show running/completed tasks |
| `workshop connect` | Manually connect plug↔slot |
| `workshop disconnect` | Disconnect plug↔slot |
| `workshop connections` | List connections |
| `workshop remount` | Reconfigure mount sources |
| `workshop export` | Export workshop snapshot |
| `workshop restore` | Restore from snapshot |
| `workshop sketch-sdk` | Create/edit the sketch SDK |
| `workshop sketches` | List sketch SDK contents |
| `workshop warnings` | Show warnings |

### SDK commands
| Command | Purpose |
|---------|---------|
| `sdkcraft init` | Init a new SDK project |
| `sdkcraft pack` | Build & pack the SDK |
| `sdkcraft try` | Test SDK locally (creates `try-<name>`) |
| `sdkcraft test` | Run Spread tests for the SDK |
| `sdkcraft pull` | Update parts source |
| `sdkcraft stage` | Stage a part |
| `sdkcraft clean` | Clean build artifacts |
| `sdkcraft login` | Authenticate with SDK Store |
| `sdkcraft register <name>` | Register SDK name in Store |
| `sdkcraft upload` | Upload packed SDK to Store |
| `sdkcraft release` | Release to a channel |
| `sdkcraft create-track` | Create a new track |
| `sdkcraft whoami` | Show current user |
| `sdkcraft version` | Show version |
| `sdk find <query>` | Search SDK Store |
| `sdk info <name>` | Show SDK details |
| `sdk list` | List installed SDKs |

---

## Development Workflow

### 1. Fast iteration (sketch SDK)
```bash
workshop sketch-sdk dev    # Opens editor for inline hooks
workshop run dev --lint     # Test changes
```

### 2. In-project SDK
```
.workshop/my-tools/
├── sdk.yaml
└── hooks/
    └── setup-base
```

Reference as `project-my-tools` in `sdks:` list.

### 3. Published SDK
```bash
sdkcraft init
# edit sdkcraft.yaml, hooks/, parts/, tests/
sdkcraft pack
sdkcraft try                   # Test locally
sdkcraft login                 # Auth to Store
sdkcraft register my-sdk
sdkcraft upload my-sdk_0.1.sdk
sdkcraft release my-sdk 0.1/stable
```

---

## Design Best Practices

### Parts vs Hooks
| Ship via parts when... | Use hooks when... |
|------------------------|-------------------|
| Pin specific versions | Installing Debian packages (apt) |
| Custom builds / special flags | Dynamic config per project |
| Tools not in pkg manager | Things that need to stay current |

### setup-base vs setup-project
| setup-base | setup-project |
|------------|---------------|
| System packages, global env | Project-specific init |
| One-time, snapshot-friendly | Depends on connected interfaces |
| Runs once at install | Runs per project context |

### SDK-to-SDK collaboration
- Expose resources via **slots** (mount/tunnel interfaces)
- Consume resources via **plugs** (mount/tunnel interfaces)
- Wire together in workshop `connections:` list
- SDK works independently even when connection not available (fallback via host dir)

### Naming & style
- Workshop names: lowercase, digits, hyphens
- SDK error messages: lowercase, no trailing punctuation
- Env vars: prefix with SDK name, use `/etc/profile.d/` or `~/.profile`
- Health checks: test actual features, provide specific error messages

---

## Key File Locations

| File | Purpose |
|------|---------|
| `.workshop/<name>.yaml` | Workshop definition |
| `.workshop/<name>/sdk.yaml` | In-project SDK definition |
| `.workshop/<name>/hooks/*` | In-project SDK hooks |
| `sdkcraft.yaml` / `.sdkcraft.yaml` | SDK definition (for Store publishing) |
| `hooks/*` | SDK hooks alongside sdkcraft.yaml |
| `$XDG_DATA_HOME/workshop/sdk.yaml` | Sketch SDK definition |
| `$XDG_DATA_HOME/workshop/hooks/*` | Sketch SDK hooks |