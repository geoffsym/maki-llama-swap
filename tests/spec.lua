-- Runs under any Lua 5.1 interpreter or Luau, with no Maki running:
--
--   lua -e 'package.path = "lua/?.lua;" .. package.path' tests/spec.lua
--
-- The harness mirrors `maki.test_helpers` (`case`, `eq`, `report`), so the file
-- also runs inside Maki's own harness once that module is in reach.

local failures = {}

local function deep_eq(actual, expected)
  if actual == expected then
    return true
  end
  if type(actual) ~= "table" or type(expected) ~= "table" then
    return false
  end
  for key, value in pairs(expected) do
    if not deep_eq(actual[key], value) then
      return false
    end
  end
  for key in pairs(actual) do
    if expected[key] == nil and not (actual[key] == nil) then
      return false
    end
  end
  return true
end

local function eq(actual, expected, message)
  if not deep_eq(actual, expected) then
    error(
      (message or "")
        .. "\nexpected: "
        .. vim.inspect(expected)
        .. "\n  actual: "
        .. vim.inspect(actual)
    )
  end
end

local function case(name, fn)
  local ok, err = pcall(fn)
  if not ok then
    table.insert(failures, name .. ": " .. tostring(err))
  end
end

local function report()
  if #failures > 0 then
    error(#failures .. " case(s) failed:\n\n" .. table.concat(failures, "\n\n"))
  end
  print("all cases passed")
end

-- Stand-in for the inspector Maki provides.
vim = vim or { inspect = function(value)
  local parts = {}
  for key, item in pairs(type(value) == "table" and value or {}) do
    table.insert(parts, tostring(key) .. "=" .. tostring(item))
  end
  return type(value) .. "{" .. table.concat(parts, ", ") .. "}"
end }

local llama_swap = require("llama_swap")

local normalize_base_url = llama_swap.normalize_base_url
local parse_model_row = llama_swap.parse_model_row

case("base_url gains the version when given a bare host", function()
  eq(normalize_base_url("http://localhost:8080"), "http://localhost:8080/v1")
  eq(normalize_base_url("https://llama.example.com/"), "https://llama.example.com/v1")
end)

case("base_url keeps a version already present", function()
  eq(normalize_base_url("http://localhost:8080/v1"), "http://localhost:8080/v1")
  eq(normalize_base_url("http://localhost:8080/v1/"), "http://localhost:8080/v1")
end)

case("base_url falls back to the local default", function()
  eq(normalize_base_url(nil), "http://127.0.0.1:8080/v1")
  eq(normalize_base_url(""), "http://127.0.0.1:8080/v1")
end)

case("a plain model without architecture leaves vision unset and disables thinking", function()
  eq(parse_model_row({ id = "qwen", context_length = 32768 }), {
    id = "qwen",
    context_window = 32768,
    supports_thinking = false,
  })
end)

case("a model reports vision from input_modalities or capabilities, and leaves it unset otherwise", function()
  local base = { id = "bare", context_length = 8192 }
  eq(parse_model_row({ id = "vision", context_length = 8192, architecture = { input_modalities = { "text", "image" } } }).supports_vision, true)
  eq(parse_model_row({ id = "text", context_length = 8192, architecture = { input_modalities = { "text" } } }).supports_vision, false)
  eq(parse_model_row({ id = "cap-vis", capabilities = { vision = true } }).supports_vision, true)
  eq(parse_model_row({ id = "none", architecture = "not a table" }).supports_vision, nil)
  eq(parse_model_row(base).supports_vision, nil)
end)

case("a reasoning model sends known efforts and omits send_off when mandatory", function()
  local row = parse_model_row({ id = "reasoner", reasoning = { mandatory = false, supported_efforts = { "low", "medium", "high", "none" } } })
  eq(row.supports_thinking, true)
  eq(row.effort, { supported = { "low", "medium", "high" }, send_off = true })

  local mandatory = parse_model_row({ id = "r1", reasoning = { mandatory = true, supported_efforts = { "low", "high" } } })
  eq(mandatory.effort, { supported = { "low", "high" }, send_off = false })
end)

case("a binary reasoner is asked for high, respecting mandatory", function()
  local mandatory = parse_model_row({ id = "binary-on", reasoning = { mandatory = true } })
  eq(mandatory.effort, { supported = { "high" }, send_off = false })

  for _, reasoning in ipairs({ { mandatory = false }, { supported_efforts = {} }, { supported_efforts = { "none" } } }) do
    local row = parse_model_row({ id = "binary", reasoning = reasoning })
    eq(row.effort, { supported = { "high" }, send_off = true })
  end
end)

case("a model without a reasoning block is not a thinker", function()
  eq(parse_model_row({ id = "plain", reasoning = true }).supports_thinking, false)
  eq(parse_model_row({ id = "plain", reasoning = true }).effort, nil)
end)


-- The rest run against stand-ins for the parts of Maki the hooks call, since
-- registration and the credential store only exist inside a running Maki.
local function fake_maki(store, opts)
  local fake = { store = store }
  maki = {
    provider = {
      register = function(spec)
        fake.registered = spec
      end,
      http_error = function(res)
        return "http " .. res.status .. ": " .. res.body
      end,
      auth = {
        get = function(slug)
          eq(slug, "llama-swap")
          return store[slug]
        end,
        set = function(slug, record)
          eq(slug, "llama-swap")
          store[slug] = record
          return true, nil
        end,
        clear = function(slug)
          eq(slug, "llama-swap")
          store[slug] = nil
          return true, nil
        end,
      },
    },
  }
  llama_swap.setup(opts)
  return fake.registered
end

-- A login terminal with scripted answers, which records what it printed.
local function terminal(answers, base_url)
  local out = { prints = {}, asked = 0 }
  out.ctx = {
    base_url = base_url,
    print = function(text)
      table.insert(out.prints, text)
    end,
    prompt = function(opts)
      out.asked = out.asked + 1
      eq(opts.secret == true, out.asked == 2, "only the key is asked for secretly")
      return answers[out.asked]
    end,
  }
  return out
end

local TOKEN = "token"
local BASE_URL = "base_url"

local DECLARATION = {
  slug = "llama-swap",
  display_name = "llama-swap",
  codec = "openai",
  base_url = "http://127.0.0.1:8080/v1",
  family = "generic",
  accepts_arbitrary_models = true,
  max_output_tokens = false,
  aperture = { path_prefix = "/v1" },
  openai = { thinking = { dialect = "prefer-high", requires_support = true } },
}

case("the default declaration names only fields register accepts", function()
  local spec = fake_maki({})
  for key, value in pairs(DECLARATION) do
    eq(spec[key], value, key)
  end
  for _, hook in ipairs({ "list_models", "auth", "login" }) do
    eq(type(spec[hook]), "function", hook)
  end
  local count = 0
  for _ in pairs(spec) do
    count = count + 1
  end
  eq(count, 12)
end)

case("options override the name and origin but never the slug", function()
  local spec = fake_maki({}, { display_name = "Lab", base_url = "http://127.0.0.1:9000" })
  eq(spec.display_name, "Lab")
  eq(spec.base_url, "http://127.0.0.1:9000/v1")
  eq(spec.slug, "llama-swap")
end)

case("list_models maps, filters, and sorts the catalogue and passes a fetch error through", function()
  local spec = fake_maki({})
  local catalogue = {
    { id = "b", context_length = 4096, reasoning = { supported_efforts = { "low", "high" } } },
    { id = "a", context_length = 8192, architecture = { input_modalities = { "text", "image" }, output_modalities = { "text" } } },
    { id = "embed", capabilities = { embeddings = true } },
    { id = "c" },
  }
  local ctx = { get_json = function(path)
    eq(path, "/models")
    return { data = catalogue }
  end }
  local rows = spec.list_models(ctx)
  eq(#rows, 3)
  eq(rows[1].id, "a")
  eq(rows[1].supports_vision, true)
  eq(rows[2], {
    id = "b",
    context_window = 4096,
    supports_thinking = true,
    effort = { supported = { "low", "high" }, send_off = true },
  })
  eq(rows[3], { id = "c", supports_thinking = false })

  local FETCH_ERROR = "connection refused"
  local _, err = spec.list_models({ get_json = function()
    return nil, FETCH_ERROR
  end })
  eq(err, FETCH_ERROR)
end)

case("login saves a loopback address, with its version, and the key", function()
  local store = {}
  local spec = fake_maki(store)
  local term = terminal({ "localhost:9000", "s3cret" }, DECLARATION.base_url)
  spec.login(term.ctx)
  eq(store["llama-swap"], { [BASE_URL] = "http://localhost:9000/v1", [TOKEN] = "s3cret" })
  eq(#term.prints, 1)
end)

case("a blank address leaves the server in force alone", function()
  local store = {}
  local spec = fake_maki(store)
  local remote = "http://192.168.1.5:8080/v1"
  local term = terminal({ "", "k" }, remote)
  spec.login(term.ctx)
  eq(store["llama-swap"], { [TOKEN] = "k" })
end)

case("a blank key keeps the saved key, and completely blank input stores nothing", function()
  local saved = { ["llama-swap"] = { [BASE_URL] = "http://127.0.0.1:9000/v1", [TOKEN] = "old" } }
  local term = terminal({ "", "" }, DECLARATION.base_url)
  fake_maki(saved).login(term.ctx)
  eq(saved["llama-swap"], { [BASE_URL] = "http://127.0.0.1:9000/v1", [TOKEN] = "old" })

  local fresh = {}
  term = terminal({ "", "" }, DECLARATION.base_url)
  fake_maki(fresh).login(term.ctx)
  eq(fresh["llama-swap"], nil)
end)

case("an address off loopback is refused by name, and the key is still saved", function()
  local store = { ["llama-swap"] = { [BASE_URL] = "http://127.0.0.1:9000/v1" } }
  local spec = fake_maki(store)
  local term = terminal({ "192.168.1.5:8080", "k" }, DECLARATION.base_url)
  spec.login(term.ctx)
  eq(store["llama-swap"], { [TOKEN] = "k" })
  eq(#term.prints, 2)
  eq(term.prints[1]:find("LLAMA_SWAP_BASE_URL=http://192.168.1.5:8080/v1", 1, true) ~= nil, true)
end)

case("an address that is no address aborts without touching saved credentials", function()
  local store = { ["llama-swap"] = { [BASE_URL] = "http://127.0.0.1:9000/v1", [TOKEN] = "old" } }
  local spec = fake_maki(store)
  local term = terminal({ "http://", "k" }, DECLARATION.base_url)
  spec.login(term.ctx)
  eq(store["llama-swap"], { [BASE_URL] = "http://127.0.0.1:9000/v1", [TOKEN] = "old" })
  eq(term.asked, 1)
  eq(term.prints[1]:find("is not a server address", 1, true) ~= nil, true)
end)

case("an unreadable answer stores nothing", function()
  local store = {}
  local spec = fake_maki(store)
  local term = terminal({ nil }, DECLARATION.base_url)
  spec.login(term.ctx)
  eq(store["llama-swap"], nil)
  eq(#term.prints, 1)
end)

case("auth sends what was saved, and nothing when nothing was", function()
  local spec = fake_maki({})
  eq(spec.auth({}, "resolve"), { headers = {} })
  eq(spec.auth({}, "reload"), { headers = {} })

  local store = { ["llama-swap"] = { [BASE_URL] = "http://127.0.0.1:9000/v1", [TOKEN] = "k" } }
  spec = fake_maki(store)
  eq(spec.auth({}, "resolve"), { base_url = "http://127.0.0.1:9000/v1", headers = { authorization = "Bearer k" } })
end)

case("a refresh after a rejection fails as a 401, so Maki asks for a login", function()
  local resolved, err = fake_maki({}).auth({}, "refresh")
  eq(resolved, nil)
  eq(err:find("401", 1, true) ~= nil, true)
end)

report()
