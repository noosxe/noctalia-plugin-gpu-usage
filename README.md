# noctalia-plugin-gpu-usage

Development tree for **`noosxe/gpu-usage`**, a [Noctalia](https://noctalia.dev) v5
bar widget plugin that shows GPU VRAM usage and a hover tooltip of per-process VRAM.

- **Design:** [`docs/DESIGN.md`](docs/DESIGN.md) — the full spec every behavior is decided against.
- **Plugin:** [`gpu-usage/`](gpu-usage/) — the shippable plugin (`plugin.toml`, `service.luau`, `widget.luau`, `translations/`).

## Layout

```
.
├── flake.nix            # dev shell + formatter
├── .luaurc              # Luau config (nonstrict, loads noctalia.d.luau)
├── noctalia.d.luau      # vendored Noctalia API type defs (gitignored)
├── stylua.toml
├── docs/DESIGN.md
└── gpu-usage/           # ← the plugin (id noosxe/gpu-usage; name matches id segment)
    ├── plugin.toml
    ├── service.luau     # collector: polls nvidia-smi → noctalia.state
    ├── widget.luau      # bar label + hover tooltip
    ├── translations/en.json
    └── README.md
```

## Dev shell

```sh
nix develop                # luau, luau-lsp, stylua, taplo, jq
```

Checks (run from the repo root, inside the shell):

```sh
luau-lsp analyze --platform standard --definitions @noctalia=noctalia.d.luau gpu-usage
stylua --check gpu-usage          # formatting check (or: nix fmt gpu-usage)
taplo check gpu-usage/plugin.toml # TOML validation
jq . gpu-usage/translations/en.json >/dev/null   # JSON validation
```

## Develop against a running Noctalia

```sh
# one-time (path source points at THIS repo root; the plugin lives in gpu-usage/)
noctalia msg plugins source add dev path "$PWD"
noctalia msg plugins enable noosxe/gpu-usage

# the service runs on enable — drive it from the shell, no bar placement needed:
noctalia msg plugin noosxe/gpu-usage:collector all refresh
tail -f ~/.cache/noctalia/noctalia.log | grep gpu-usage
```

`.luau` edits hot-reload. Placing the widget on a bar needs a config edit (see
`gpu-usage/README.md`).
