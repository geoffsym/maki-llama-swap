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
local ENV_VAR = "LLAMA_SWAP_BASE_URL"
local ALLOWED_HOSTS = {
  ["127.0.0.1"] = true,
  localhost = true,
  ["::1"] = true,
}
local NOT_LOCAL = [[Remote addresses cannot be saved through `maki auth login` because Maki restricts plugins to declared loopback hosts.
Instead, set %s=%s in ~/.config/maki/.env (or your shell).
Your API key will still be saved and sent to that server.]]
local PROMPT_FAILED = "Could not read the answer, nothing was stored."

local registered_provider

local function invalid_address(url)
  return tostring(url) .. " is not a server address"
end

local function valid_ipv4(host)
  local a, b, c, d = host:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
  if not a then
    return false
  end
  return tonumber(a) <= 255 and tonumber(b) <= 255 and tonumber(c) <= 255 and tonumber(d) <= 255
end

local function parse_authority(authority)
  if authority == "" or authority:find("[@%s]") then
    return nil
  end
  if authority == "::1" then
    return "::1", "[::1]"
  end

  local host, formatted_host, port_str
  if authority:sub(1, 1) == "[" then
    local v6, tail = authority:match("^%[([^%]]+)%](.*)$")
    if not v6 or not v6:find(":", 1, true) or not v6:match("^[%x:%.]+$") then
      return nil
    end
    if tail ~= "" then
      port_str = tail:match("^:(.+)$")
      if not port_str then
        return nil
      end
    end
    host = v6:lower()
    formatted_host = "[" .. host .. "]"
  else
    if authority:find(":", 1, true) then
      host, port_str = authority:match("^([^:]+):([^:]+)$")
      if not host then
        return nil
      end
    else
      host = authority
    end
    if not host:match("^[%w%.%-]+$") or host:match("^[%.%-]") or host:match("[%.%-]$") or host:find("..", 1, true) then
      return nil
    end
    if host:match("^[%d%.]+$") and not valid_ipv4(host) then
      return nil
    end
    host = host:lower()
    formatted_host = host
  end

  if port_str then
    if not port_str:match("^%d+$") then
      return nil
    end
    local port = tonumber(port_str)
    if not port or port < 1 or port > 65535 then
      return nil
    end
    return host, formatted_host .. ":" .. port_str
  end

  return host, formatted_host
end

