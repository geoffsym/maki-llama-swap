# maki-llama-swap

A [Maki](https://maki.sh) provider plugin for [llama-swap](https://github.com/mostlygeek/llama-swap).

Maki lists the models your llama-swap serves, with what each one can do: its
context window, whether it takes images, and which reasoning efforts it
accepts. `/thinking` then offers the levels the selected model supports.

## Install

Add the package to `~/.config/maki/init.lua`:

```lua
maki.pack.add({ "https://github.com/geoffsym/maki-llama-swap" })
```

Maki asks you to approve the install and the package's permissions the next
time it starts.

To install by hand, clone the repository into
`~/.local/share/maki/site/pack/<group>/start/maki-llama-swap/`, with any group
name except `core`.

## Log in

A llama-swap on `http://127.0.0.1:8080` that needs no API key works with no
further setup, and its models appear as `llama-swap/<model id>`.

For any other server or for a key, log in the way you would for any provider:

- In Maki, run `/login` and choose llama-swap.
- In a terminal, run `maki auth login llama-swap`.

The prompt asks for two things:

```text
llama-swap server address [http://127.0.0.1:8080/v1]:
API key (Enter for none):
```

- **Server address:** press Enter to keep the address shown in brackets. A new
  address may only be loopback, such as `127.0.0.1:9000` or `localhost:8080`.
- **API key:** press Enter when your llama-swap needs none, or to keep a key you
  saved before.

Maki saves both where it keeps every provider's credentials. `maki auth logout
llama-swap` removes them.

### A server on another machine

Maki only lets a plugin send a key to an address the package itself names, so
an address on your network cannot be entered at the prompt. State it yourself
instead, in `~/.config/maki/.env` or your shell, with the `/v1`:

```sh
LLAMA_SWAP_BASE_URL=http://192.168.1.20:8080/v1
```

Then run `/login` once more if that server needs a key, and press Enter at the
address prompt. A private or LAN address also has to be allowed in
`~/.config/maki/init.lua`:

```lua
maki.setup({
  net = { allowed_private_hosts = { "192.168.1.20" } },
})
```

### No models listed

If llama-swap listens on `127.0.0.1` or another private address and Maki shows
no models for it, Maki prints a warning that names the address to allow. Add it
to `net.allowed_private_hosts` as above and reload.

## Options for `setup`

The entry file calls `setup()` with no options. To change them, load the
package with your own entry point:

```lua
maki.pack.add({
  { src = "https://github.com/geoffsym/maki-llama-swap", data = { module = "llama_swap" } },
}, {
  load = function(package)
    require(package.spec.data.module).setup({ display_name = "Lab" })
  end,
})
```

| Option | Default | Notes |
|--------|---------|-------|
| `display_name` | `llama-swap` | Shown in the model picker. |
| `base_url` | `http://127.0.0.1:8080` | `/v1` is added when missing. Loopback only, see above. |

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
