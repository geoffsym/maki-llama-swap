# maki-llama-swap

A [Maki](https://maki.sh) provider plugin for [llama-swap](https://github.com/mostlygeek/llama-swap).

It queries llama-swap's `/v1/models` endpoint automatically so Maki picks up each chat model's context window, vision support, and supported reasoning effort levels—with no artificial output token cap. `/thinking` works out of the box without maintaining per-model `providers.toml` entries.

## Requirements

- [Maki](https://maki.sh) `>= 0.7.0`
- A running [llama-swap](https://github.com/mostlygeek/llama-swap) instance

## Installation

Add the plugin to `~/.config/maki/init.lua`:

```lua
maki.pack.add({ "https://github.com/geoffsym/maki-llama-swap" })
```

To pin a specific release tag, pass a spec table with `version`:

```lua
maki.pack.add({
  {
    src = "https://github.com/geoffsym/maki-llama-swap",
    version = "v0.1.0",
  },
})
```

Maki will prompt you to approve the install and permissions on next startup.

For manual installation, clone this repository into `~/.local/share/maki/site/pack/<group>/start/maki-llama-swap/` (use any group name except `core`).

## Setup

Models appear in Maki as `llama-swap/<model-id>`.

### Recommended: set `LLAMA_SWAP_BASE_URL` (local, LAN, or remote)

Set `LLAMA_SWAP_BASE_URL` in `~/.config/maki/.env` or your shell environment (include `/v1`):

```sh
# Local server
LLAMA_SWAP_BASE_URL=http://127.0.0.1:8080/v1

# Or a LAN / remote server
LLAMA_SWAP_BASE_URL=http://192.168.1.20:8080/v1
```

You can also set `base_url` under `[llama-swap]` in `~/.config/maki/providers.toml`.

Because setting `LLAMA_SWAP_BASE_URL` or `providers.toml` tells Maki that you chose the origin yourself, Maki trusts that single endpoint directly—you do **not** need to widen `net.allowed_private_hosts` for all other plugins.

### Alternative: zero-env local default

Without `LLAMA_SWAP_BASE_URL` or `providers.toml`, the plugin defaults to `http://127.0.0.1:8080/v1` with no API key.

Because Maki blocks third-party plugin-supplied origins from reaching loopback and private IPs by default, allow your llama-swap host and port in `~/.config/maki/init.lua`:

```lua
maki.setup({
  net = {
    -- Pin the port so other plugins cannot reach arbitrary local services.
    -- Include "::1:8080" as well if you connect via "localhost" on IPv6-first systems.
    allowed_private_hosts = { "127.0.0.1:8080" },
  },
})
```

### Saving an API key (or local loopback port)

If your server requires an API key—or runs on a different loopback port without `.env`—run `maki auth login llama-swap` in your terminal:

```text
llama-swap server address [http://127.0.0.1:8080/v1]:
API key (Enter for none): ********
```

- Press **Enter** at either prompt to keep your current/saved value.
- Type **`-`** at either prompt to clear a previously saved loopback address or API key individually.
- Note: a loopback address saved via `maki auth login` overrides `LLAMA_SWAP_BASE_URL` and `providers.toml` until cleared with `-` (or `maki auth logout llama-swap`).

> **Why can't I type a remote URL into `maki auth login`?**
> For security, Maki prevents third-party plugins from redirecting API keys to hosts outside their `plugin.toml` allowlist (`127.0.0.1`, `localhost`, and `::1`). Set `LLAMA_SWAP_BASE_URL` or `providers.toml` for LAN/remote hosts, then press **Enter** at the address prompt in `maki auth login` to save your API key.

### Managing saved credentials

Credentials saved through `maki auth login llama-swap` are stored in `~/.local/state/maki/auth/plugins/llama-swap.json`. Run `maki auth logout llama-swap` to clear all saved credentials (note that `maki auth logout` also removes any `[llama-swap]` section from `providers.toml`; use `-` in `maki auth login llama-swap` to clear only saved plugin credentials). *(Plugin login hooks run via the CLI `maki auth login` command rather than the in-TUI `/login` picker.)*

## Customizing `setup()`

The plugin calls `setup()` automatically with defaults. For packages managed by `maki.pack.add`, you can customize the display name (or default loopback URL) via a `load` callback in `init.lua`:

```lua
maki.pack.add({ "https://github.com/geoffsym/maki-llama-swap" }, {
  load = function()
    require("llama_swap").setup({
      display_name = "Local Models",
    })
  end,
})
```

| Option | Default | Notes |
| --- | --- | --- |
| `display_name` | `"llama-swap"` | Label shown in Maki's model picker. |
| `base_url` | `"http://127.0.0.1:8080"` | `/v1` is appended automatically. Loopback only (`127.0.0.1`, `localhost`, `[::1]`); prefer `LLAMA_SWAP_BASE_URL` in `~/.config/maki/.env`. |

## How model discovery works

The plugin registers an OpenAI-compatible provider with `max_output_tokens = false` (so long reasoning + tool-call turns aren't truncated at 16k tokens), filters out non-chat models (`embeddings`, `reranker`, and non-text modalities), and maps each `/v1/models` entry to Maki's model schema:

| llama-swap `/v1/models` field | Maki model field |
| --- | --- |
| `id` | `id` |
| `context_length` (or `context_window`) | `context_window` |
| `architecture.input_modalities` contains `"image"` (or `capabilities.vision`) | `supports_vision` (`nil` when omitted) |
| `reasoning` is an object | `supports_thinking = true` |
| `reasoning.supported_efforts` | `effort.supported` (filtered to Maki's known effort levels) |
| `reasoning.mandatory ~= true` | `effort.send_off` |

- Reasoning models without recognized `supported_efforts` default to `{ "high" }`.
- Toggleable reasoning models (`mandatory ~= true`) set `send_off = true` so `/thinking off` sends `reasoning_effort = "none"`, while mandatory reasoning models (`mandatory == true`) omit `reasoning_effort` when off.
- Virtual `llama-swap` entries (`selector` and `profile` pins) leave `supports_vision` and `supports_thinking` unset rather than forcing `false`.
- Non-reasoning concrete models set `supports_thinking = false` and do not receive thinking parameters.

## Troubleshooting

- **Loopback / private host blocked:** Either set `LLAMA_SWAP_BASE_URL` (recommended, no global allowlist needed) or add your host and port to `net.allowed_private_hosts` in `~/.config/maki/init.lua`.
- **404 on model discovery:** Make sure `LLAMA_SWAP_BASE_URL` (or `providers.toml`'s `base_url`) ends with `/v1` (e.g., `http://127.0.0.1:8080/v1`). Verify with `curl -s "$LLAMA_SWAP_BASE_URL/models"`.
- **Saved credentials or updated models not showing up:** Start a new Maki session after `maki auth login llama-swap`, or run `/reload` after changing `init.lua`.
- **Remote address still overridden by loopback:** If you previously saved a loopback address via `maki auth login llama-swap`, run it again and type `-` at the address prompt to clear the saved override.

## Tests

Run the test suite with any Lua interpreter:

```sh
lua -e 'package.path = "lua/?.lua;" .. package.path' tests/spec.lua
```

## License

MIT
