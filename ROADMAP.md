# Roadmap

## In flight

- **PR #3** (imvasen: `:HledgerDash`, `:HledgerAdd`, `:HledgerPrices`; written
  with Claude). Review posted, CI approved and green; waiting on the contributor.
  - Asked for: fixes to `:HledgerAdd` saving unsaved edits, holdings gain mixing
    currencies, no suggestions for cleared payees, new transactions splitting a
    comment from its transaction, and net worth vs balances using different
    valuations; tests for each. Prices suggested as its own plugin or a later PR
    (Yahoo's unofficial endpoint). Smaller points left as follow-ups.
  - On merge: README describes the plugin as "hledger for Neovim, built on
    hledger-lsp". Maintainers can push to the branch.
  - Re-test: worktree `.worktrees/pr-3` (update with
    `git -C .worktrees/pr-3 pull --ff-only origin pull/3/head`). Headless
    scenarios in `~/hledger-nvim-scenarios`: `./mkjournal.sh j` resets the scratch
    journal, then `nvim --clean --headless -l harness.lua <worktree> <scenario>.lua`
    (`s1_unsaved`, `s2_included`, `s2b_cleared`, `s3_dash` with `JOURNAL=…`,
    `s4_pound`).
  - Toolchain on the NUC: Neovim and hledger 2.0 in `~/.local/opt`, symlinked in
    `~/.local/bin` (Debian's are too old); busted via `luarocks --local`;
    `./test/run.sh` runs the suite.

## Next

- Verify external-file-change refresh on a real Linux box, with and without
  `inotifywait`. So far only macOS is tested end to end; the Linux paths are unit
  tests with a mocked platform. The NUC now has Neovim; it still needs
  `hledger-lsp` (0.8.0+) and `inotify-tools`.

## Notes / TODO

- Plugin doesn't pin an hledger-lsp version; README says 0.8.0+ is needed for
  external file changes. Consider a `:checkhealth hledger` that reports the
  server version and the file-watching capability/backend.
- The end-to-end watch check was a throwaway headless script; if it is needed
  again, make it an opt-in test (needs a built hledger-lsp, so not in CI).
