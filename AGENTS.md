# Repository Guidelines

## Project Structure

`up.sh` creates a network namespace and veth pair, loads Jool, and applies optional host rules. `down.sh` tears down the instance. Keep shared configuration, validation, and naming logic in `common.sh`.

The Makefile renders `jool-netns@.service.in` into a systemd template. Document configuration changes in both `jool-netns.env.example` and `README.md`. Debian packaging lives in `debian/`, and GitHub Actions builds and publishes packages through `.github/workflows/`.

## Build, Test, and Development Commands

The shell scripts require no compilation.

- `make test` runs the Bats suite with mocked network commands.
- `make install DESTDIR="$(mktemp -d)"` stages the scripts, unit, and example configuration in a temporary directory.
- `dpkg-buildpackage -us -uc -b` builds an unsigned Debian binary package.

For a live test, use a disposable Linux host with Jool installed and root privileges. Set `JOOL_MODE` (`nat64` or `siit`) and `JOOL_CONFIG` in a trusted `/etc/jool-netns/example.env`. The scripts source this file as shell code. Run `./up.sh example`, then `./down.sh example`. Host forwarding changes persist after teardown.

## Coding Style and Naming

Use POSIX `/bin/sh` for runtime scripts, two-space indentation, and quoted variable expansions. Keep `set -eu` in both entry points. Use lowercase snake_case for functions and state flags, and uppercase names for configuration keys. Keep ShellCheck suppressions local to the affected command.

## Testing Guidelines

Add regression tests for non-trivial fixes. Prefer extending existing tests when practical. Avoid redundant coverage.

For startup changes, use `tests/up.bats` and name each `@test` after the expected behavior. Run `bats tests/up.bats` to target that file. Use `tests/mock-command` and `FAIL_AT` to simulate failures. Assert the exit status and inspect the command trace to verify rollback removes only resources created by that invocation.

## Commits and Pull Requests

Start commit subjects with a type and optional scope, then use an imperative verb. For example, `fix(nft): normalize fractional traffic rates`.

In pull requests, describe the behavior change, link relevant issues, and list checks run. Mention any integration tests you skipped and why.
