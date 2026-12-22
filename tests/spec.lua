-- Runs standalone under any Lua 5.1+ interpreter or Luau, and delegates to
-- `maki.test_helpers` when loaded inside Maki's own harness:
--
--   lua -e 'package.path = "lua/?.lua;" .. package.path' tests/spec.lua

local has_th, th = pcall(require, "maki.test_helpers")
local failures = {}

local function inspect(value)
  if type(value) == "string" then
    return string.format("%q", value)
  end
  if type(value) ~= "table" then
    return tostring(value)
  end
  local keys = {}
  for key in pairs(value) do
    table.insert(keys, key)
  end
  table.sort(keys, function(a, b)
    return tostring(a) < tostring(b)
  end)
  local parts = {}
  for _, key in ipairs(keys) do
    table.insert(parts, tostring(key) .. "=" .. inspect(value[key]))
  end
  return "{" .. table.concat(parts, ", ") .. "}"
end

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
    if expected[key] == nil then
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
        .. inspect(expected)
        .. "\n  actual: "
        .. inspect(actual)
    )
  end
end

local case = has_th and th.case
  or function(name, fn)
    local ok, err = pcall(fn)
    if not ok then
      table.insert(failures, name .. ": " .. tostring(err))
    end
  end

local function report()
  if has_th then
    th.report()
    return
  end
  if #failures > 0 then
    error(#failures .. " case(s) failed:\n\n" .. table.concat(failures, "\n\n"))
  end
  print("all cases passed")
end

local llama_swap = require("llama_swap")

local normalize_base_url = llama_swap.normalize_base_url
local login_base_url = llama_swap.login_base_url
local parse_model_row = llama_swap.parse_model_row

case("base_url gains /v1 when given a bare host or IPv6 loopback", function()
  eq(normalize_base_url("http://localhost:8080"), "http://localhost:8080/v1")
  eq(normalize_base_url("https://llama.example.com/"), "https://llama.example.com/v1")
  eq(normalize_base_url("[::1]:9000"), "http://[::1]:9000/v1")
  eq(normalize_base_url("::1"), "http://[::1]/v1")
end)

case("base_url keeps /v1 already present", function()
  eq(normalize_base_url("http://localhost:8080/v1"), "http://localhost:8080/v1")
  eq(normalize_base_url("http://localhost:8080/v1/"), "http://localhost:8080/v1")
  eq(normalize_base_url("http://localhost:8080/api/v1"), "http://localhost:8080/api/v1")
  eq(normalize_base_url("http://localhost:8080/myv1"), "http://localhost:8080/myv1/v1")
end)

case("base_url falls back to the local default on nil or blank", function()
  eq(normalize_base_url(nil), "http://127.0.0.1:8080/v1")
  eq(normalize_base_url(""), "http://127.0.0.1:8080/v1")
  eq(normalize_base_url("   "), "http://127.0.0.1:8080/v1")
end)

case("normalize_base_url rejects malformed schemes, hosts, ports, and queries", function()
  for _, bad in ipairs({
    "http://",
    "ftp://localhost:8080",
    "http://user@localhost:8080",
    "http://localhost:0",
    "http://localhost:70000",
    "http://localhost:abc",
    "http://127.0.0.999:8080",
    "http://localhost:8080?x=1",
    "http://localhost:8080#frag",
  }) do
    local url, err = normalize_base_url(bad)
    eq(url, nil, bad)
    eq(type(err), "string", bad)
  end
end)

case("login_base_url accepts only declared loopback hosts", function()
  eq(login_base_url("127.0.0.1:9000"), "http://127.0.0.1:9000/v1")
  eq(login_base_url("LOCALHOST:9000"), "http://localhost:9000/v1")
  eq(login_base_url("[::1]:9000"), "http://[::1]:9000/v1")

  -- 127.0.0.2 is loopback in IPv4, but not in plugin.toml's net_hosts.
  local url, err = login_base_url("127.0.0.2:8080")
  eq(url, nil)
  eq(err:find("LLAMA_SWAP_BASE_URL=http://127.0.0.2:8080/v1", 1, true) ~= nil, true)
end)

case("a plain model without architecture leaves vision unset and disables thinking", function()
  eq(parse_model_row({ id = "qwen", context_length = 32768 }), {
    id = "qwen",
    context_window = 32768,
    supports_thinking = false,
  })
end)

case("invalid or zero context lengths are ignored instead of poisoning discovery", function()
  for _, bad_ctx in ipairs({ 0, -1, 1.5, "8192", 5000000000 }) do
    eq(parse_model_row({ id = "m", context_length = bad_ctx }).context_window, nil)
  end
  eq(parse_model_row({ id = "m", context_window = 65536 }).context_window, 65536)
end)

case("a model reports vision from input_modalities (even with holes) or capabilities", function()
  local base = { id = "bare", context_length = 8192 }
  eq(parse_model_row({ id = "vision", context_length = 8192, architecture = { input_modalities = { "text", "image" } } }).supports_vision, true)
  eq(parse_model_row({ id = "hole", architecture = { input_modalities = { [1] = "text", [3] = "image" } } }).supports_vision, true)
  eq(parse_model_row({ id = "text", context_length = 8192, architecture = { input_modalities = { "text" } } }).supports_vision, false)
  eq(parse_model_row({ id = "cap-vis", capabilities = { vision = true } }).supports_vision, true)
  eq(parse_model_row({ id = "none", architecture = "not a table" }).supports_vision, nil)
  eq(parse_model_row(base).supports_vision, nil)
end)

case("non-chat models and malformed entries are filtered out", function()
  eq(parse_model_row(nil), nil)
  eq(parse_model_row({}), nil)
  eq(parse_model_row({ id = "" }), nil)
  eq(parse_model_row({ id = "emb", capabilities = { embeddings = true } }), nil)
  eq(parse_model_row({ id = "rerank", capabilities = { reranker = true } }), nil)
  eq(parse_model_row({ id = "asr", architecture = { input_modalities = { "audio" }, output_modalities = { "text" } } }), nil)
  eq(parse_model_row({ id = "sdxl", architecture = { input_modalities = { "text" }, output_modalities = { "image" } } }), nil)
end)

case("virtual llama-swap selectors and profile pins leave capabilities unset", function()
  for _, kind in ipairs({ "selector", "profile" }) do
    local row = parse_model_row({ id = "fast", meta = { llamaswap = { type = kind } } })
    eq(row, { id = "fast" })
  end
end)

case("a reasoning model sends known efforts and omits send_off when mandatory", function()
  local row = parse_model_row({
    id = "reasoner",
    reasoning = { mandatory = false, supported_efforts = { "low", "medium", "high", "none", "bogus" } },
  })
  eq(row.supports_thinking, true)
  eq(row.effort, { supported = { "low", "medium", "high" }, send_off = true })

  local mandatory = parse_model_row({
    id = "r1",
    reasoning = { mandatory = true, supported_efforts = { "low", "high" } },
  })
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

case("a model without a reasoning table is not a thinker", function()
  eq(parse_model_row({ id = "plain", reasoning = true }).supports_thinking, false)
  eq(parse_model_row({ id = "plain", reasoning = true }).effort, nil)
end)

-- Stand-in for the parts of Maki the hooks call, restoring any host `maki`
-- global afterward so running inside Maki's runtime leaves it intact.
local orig_maki = rawget(_G, "maki")

local function fake_maki(store, opts)
  local fake = { store = store, registrations = 0 }
  _G.maki = {
    provider = {
      register = function(spec)
        fake.registrations = fake.registrations + 1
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
  return fake.registered, fake
end

local function terminal(answers, base_url)
  local out = { prints = {}, asked = 0 }
  out.ctx = {
    slug = "llama-swap",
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

case("options override the name and origin, reject invalid origins, and guard bare auto-setup", function()
  local spec, fake = fake_maki({}, { display_name = "Lab", base_url = "http://127.0.0.1:9000" })
  eq(spec.display_name, "Lab")
  eq(spec.base_url, "http://127.0.0.1:9000/v1")
  eq(spec.slug, "llama-swap")

  -- A subsequent bare `setup()` on the same `maki.provider` is a no-op.
  llama_swap.setup()
  eq(fake.registrations, 1)
  eq(fake.registered.display_name, "Lab")

  local ok_bad, err_bad = pcall(function()
    fake_maki({}, { base_url = "http://" })
  end)
  eq(ok_bad, false)
  eq(tostring(err_bad):find("is not a server address", 1, true) ~= nil, true)

  local ok_remote, err_remote = pcall(function()
    fake_maki({}, { base_url = "http://192.168.1.5:8080" })
  end)
  eq(ok_remote, false)
  eq(tostring(err_remote):find("LLAMA_SWAP_BASE_URL", 1, true) ~= nil, true)
end)

case("list_models maps, filters, deduplicates, and sorts the catalogue", function()
  local spec = fake_maki({})
  local catalogue = {
    { id = "b", context_length = 4096, reasoning = { supported_efforts = { "low", "high" } } },
    { id = "a", context_length = 8192, architecture = { input_modalities = { "text", "image" }, output_modalities = { "text" } } },
    { id = "a", context_length = 1024 },
    { id = "embed", capabilities = { embeddings = true } },
    { id = "c" },
  }
  local ctx = {
    get_json = function(path)
      eq(path, "/models")
      return { data = catalogue }
    end,
  }
  local rows = spec.list_models(ctx)
  eq(#rows, 3)
  eq(rows[1].id, "a")
  eq(rows[1].context_window, 8192)
  eq(rows[1].supports_vision, true)
  eq(rows[2], {
    id = "b",
    context_window = 4096,
    supports_thinking = true,
    effort = { supported = { "low", "high" }, send_off = true },
  })
  eq(rows[3], { id = "c", supports_thinking = false })

  eq(spec.list_models({ get_json = function() return "not a table" end }), {})

  local FETCH_ERROR = "connection refused"
  local _, err = spec.list_models({
    get_json = function()
      return nil, FETCH_ERROR
    end,
  })
  eq(err, FETCH_ERROR)
end)

case("login saves a loopback address, with /v1, and the key", function()
  local store = {}
  local spec = fake_maki(store)
  local term = terminal({ "localhost:9000", "s3cret" }, DECLARATION.base_url)
  spec.login(term.ctx)
  eq(store["llama-swap"], { base_url = "http://localhost:9000/v1", token = "s3cret" })
  eq(#term.prints, 1)
end)

case("a blank address leaves an unsaved user origin alone", function()
  local store = {}
  local spec = fake_maki(store)
  local remote = "http://192.168.1.5:8080/v1"
  local term = terminal({ "", "k" }, remote)
  spec.login(term.ctx)
  eq(store["llama-swap"], { token = "k" })
end)

case("blank prompts preserve saved address and key, and store nothing when fresh", function()
  local saved = { ["llama-swap"] = { base_url = "http://127.0.0.1:9000/v1", token = "old" } }
  local term = terminal({ "", "" }, DECLARATION.base_url)
  fake_maki(saved).login(term.ctx)
  eq(saved["llama-swap"], { base_url = "http://127.0.0.1:9000/v1", token = "old" })

  local fresh = {}
  term = terminal({ "", "" }, DECLARATION.base_url)
  fake_maki(fresh).login(term.ctx)
  eq(fresh["llama-swap"], nil)
end)

case("typing '-' clears saved address, key, or the entire record", function()
  local saved = { ["llama-swap"] = { base_url = "http://127.0.0.1:9000/v1", token = "old" } }
  local term = terminal({ "-", "" }, DECLARATION.base_url)
  fake_maki(saved).login(term.ctx)
  eq(saved["llama-swap"], { token = "old" })

  term = terminal({ "", "-" }, DECLARATION.base_url)
  fake_maki(saved).login(term.ctx)
  eq(saved["llama-swap"], nil)
end)

case("an address off loopback is refused by name, clears any old loopback override, and saves the key", function()
  local store = { ["llama-swap"] = { base_url = "http://127.0.0.1:9000/v1" } }
  local spec = fake_maki(store)
  local term = terminal({ "192.168.1.5:8080", "k" }, DECLARATION.base_url)
  spec.login(term.ctx)
  eq(store["llama-swap"], { token = "k" })
  eq(#term.prints, 2)
  eq(term.prints[1]:find("LLAMA_SWAP_BASE_URL=http://192.168.1.5:8080/v1", 1, true) ~= nil, true)
end)

case("a malformed address aborts without touching saved credentials", function()
  local store = { ["llama-swap"] = { base_url = "http://127.0.0.1:9000/v1", token = "old" } }
  local spec = fake_maki(store)
  local term = terminal({ "http://", "k" }, DECLARATION.base_url)
  spec.login(term.ctx)
  eq(store["llama-swap"], { base_url = "http://127.0.0.1:9000/v1", token = "old" })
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
  eq(spec.auth({ slug = "llama-swap" }, "resolve"), { headers = {} })
  eq(spec.auth({ slug = "llama-swap" }, "reload"), { headers = {} })

  local store = { ["llama-swap"] = { base_url = "http://127.0.0.1:9000/v1", token = "k" } }
  spec = fake_maki(store)
  eq(
    spec.auth({ slug = "llama-swap" }, "resolve"),
    { base_url = "http://127.0.0.1:9000/v1", headers = { authorization = "Bearer k" } }
  )
end)

case("a refresh after a rejection fails as a 401, so Maki asks for a login", function()
  local resolved, err = fake_maki({}).auth({ slug = "llama-swap" }, "refresh")
  eq(resolved, nil)
  eq(err:find("401", 1, true) ~= nil, true)
end)

_G.maki = orig_maki
report()
