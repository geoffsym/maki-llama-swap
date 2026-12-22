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

case("a plain model carries only its id and context length", function()
  eq(parse_model_row({ id = "qwen", context_length = 32768 }), {
    id = "qwen",
    context_window = 32768,
    supports_vision = false,
    supports_thinking = false,
  })
end)

case("a model is vision only when its inputs list image", function()
  local base = { context_length = 8192 }
  eq(parse_model_row({ id = "vision", context_length = 8192, architecture = { input_modalities = { "text", "image" } } }).supports_vision, true)
  eq(parse_model_row({ id = "text", context_length = 8192, architecture = { input_modalities = { "text" } } }).supports_vision, false)
  eq(parse_model_row({ id = "none", architecture = "not a table" }).supports_vision, false)
  eq(parse_model_row(base).supports_vision, false)
end)

case("a reasoning model sends the efforts it lists, and an explicit off", function()
  local row = parse_model_row({ id = "reasoner", reasoning = { mandatory = false, supported_efforts = { "low", "medium", "high" } } })
  eq(row.supports_thinking, true)
  eq(row.effort, { supported = { "low", "medium", "high" }, send_off = true })
end)

case("a binary reasoner is asked for high", function()
  for _, reasoning in ipairs({ { mandatory = true }, { supported_efforts = {} } }) do
    local row = parse_model_row({ id = "binary", reasoning = reasoning })
    eq(row.effort, { supported = { "high" }, send_off = true })
  end
end)

case("a model without a reasoning block is not a thinker", function()
  eq(parse_model_row({ id = "plain", reasoning = true }).supports_thinking, false)
  eq(parse_model_row({ id = "plain", reasoning = true }).effort, nil)
end)

-- The rest register against a stand-in that hands the spec back, since a
-- declaration with an unknown key fails registration in Maki.
local function register(opts)
  local captured
  maki = { provider = { register = function(spec)
    captured = spec
  end } }
  llama_swap.setup(opts)
  return captured
end

local DEFAULT_KEYS = {
  slug = "llama-swap",
  display_name = "llama-swap",
  codec = "openai",
  base_url = "http://127.0.0.1:8080/v1",
  family = "generic",
  accepts_arbitrary_models = true,
  openai = { thinking = { dialect = "prefer-high", requires_support = true } },
}

case("the default declaration names only fields register accepts", function()
  local spec = register()
  for key, value in pairs(DEFAULT_KEYS) do
    eq(spec[key], value, key)
  end
  eq(spec.api_key_env, nil)
  eq(type(spec.list_models), "function")
  local count = 0
  for _ in pairs(spec) do
    count = count + 1
  end
  eq(count, 8)
end)

case("options override the name, origin and key", function()
  local spec = register({ display_name = "Lab", base_url = "http://localhost:9000", api_key_env = "LAB_KEY" })
  eq(spec.display_name, "Lab")
  eq(spec.base_url, "http://localhost:9000/v1")
  eq(spec.api_key_env, "LAB_KEY")
  eq(spec.slug, "llama-swap")
end)

case("list_models maps the catalogue and passes a fetch error through", function()
  local spec = register()
  local catalogue = {
    { id = "b", context_length = 4096, reasoning = { supported_efforts = { "low", "high" } } },
    { id = "a", context_length = 8192, architecture = { input_modalities = { "image" } } },
    { id = "c" },
  }
  local ctx = { get_json = function(path)
    eq(path, "/models")
    return { data = catalogue }
  end }
  local rows = spec.list_models(ctx)
  eq(#rows, 3)
  eq(rows[1], {
    id = "b",
    context_window = 4096,
    supports_vision = false,
    supports_thinking = true,
    effort = { supported = { "low", "high" }, send_off = true },
  })
  eq(rows[2].supports_vision, true)
  eq(rows[3], { id = "c", supports_vision = false, supports_thinking = false })

  local FETCH_ERROR = "connection refused"
  local _, err = spec.list_models({ get_json = function()
    return nil, FETCH_ERROR
  end })
  eq(err, FETCH_ERROR)
end)

report()
