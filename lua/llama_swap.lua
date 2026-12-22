-- llama-swap, as a declaration plus the catalogue and the login the openai
-- codec cannot spell.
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
-- A model that reasons without listing the efforts it takes is asked for high.
local BINARY_REASONING_EFFORT = { "high" }
local VISION_MODALITY = "image"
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
    auth = M.auth,
    login = M.login,
  }

  maki.provider.register(spec)
end

return M
