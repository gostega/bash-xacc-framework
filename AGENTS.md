# AGENTS.md

A bash framework for running commands across many AWS accounts. Two parts:

- **The library** (`util/roles_helper_functions.sh`, compiled with the log, debug and
  helper libraries into `xacc_library.sh`). Callers source it and use `XACC`,
  `AssumeXACCAdmin`, `AssumeXACCChild`, `AssumeRole`, `GenerateAwsConfig`.
- **The bootstrapper** (`bootstrap.sh`), which creates the central role and the child
  roles that the library assumes.

## Read first

- `spec.md` covers what this is for and what it isn't.
- `docs/design.md` has the decisions, and the places this repo departs from the usual
  conventions.
- `README.md` is the user guide; its note for auditors explains why uncalled library
  functions aren't dead code.

## Commands

```sh
make build   # bash -n on every script, then compile xacc_library.sh
make lint    # shellcheck v0.10.0, warnings and errors (docker if available)
make test    # run-tests.sh: every tests/test_*.sh
make run     # bootstrap.sh --help
```

`tests/test_bootstrap_floci.sh` needs docker; without it, it exits 77 and the runner
reports it as skipped, not passed. CI runs it.

## Rules for changes

- **Library functions are sourced into other people's shells.** Everything they set is
  `local` unless it is meant to be exported (AWS credentials). Errors `return`, never
  `exit`: an `exit` closes the interactive shell the library was sourced into. Log to
  stderr; stdout carries only the function's result.
- **No `aws ... | jq` as a condition.** Without `pipefail` the pipe returns jq's status, and
  jq succeeds on empty input. Capture the aws output first, then parse it.
- **Build aws commands as arrays** (`cmd=(aws iam ...); "${cmd[@]}"`), not strings for
  `eval`. `XACC --command` is the one deliberate `eval`: it runs what the caller typed.
- **Every bug fix gets a check** in `tests/test_library.sh` (stubbed `aws`) or, for the
  bootstrap flow, `tests/test_bootstrap_floci.sh`.
- The bundled `util/bash_log_library_X.Y.Z.sh` and `util/bash_debug_library_X.Y.Z.sh` are
  copies of the sibling repos' releases, pinned in `packagelock`. Update them by copying a
  release, never by editing them here.
- `compiler.sh` is a compiled copy of the author's bash compiler; keep edits to it minimal.
- A release bumps `./version` and cuts the CHANGELOG's `Unreleased` section, which ends
  with exactly one `Upgrade:` line. Semantic versioning: anything a user can newly do
  bumps the minor.
- Commit subjects are scoped (`lib:`, `bootstrap:`, `tests:`, `ci:`, `docs:`).
  User-visible changes carry `Changelog:` trailers in the final paragraph.
- Never commit real account IDs, ARNs, SSO permission-set ids, emails or hostnames. Use
  the placeholder ids (`111111111111`, `222222222222`, ...) and `example.com`.