local function parse_base_url(url)
  if url == nil or (type(url) == "string" and url:match("^%s*$")) then
    return DEFAULT_BASE_URL .. API_VERSION, "127.0.0.1"
  end
  if type(url) ~= "string" then
    return nil, nil, invalid_address(url)
  end

  local trimmed = url:match("^%s*(.-)%s*$")
  if trimmed:find("[?#]") then
    return nil, nil, invalid_address(url)
  end

  local scheme, rest
  if trimmed:find("://", 1, true) then
    scheme, rest = trimmed:match("^([%a][%w%+%.%-]*)://(.*)$")
    scheme = scheme and scheme:lower()
    if scheme ~= "http" and scheme ~= "https" then
      return nil, nil, invalid_address(url)
    end
  else
    scheme, rest = "http", trimmed
  end

  local raw_authority, raw_path = rest:match("^([^/]*)(.*)$")
  local host, authority = parse_authority(raw_authority or "")
  if not host then
    return nil, nil, invalid_address(url)
  end

  local path = (raw_path or ""):gsub("/+$", "")
  if path:sub(-#API_VERSION) ~= API_VERSION then
    path = path .. API_VERSION
  end
  return scheme .. "://" .. authority .. path, host
end

function M.normalize_base_url(url)
  local base_url, _, err = parse_base_url(url)
  if not base_url then
    return nil, err
  end
  return base_url
end

-- The address a user typed at login, or nil with the reason it cannot be a
-- plugin-supplied origin.
function M.login_base_url(address)
  local base_url, host, err = parse_base_url(address)
  if not base_url then
    return nil, err
  end
  if not ALLOWED_HOSTS[host] then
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

-- Blank input preserves a previously saved loopback `base_url` (or leaves
-- `LLAMA_SWAP_BASE_URL` / `providers.toml` / the default in charge when none
-- was saved). Typing `-` clears a saved `base_url`. A malformed address aborts
-- login without modifying stored credentials.
local function read_address(ctx, saved)
  local current = saved.base_url or ctx.base_url
  local suffix = current and (" [" .. current .. "]") or ""
  local hint = saved.base_url and " (Enter keeps, '-' clears)" or ""
  local answer = ctx.prompt({ label = "llama-swap server address" .. suffix .. hint .. ": " })
  if answer == nil then
    ctx.print(PROMPT_FAILED)
    return nil
  end
  local trimmed = answer:match("^%s*(.-)%s*$")
  if trimmed == "" then
    return { base_url = saved.base_url }
  end
  if trimmed == "-" then
    return {}
  end

  local base_url, host, err = parse_base_url(trimmed)
  if not base_url then
    ctx.print(err)
    return nil
  end
  if not ALLOWED_HOSTS[host] then
    ctx.print(string.format(NOT_LOCAL, ENV_VAR, base_url))
    return {}
  end
  return { base_url = base_url }
end

local function read_key(ctx, saved)
  local label = saved.token and "API key (Enter keeps saved key, '-' clears): " or "API key (Enter for none): "
  local key = ctx.prompt({ label = label, secret = true })
  if key == nil then
    ctx.print(PROMPT_FAILED)
    return nil
  end
  if key == "-" then
    return {}
  end
  if key ~= "" then
    return { token = key }
  end
  return { token = saved.token }
end

function M.login(ctx)
  local slug = (type(ctx) == "table" and ctx.slug) or SLUG
  local saved = maki.provider.auth.get(slug) or {}
  local record = read_address(ctx, saved)
  if not record then
    return
  end
  local key_record = read_key(ctx, saved)
  if not key_record then
    return
  end
  record.token = key_record.token

  if next(record) == nil then
    if next(saved) ~= nil then
      if maki.provider.auth.clear then
        local _, err = maki.provider.auth.clear(slug)
        if err then
          ctx.print("Could not clear credentials: " .. err)
          return
        end
      else
        maki.provider.auth.set(slug, {})
      end
      ctx.print("Cleared saved credentials. Start a new session to apply.")
    else
      ctx.print("Nothing entered, nothing was stored.")
    end
    return
  end

  local _, err = maki.provider.auth.set(slug, record)
  if err then
    ctx.print("Could not save: " .. err)
    return
  end
  ctx.print("Saved. Start a new session to use it.")
end

-- Nothing stored means a server that needs no key at the default or the
-- user's origin. A rejected key cannot be renewed, so a 401 on refresh asks
-- for a new login the way an expired token does.
function M.auth(ctx, purpose)
  if purpose == REFRESH then
    return nil, maki.provider.http_error(REJECTED)
  end
  local slug = (type(ctx) == "table" and ctx.slug) or SLUG
  local stored = maki.provider.auth.get(slug)
  if not stored then
    return { headers = {} }
  end
  local resolved = { headers = {} }
  if stored.base_url then
    resolved.base_url = stored.base_url
  end
  if stored.token then
    resolved.headers = { authorization = "Bearer " .. stored.token }
  end
  return resolved
end

function M.setup(opts)
  if opts == nil and registered_provider == maki.provider then
    return
  end
  opts = opts or {}

  local base_url, err = M.login_base_url(opts.base_url)
  if not base_url then
    error("llama_swap.setup: " .. err, 2)
  end

  local spec = {
    slug = SLUG,
    display_name = opts.display_name or DEFAULT_DISPLAY_NAME,
    codec = "openai",
    base_url = base_url,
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
  registered_provider = maki.provider
end

return M
