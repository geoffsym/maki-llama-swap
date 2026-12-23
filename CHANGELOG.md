# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.0] - 2026-12-22

### Added

- Automatic model discovery via llama-swap's `/v1/models` endpoint (context window, vision support, and reasoning effort levels).
- Filtering of non-chat models (embeddings, rerankers, audio, image generation) and support for virtual `selector` / `profile` entries.
- Uncapped output tokens (`max_output_tokens = false`) for long reasoning and tool-call turns.
- CLI credential management via `maki auth login llama-swap` and `maki auth logout llama-swap`, with loopback-only `net_hosts` scoping and `LLAMA_SWAP_BASE_URL` / `providers.toml` support for LAN and remote servers.
- Optional `setup({ display_name, base_url })` customization.
- `min_maki_version = "0.7.0"` manifest constraint in `plugin.toml`.
- Standalone and Maki-harness compatible test suite (`tests/spec.lua`) with GitHub Actions CI.

[Unreleased]: https://github.com/geoffsym/maki-llama-swap/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/geoffsym/maki-llama-swap/releases/tag/v0.1.0
