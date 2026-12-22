# maki-llama-swap

A [Maki](https://maki.sh) provider plugin for [llama-swap](https://github.com/mostlygeek/llama-swap).

Maki lists the models your llama-swap instance serves, with what each one can
do: its context window, whether it takes images, and which reasoning efforts it
accepts. `/thinking` then offers the levels the selected model supports, with no
per-model `providers.toml` entries.

## Install

Add the package to `~/.config/maki/init.lua`:

```lua
maki.pack.add({ "https://github.com/geoffsym/maki-llama-swap" })
```

Maki asks you to approve the install and the package's permissions the first
time it starts.

To install by hand, clone the repository into
`~/.local/share/maki/site/pack/<group>/start/maki-llama-swap/`, with any group
name except `core`.

## Configure

The package works without configuration against a llama-swap on
`http://127.0.0.1:8080` that needs no API key. Models appear as
`llama-swap/<model id>`.

| Setting | Default | How to change it |
|---------|---------|------------------|
| Server address | `http://127.0.0.1:8080/v1` | `LLAMA_SWAP_BASE_URL` |
| API key | none | `setup({ api_key_env = ... })` |

### Another server

Set `LLAMA_SWAP_BASE_URL` in the environment or in `~/.config/maki/.env`,
including the `/v1`:

```sh
LLAMA_SWAP_BASE_URL=http://192.168.1.20:8080/v1
```

Maki uses that address as it is. A server on a private or LAN address also
needs to be allowed in `maki.setup`:

```lua
maki.setup({
  net = { allowed_private_hosts = { "192.168.1.20" } },
})
```

### API key

If your llama-swap requires a key, load the package with a custom entry point
and name the environment variable that holds the key:

```lua
maki.pack.add({
  { src = "https://github.com/geoffsym/maki-llama-swap", data = { module = "llama_swap" } },
}, {
  load = function(package)
    require(package.spec.data.module).setup({ api_key_env = "LLAMA_SWAP_API_KEY" })
  end,
})
```

`maki auth login llama-swap` can then save the key.

### `setup` options

| Option | Default | Notes |
|--------|---------|-------|
| `base_url` | `http://127.0.0.1:8080` | `/v1` is added when missing. The host has to be loopback, because that is all the package's `net_hosts` covers. Use `LLAMA_SWAP_BASE_URL` for any other server. |
| `display_name` | `llama-swap` | |
| `api_key_env` | unset | |

## How it works

The plugin registers an OpenAI-compatible provider whose model list comes from
llama-swap's `/v1/models`:

| llama-swap field | Maki model field |
|------------------|------------------|
| `id` | `id` |
| `context_length` | `context_window` |
| `architecture.input_modalities` includes `image` | `supports_vision` |
| `reasoning` is an object | `supports_thinking` |
| `reasoning.supported_efforts` | `effort.supported` |

A model whose `reasoning` object lists no efforts is asked for `high`. A
reasoning model gets `send_off`, so `/thinking off` sends `none` to it.

## Tests

The spec needs a Lua interpreter and nothing else:

```sh
lua -e 'package.path = "lua/?.lua;" .. package.path' tests/spec.lua
```

## License

MIT
