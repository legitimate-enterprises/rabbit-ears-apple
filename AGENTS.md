@~/.agents/instructions/agents.md
@./README.md
@./memory.md
@../rabbit-ears/AGENTS.md

- macOS distribution: the Mac app is sandboxed and goes to the App Store as
  the iOS and Apple TV apps do; no DMG, notarization or Sparkle.
- Each top-level directory owns its tooling; the root `Makefile` fans the
  standard targets out to them.
- Red-green: write the failing test first, then the minimum code. Unit and
  simulator UI tests are both first class. Judge coverage by the defects
  caught at seams: the API boundary, device capability parsing, playback
  and downloads against a real server.
- Comments explain intent, invariants and side effects of non-obvious code.
  Never what the code does, never history or rationale.
- No Markdown beyond `README.md`, `AGENTS.md`, `memory.md` and
  `docs/manual-checks.md`. No ADRs, no decision logs.
- Never edit `openapi.yaml` or `apple/api/Sources/RabbitEarsAPI/Generated`:
  `make spec` replaces the first and `make generate` writes the second. The
  apps may assume the API of the spec's `info.version`.
- Only the owner sets `M.m`, in `MARKETING_VERSION` in `apple/version.yaml`;
  nothing automated raises it. `N` is never committed: the release stamps it
  as `CURRENT_PROJECT_VERSION`.
- Store temporal values as UTC instants.
