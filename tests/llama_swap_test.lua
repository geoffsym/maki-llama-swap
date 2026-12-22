local th = require("maki.test_helpers")
local llama_swap = require("llama_swap")

local case = th.case
local eq = th.eq

local normalize_base_url = llama_swap._test.normalize_base_url
local parse_model_row = llama_swap._test.parse_model_row
local has_modality = llama_swap._test.has_modality

case("normalize_base_url appends /v1 when missing", function()
  eq(normalize_base_url("http://localhost:8080"), "http://localhost:8080/v1")
  eq(normalize_base_url("https://example.com"), "https://example.com/v1")
end)

case("normalize_base_url keeps /v1 when present", function()
  eq(normalize_base_url("http://localhost:8080/v1"), "http://localhost:8080/v1")
  eq(normalize_base_url("https://example.com/v1"), "https://example.com/v1")
end)

case("normalize_base_url strips trailing slashes", function()
  eq(normalize_base_url("http://localhost:8080/"), "http://localhost:8080/v1")
  eq(normalize_base_url("http://localhost:8080//"), "http://localhost:8080/v1")
end)

case("normalize_base_url handles nil and empty", function()
  eq(normalize_base_url(nil), "http://127.0.0.1:8080/v1")
  eq(normalize_base_url(""), "http://127.0.0.1:8080/v1")
end)

case("has_modality detects target in list", function()
  eq(has_modality({ "text", "image" }, "image"), true)
  eq(has_modality({ "text" }, "image"), false)
  eq(has_modality(nil, "image"), false)
  eq(has_modality("not a table", "image"), false)
end)

case("parse_model_row extracts basic fields", function()
  local row = parse_model_row({
    id = "qwen-4b",
    context_length = 32768,
  })
  eq(row.id, "qwen-4b")
  eq(row.context_window, 32768)
  eq(row.supports_vision, false)
  eq(row.supports_thinking, false)
  eq(row.effort, nil)
end)

case("parse_model_row detects vision from input_modalities", function()
  local row = parse_model_row({
    id = "vision-model",
    context_length = 8192,
    architecture = {
      input_modalities = { "text", "image" },
      output_modalities = { "text" },
    },
  })
  eq(row.supports_vision, true)
end)

case("parse_model_row detects reasoning with supported_efforts", function()
  local row = parse_model_row({
    id = "reasoning-model",
    context_length = 16384,
    reasoning = {
      supported_efforts = { "low", "medium", "high" },
    },
  })
  eq(row.supports_thinking, true)
  eq(row.effort.supported, { "low", "medium", "high" })
  eq(row.effort.send_off, true)
end)

case("parse_model_row handles reasoning without supported_efforts", function()
  local row = parse_model_row({
    id = "binary-reasoning",
    context_length = 8192,
    reasoning = {
      mandatory = false,
    },
  })
  eq(row.supports_thinking, true)
  eq(row.effort.supported, { "high" })
  eq(row.effort.send_off, true)
end)

case("parse_model_row handles non-table reasoning", function()
  local row = parse_model_row({
    id = "no-reasoning",
    context_length = 4096,
    reasoning = true,
  })
  eq(row.supports_thinking, false)
  eq(row.effort, nil)
end)

case("parse_model_row handles empty supported_efforts", function()
  local row = parse_model_row({
    id = "empty-efforts",
    context_length = 8192,
    reasoning = {
      supported_efforts = {},
    },
  })
  eq(row.supports_thinking, true)
  eq(row.effort.supported, { "high" })
end)

th.report()
