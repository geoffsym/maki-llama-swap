-- llama-swap, as a declaration plus the catalogue and the login the openai
-- codec cannot spell.
--
-- `/v1/models` carries each model's context length, input modalities and the
-- reasoning efforts it accepts, so `list_models` only reads fields across. A
-- model that reasons gets its own `effort`, which replaces the dialect's levels
-- for that model.

local has_parse, provider_parse = pcall(require, "maki.provider_parse")
if not has_parse then
  local U32_MAX = 4294967295
  provider_parse = {
    as_u32 = function(value)
      if type(value) ~= "number" or value ~= math.floor(value) or value < 0 or value > U32_MAX then
        return nil
      end
      return value
    end,
    models = function(body, parse_row)
      local rows, seen = {}, {}
      local data = type(body) == "table" and body.data
      for _, raw in ipairs(type(data) == "table" and data or {}) do
        local row = parse_row(raw)
        if row and not seen[row.id] then
          seen[row.id] = true
          table.insert(rows, row)
        end
      end
      table.sort(rows, function(a, b)
        return a.id < b.id
      end)
      return rows
    end,
  }
end

local M = {}

local SLUG = "llama-swap"
local DEFAULT_BASE_URL = "http://127.0.0.1:8080"
local DEFAULT_DISPLAY_NAME = "llama-swap"
local API_VERSION = "/v1"
local MODELS_PATH = "/models"
-- A model that reasons without listing recognized efforts is asked for high.
local BINARY_REASONING_EFFORT = { "high" }
local TEXT_MODALITY = "text"
local VISION_MODALITY = "image"
local KNOWN_EFFORTS = {
  minimal = true,
  low = true,
  medium = true,
  high = true,
  xhigh = true,
  max = true,
}
local REFRESH = "refresh"
local REJECTED = { status = 401, body = "llama-swap rejected the saved API key" }
local TOKEN_FIELD = "token"
local BASE_URL_FIELD = "base_url"
local ENV_VAR = "LLAMA_SWAP_BASE_URL"
local NOT_AN_ADDRESS = " is not a server address"
local NOT_LOCAL = [[Remote addresses cannot be saved through `maki auth login` because Maki restricts plugins to loopback hosts.
Instead, set %s=%s in ~/.config/maki/.env (or your shell).
Your API key will still be saved and sent to that server.]]
local PROMPT_FAILED = "Could not read the answer, nothing was stored."
local ADDRESS_PROMPT = "llama-swap server address"
local KEEP_SAVED_KEY_PROMPT = "API key (Enter keeps the saved key): "
local NO_KEY_PROMPT = "API key (Enter for none): "
local SAVE_FAILED = "Could not save: "
local SAVED = "Saved. Start a new session to use it."

-- Maki vets every origin a plugin supplies: http only on loopback, and only
-- on a host the manifest names, which here is loopback alone.
local function is_loopback(host)
  return host == "localhost" or host:match("^127%.%d+%.%d+%.%d+$") ~= nil
end

