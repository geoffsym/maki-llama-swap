# maki-llama-swap

A [Maki](https://github.com/geoffsym/maki) provider plugin for
[llama-swap](https://github.com/mostlygeek/llama-swap).

Registers an OpenAI-compatible provider that discovers model capabilities
from llama-swap's `/v1/models` endpoint: `context_length`, vision modalities,
and per-model `reasoning.supported_efforts`. Thinking levels pass through
cleanly without per-model `providers.toml` entries.

## Installation

Add to your `~/.config/maki/init.lua`:

```lua
maki.pack.add({
  "https://github.com/geoffsym/maki-llama-swap",
})
```

Or clone into your Neovim-style package directory:

```text
<maki-data>/site/pack/core/start/maki-llama-swap/
```

## Configuration

The plugin registers with sensible defaults for a local llama-swap instance:

- **slug**: `llama-swap`
- **base_url**: `http://127.0.0.1:8080/v1` (the `/v1` suffix is added automatically)
- **api_key_env**: unset (llama-swap does not require an API key by default)

### Overriding base_url

Set the `LLAMA_SWAP_BASE_URL` environment variable or add a `providers.toml`
entry. The `/v1` suffix is normalized automatically — provide it with or
without:

```bash
# .bashrc / .zshrc
export LLAMA_SWAP_BASE_URL="https://deep-thought.local.geoff.app"
```

### API key authentication

If your llama-swap instance requires an API key, set `api_key_env` when
calling `setup()` manually:

```lua
-- Install with load = false, then configure manually:
maki.pack.add({
  {
    src = "https://github.com/geoffsym/maki-llama-swap",
    data = { module = "llama_swap" },
  },
}, {
  load = function(package)
    require(package.spec.data.module).setup({
      base_url = "http://localhost:8080",
      api_key_env = "LLAMA_SWAP_API_KEY",
    })
  end,
})
```

Or set the environment variable:

```bash
export LLAMA_SWAP_API_KEY="your-api-key"
```

### Network hosts

The package's `plugin.toml` grants `net` access to common local and LAN hosts:
`127.0.0.1`, `localhost`, `192.168.*`, `10.*`, `172.16.*`, `*.local`.

If your llama-swap instance runs on a different host, you may need to adjust
`net_hosts` in your own `~/.config/maki/plugin.toml` or use a fork of this
package.

## How it works

The `list_models` hook fetches `/v1/models` and maps each entry to Maki's
model row format:

| llama-swap field | Maki field |
|------------------|------------|
| `id` | `id` |
| `context_length` | `context_window` |
| `architecture.input_modalities` contains `"image"` | `supports_vision = true` |
| `reasoning` is a table | `supports_thinking = true` |
| `reasoning.supported_efforts` | `effort.supported` |

Models with reasoning support get per-model `effort` configuration, overriding
the provider-level `prefer-high` dialect. This ensures thinking levels map
correctly to each model's accepted values.

## License

MIT
