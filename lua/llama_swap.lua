-- llama-swap, as a declaration plus the catalogue the openai codec cannot read.
--
-- `/v1/models` carries each model's context length, input modalities and the
-- reasoning efforts it accepts, so `list_models` only reads fields across. A
-- model that reasons gets its own `effort`, which replaces the dialect's levels
-- for that model.

local M = {}

local SLUG = "llama-swap"
local DEFAULT_BASE_URL = "http://127.0.0.1:8080"
local DEFAULT_DISPLAY_NAME = "llama-swap"
local API_VERSION = "/v1"
local MODELS_PATH = "/models"
local VISION_MODALITY = "image"
-- A model that reasons without listing the efforts it takes is asked for high.
local BINARY_REASONING_EFFORT = { "high" }

-- The API lives under /v1, which a host-only base_url leaves off.
function M.normalize_base_url(url)
  if type(url) ~= "string" or url == "" then
    return DEFAULT_BASE_URL .. API_VERSION
  end
  local trimmed = (url:gsub("/+$", ""))
  if trimmed:sub(-#API_VERSION) == API_VERSION then
    return trimmed
  end
  return trimmed .. API_VERSION
end

local function has_modality(list, target)
  if type(list) ~= "table" then
    return false
  end
  for _, modality in ipairs(list) do
    if modality == target then
      return true
    end
  end
  return false
end

-- One entry of `/v1/models`.
function M.parse_model_row(entry)
  local reasoning = entry.reasoning
  local supports_thinking = type(reasoning) == "table"
  local effort
  if supports_thinking then
    local supported = reasoning.supported_efforts
    if type(supported) == "table" and #supported > 0 then
      effort = { supported = supported, send_off = true }
    else
      effort = { supported = BINARY_REASONING_EFFORT, send_off = true }
    end
  end
  local architecture = entry.architecture
  local input_modalities = type(architecture) == "table" and architecture.input_modalities or nil
  return {
    id = entry.id,
    context_window = entry.context_length,
    supports_vision = has_modality(input_modalities, VISION_MODALITY),
    supports_thinking = supports_thinking,
    effort = effort,
  }
end

function M.setup(opts)
  opts = opts or {}

  local spec = {
    slug = SLUG,
    display_name = opts.display_name or DEFAULT_DISPLAY_NAME,
    codec = "openai",
    base_url = M.normalize_base_url(opts.base_url),
    family = "generic",
    accepts_arbitrary_models = true,
    openai = { thinking = { dialect = "prefer-high", requires_support = true } },

    list_models = function(ctx)
      local body, err = ctx.get_json(MODELS_PATH)
      if err then
        return nil, err
      end
      local models = {}
      for _, entry in ipairs(body.data or {}) do
        table.insert(models, M.parse_model_row(entry))
      end
      return models
    end,
  }

  if opts.api_key_env then
    spec.api_key_env = opts.api_key_env
  end

  maki.provider.register(spec)
end

return M