function M.normalize_base_url(url)
  if type(url) ~= "string" or url:match("^%s*$") then
    return DEFAULT_BASE_URL .. API_VERSION
  end
  local trimmed = url:match("^%s*(.-)%s*$")
  if not trimmed:match("^https?://") then
    trimmed = "http://" .. trimmed
  end
  local origin = trimmed:match("^https?://[^/?#]+")
  if not origin then
    return nil, url .. NOT_AN_ADDRESS
  end
  local path = (trimmed:sub(#origin + 1):gsub("/+$", ""))
  if path:sub(-#API_VERSION) == API_VERSION then
    return origin .. path
  end
  return origin .. path .. API_VERSION
end

local function host_of(base_url)
  local authority = base_url:match("^https?://([^/?#]+)")
  return (authority:match("^([^:]+)"))
end

-- The address a user typed at login, or nil with the reason it cannot be a
-- plugin-supplied origin.
function M.login_base_url(address)
  local base_url, err = M.normalize_base_url(address)
  if not base_url then
    return nil, err
  end
  if not is_loopback(host_of(base_url)) then
    return nil, string.format(NOT_LOCAL, ENV_VAR, base_url)
  end
  return base_url
end

-- Lists are read with `pairs` so a JSON null hole does not stop iteration early.
local function has_modality(list, target)
  if type(list) ~= "table" then
    return false
  end
  for _, modality in pairs(list) do
    if modality == target then
      return true
    end
  end
  return false
end

local function positive_u32(raw)
  local value = provider_parse.as_u32(raw)
  if value and value > 0 then
    return value
  end
  return nil
end

local function is_virtual_entry(entry)
  local meta = type(entry.meta) == "table" and entry.meta or nil
  local ls = meta and type(meta.llamaswap) == "table" and meta.llamaswap or nil
  local kind = ls and ls.type
  return kind == "selector" or kind == "profile"
end

local function parse_effort(reasoning)
  local supported = {}
  local listed = reasoning.supported_efforts
  if type(listed) == "table" then
    for _, name in pairs(listed) do
      if type(name) == "string" and KNOWN_EFFORTS[name] then
        table.insert(supported, name)
      end
    end
  end
  if #supported == 0 then
    supported = BINARY_REASONING_EFFORT
  end
  return {
    supported = supported,
    send_off = reasoning.mandatory ~= true,
  }
end

-- One entry of `/v1/models`. Returns nil for non-chat models (embeddings,
-- rerankers, audio, image generation) or malformed records.
function M.parse_model_row(entry)
  if type(entry) ~= "table" or type(entry.id) ~= "string" or entry.id == "" then
    return nil
  end

  local capabilities = type(entry.capabilities) == "table" and entry.capabilities or nil
  if capabilities and (capabilities.embeddings == true or capabilities.reranker == true) then
    return nil
  end

  local architecture = type(entry.architecture) == "table" and entry.architecture or nil
  local input_modalities = architecture and type(architecture.input_modalities) == "table" and architecture.input_modalities or nil
  local output_modalities = architecture and type(architecture.output_modalities) == "table" and architecture.output_modalities or nil

  if input_modalities and not has_modality(input_modalities, TEXT_MODALITY) then
    return nil
  end
  if output_modalities and not has_modality(output_modalities, TEXT_MODALITY) then
    return nil
  end

  local supports_vision
  if input_modalities then
    supports_vision = has_modality(input_modalities, VISION_MODALITY)
  elseif capabilities and type(capabilities.vision) == "boolean" then
    supports_vision = capabilities.vision
  end

  local reasoning = entry.reasoning
  local supports_thinking
  local effort
  if type(reasoning) == "table" then
    supports_thinking = true
    effort = parse_effort(reasoning)
  elseif not is_virtual_entry(entry) then
    supports_thinking = false
  end

  return {
    id = entry.id,
    context_window = positive_u32(entry.context_length) or positive_u32(entry.context_window),
    supports_vision = supports_vision,
    supports_thinking = supports_thinking,
    effort = effort,
  }
end

-- A blank address keeps the one in force, so a server named by the user's
-- `LLAMA_SWAP_BASE_URL` stays in charge.
local function read_address(ctx, current)
  local suffix = current and (" [" .. current .. "]") or ""
  local answer = ctx.prompt({ label = ADDRESS_PROMPT .. suffix .. ": " })
  if answer == nil then
    ctx.print(PROMPT_FAILED)
    return nil
  end
  if answer == "" then
    return {}, true
  end
  local base_url, why_not = M.login_base_url(answer)
  if not base_url then
    ctx.print(why_not)
    return {}, true
  end
  return { [BASE_URL_FIELD] = base_url }, true
end

local function read_key(ctx, saved)
  local label = saved[TOKEN_FIELD] and KEEP_SAVED_KEY_PROMPT or NO_KEY_PROMPT
  local key = ctx.prompt({ label = label, secret = true })
  if key == nil then
    ctx.print(PROMPT_FAILED)
    return nil
  end
  local record = {}
  if key ~= "" then
    record[TOKEN_FIELD] = key
  elseif saved[TOKEN_FIELD] then
    record[TOKEN_FIELD] = saved[TOKEN_FIELD]
  end
  return record
end

function M.login(ctx)
  local saved = maki.provider.auth.get(SLUG) or {}
  local record = read_address(ctx, saved[BASE_URL_FIELD] or ctx.base_url)
  if not record then
    return
  end
  local key_record = read_key(ctx, saved)
  if not key_record then
    return
  end
  for field, value in pairs(key_record) do
    record[field] = value
  end

  local _, err = maki.provider.auth.set(SLUG, record)
  if err then
    ctx.print(SAVE_FAILED .. err)
    return
  end
  ctx.print(SAVED)
end

-- Nothing stored means a server that needs no key at the default or the
-- user's origin. A rejected key cannot be renewed, so a 401 on refresh asks
-- for a new login the way an expired token does.
function M.auth(_, purpose)
  if purpose == REFRESH then
    return nil, maki.provider.http_error(REJECTED)
  end
  local stored = maki.provider.auth.get(SLUG)
  if not stored then
    return { headers = {} }
  end
  local resolved = { headers = {} }
  local base_url = stored[BASE_URL_FIELD]
  if base_url then
    resolved.base_url = base_url
  end
  local token = stored[TOKEN_FIELD]
  if token then
    resolved.headers = { authorization = "Bearer " .. token }
  end
  return resolved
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
    max_output_tokens = false,
    aperture = { path_prefix = API_VERSION },
    openai = { thinking = { dialect = "prefer-high", requires_support = true } },

    list_models = function(ctx)
      local body, err = ctx.get_json(MODELS_PATH)
      if err then
        return nil, err
      end
      return provider_parse.models(body, M.parse_model_row)
    end,
    auth = M.auth,
    login = M.login,
  }

  maki.provider.register(spec)
end

return M
