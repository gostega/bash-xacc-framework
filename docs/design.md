# Design notes

## Decisions

- **Two hops, central then child.** Admins are trusted once, by the central role. Each
  child role trusts only the central role. Adding an admin touches one account; adding an
  account touches that account and one policy on the central role.
- **The central role is assumed in the caller's shell; child roles in subshells.** `XACC`
  exports the central role's credentials into the shell it runs in, so a loop over many
  accounts assumes it once. Each child role is assumed inside `$( )`, so it can never
  replace the central role. `AssumeRole` recognises an already-assumed role by comparing
  account and role name, since `get-caller-identity` reports a session ARN
  (`arn:aws:sts::…:assumed-role/NAME/SESSION`), never the role ARN it was asked for.
- **One file to distribute.** `compiler.sh` concatenates the log, debug and helper
  libraries with the roles functions into `xacc_library.sh`. It isn't committed; the
  release workflow builds it, so the file attached to a release always matches its tag.
- **The bundled log and debug libraries are pinned copies** of their own repos' releases
  ([bash-log-library](https://github.com/gostega/bash-log-library),
  [bash-debug-library](https://github.com/gostega/bash-debug-library)), versioned by
  filename and named in `packagelock`.
- **Integration testing against an emulator.** `tests/test_bootstrap_floci.sh` runs the
  whole bootstrap against a pinned Floci container, switching "accounts" by setting a
  12-digit `AWS_ACCESS_KEY_ID`. Floci doesn't enforce IAM, so it proves the plumbing,
  not the permissions. Where AWS would reject something Floci accepts (a malformed
  principal, say), the test checks the shape of what was written instead.
- **Skipped is not passed.** A test that can't run here exits 77, and `run-tests.sh`
  reports it as skipped.

## Where this repo departs from the author's usual conventions

- **Version stamp.** A sourced library has no UI. The compiled file carries
  `COMPILED_VERSION` and the commit; `bootstrap.sh --version` prints `./version`. Neither
  comes from `git describe`, because the version must be readable from a copied file with
  no git repository around it. `make release` refuses unless the tag on HEAD matches
  `./version`.
- **No dev port and no dev-publish.** There is nothing to serve.
- **The backlog symlink isn't committed.** This repo is public, so a link into the
  author's notes would be broken for every other reader.
- **History starts at v1.9.0.** Code up to v1.8.1 (June 2023) is the author's pre-AI
  work, but its commits aren't published; v1.9.0 (June 2026) is the first commit, and
  later commits are AI-assisted. The README's History section says so, and the
  CHANGELOG keeps the version history from 1.0 onward. That history is frozen from the
  public release on.
