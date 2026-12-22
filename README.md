# maki-llama-swap

A [Maki](https://maki.sh) provider plugin for [llama-swap](https://github.com/mostlygeek/llama-swap).

It queries llama-swap's `/v1/models` endpoint automatically so Maki picks up each model's context window, vision support, and supported reasoning effort levels. `/thinking` works out of the box without maintaining per-model `providers.toml` entries.

## Installation

Add the plugin to `~/.config/maki/init.lua`:

```lua
maki.pack.add({ "https://github.com/geoffsym/maki-llama-swap" })
```

Maki will prompt you to approve the install and permissions on next startup.

For manual installation, clone this repository into `~/.local/share/maki/site/pack/<group>/start/maki-llama-swap/` (use any group name except `core`).

## Setup

Models appear in Maki as `llama-swap/<model-id>`. How you configure the plugin depends on where llama-swap runs.

### Local server (same machine)

By default, the plugin connects to `http://127.0.0.1:8080/v1` with no API key.

Because Maki blocks third-party plugins from reaching loopback and private IPs by default, allow `127.0.0.1` in `~/.config/maki/init.lua`:

```lua
maki.setup({
  net = {
    allowed_private_hosts = { "127.0.0.1" },
  },
})
```

If llama-swap runs on a different local port or requires an API key, run `maki auth login llama-swap` (or select `llama-swap` from `maki auth login`) in your terminal to save your local address and key:

```text
llama-swap server address [http://127.0.0.1:8080/v1]: http://127.0.0.1:9000
API key (Enter for none):
```

### Remote or LAN server (another machine)

Set `LLAMA_SWAP_BASE_URL` in `~/.config/maki/.env` or your shell environment (include `/v1`):

```sh
LLAMA_SWAP_BASE_URL=http://192.168.1.20:8080/v1
```

You can also set `base_url` under `[llama-swap]` in `~/.config/maki/providers.toml`.

If that server requires an API key, run `maki auth login llama-swap` in your terminal, press **Enter** at the address prompt to keep your configured URL, and enter your key.

> **Why can't I type a remote URL into `maki auth login`?**
> For security, Maki prevents third-party plugins from redirecting API keys to arbitrary hosts outside their `plugin.toml` allowlist (`127.0.0.1` and `localhost`). Setting `LLAMA_SWAP_BASE_URL` or `providers.toml` tells Maki that you chose the server yourself, so Maki connects to it directly (including LAN and private hosts) without requiring `allowed_private_hosts`.

### Managing saved credentials

Credentials saved through `maki auth login llama-swap` are stored in Maki's standard auth directory (`~/.local/state/maki/auth/plugins/llama-swap.json`). Run `maki auth logout llama-swap` to clear them. *(Note: plugin login hooks run via the CLI `maki auth login` command rather than the in-TUI `/login` picker.)*

## Customizing `setup()`

The plugin calls `setup()` automatically with defaults. To customize the display name or default local URL, pass a custom loader in `init.lua`:

```lua
maki.pack.add({
  {
    src = "https://github.com/geoffsym/maki-llama-swap",
    data = { module = "llama_swap" },
  },
}, {
  load = function(package)
    require(package.spec.data.module).setup({
      display_name = "Local Models",
      base_url = "http://127.0.0.1:9000",
    })
  end,
})
```

| Option | Default | Notes |
| --- | --- | --- |
| `display_name` | `"llama-swap"` | Label shown in Maki's model picker. |
| `base_url` | `"http://127.0.0.1:8080"` | `/v1` is appended automatically. Loopback only; use `LLAMA_SWAP_BASE_URL` for remote hosts. |

## How model discovery works

The plugin registers an OpenAI-compatible provider and maps each entry from `/v1/models` to Maki's model schema:

| llama-swap `/v1/models` field | Maki model field |
| --- | --- |
| `id` | `id` |
| `context_length` | `context_window` |
| `architecture.input_modalities` contains `"image"` | `supports_vision = true` |
| `reasoning` is an object | `supports_thinking = true` |
| `reasoning.supported_efforts` | `effort.supported` |

- Reasoning models without a `supported_efforts` list default to `{ "high" }`.
- All reasoning models set `send_off = true`, so `/thinking off` explicitly sends `reasoning_effort = "none"`.
- Non-reasoning models do not receive thinking parameters.

## Tests

Run the test suite with any Lua interpreter:

```sh
lua -e 'package.path = "lua/?.lua;" .. package.path' tests/spec.lua
```

## License

MIT
