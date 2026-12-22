-- llama-swap provider plugin for Maki.
--
-- Registers an OpenAI-compatible provider that discovers model capabilities
-- from llama-swap's /v1/models endpoint: context_length, vision modalities,
-- and per-model reasoning.supported_efforts. Thinking levels pass through
-- cleanly without per-model providers.toml entries.
--
-- Install via maki.pack.add or call setup() manually for custom options.

local M = {}

local DEFAULT_BASE_URL = "http://127.0.0.1:8080"
local DEFAULT_DISPLAY_NAME = "llama-swap"
local DEFAULT_CONTEXT_WINDOW = 128000
local DEFAULT_MAX_OUTPUT = 16384

-- Ensures the base_url ends with /v1, appending it if missing.
local function normalize_base_url(url)
  if type(url) ~= "string" or url == "" then
    return DEFAULT_BASE_URL .. "/v1"
  end
  if url:sub(-3) == "/v1" then
    return url
  end
  return (url:gsub("/+$", "")) .. "/v1"
end

local function has_modality(list, target)
  if type(list) ~= "table" then
    return false
  end
  for _, v in ipairs(list) do
    if v == target then
      return true
    end
  end
  return false
end

-- Parses a single /v1/models entry into a Maki model row.
-- Exported for testing.
local function parse_model_row(m)
  local supports_thinking = type(m.reasoning) == "table"
  local effort = nil
  if supports_thinking then
    local supported = m.reasoning.supported_efforts
    if type(supported) == "table" and #supported > 0 then
      effort = { supported = supported, send_off = true }
    else
      effort = { supported = { "high" }, send_off = true }
    end
  end
  local input_mods = type(m.architecture) == "table" and m.architecture.input_modalities or nil
  return {
    id = m.id,
    context_window = m.context_length,
    supports_vision = has_modality(input_mods, "image"),
    supports_thinking = supports_thinking,
    effort = effort,
  }
end

function M.setup(opts)
  opts = opts or {}

  local spec = {
    slug = "llama-swap",
    display_name = opts.display_name or DEFAULT_DISPLAY_NAME,
    codec = "openai",
    base_url = normalize_base_url(opts.base_url),
    family = "generic",
    accepts_arbitrary_models = true,
    fallback_context_window = DEFAULT_CONTEXT_WINDOW,
    fallback_max_output = DEFAULT_MAX_OUTPUT,
    openai = {
      thinking = {
        dialect = "prefer-high",
        requires_support = true,
      },
    },

    list_models = function(ctx)
      local body, err = ctx.get_json("/models")
      if err then
        return nil, err
      end
      local models = {}
      for _, m in ipairs(body.data or {}) do
        table.insert(models, parse_model_row(m))
      end
      return models
    end,
  }

  if opts.api_key_env then
    spec.api_key_env = opts.api_key_env
  end

  maki.provider.register(spec)
end

-- Exported for testing only.
M._test = {
  normalize_base_url = normalize_base_url,
  parse_model_row = parse_model_row,
  has_modality = has_modality,
}

return M
