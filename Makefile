# Same targets as every other repo of mine: build, test, lint, run.
# The library is sourced, so "build" is a syntax check of every script plus the
# compiled single-file library (xacc_library.sh) that releases ship.

SHELLCHECK_VERSION := v0.10.0
SH_FILES := $(shell git ls-files '*.sh') $(shell git ls-files --others --exclude-standard '*.sh')

.PHONY: build test lint run release changelog

build:
	@for f in $(SH_FILES); do bash -n "$$f" || exit 1; done
	@echo "build: $(words $(SH_FILES)) scripts parse"
	@bash compiler.sh >/dev/null && echo "build: xacc_library.sh v$$(cat version)"

test:
	@bash run-tests.sh

# Warnings and errors only: newer shellcheck flags every function in a sourced
# library as unreachable (SC2317 notes). Pinned, so the result doesn't drift.
lint:
	@if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then \
		docker run --rm -v "$(CURDIR):/mnt" -w /mnt koalaman/shellcheck:$(SHELLCHECK_VERSION) --severity=warning $(SH_FILES) usage; \
	else \
		shellcheck --severity=warning $(SH_FILES) usage; \
	fi
	@echo "lint: clean"

run:
	@bash bootstrap.sh --help

# What CI attaches to a GitHub release. Refuses unless HEAD carries the tag
# matching ./version, so the file's stamp and the release can't disagree.
release: build
	@tag=$$(git describe --tags --exact-match --match 'v*' 2>/dev/null); \
	if [ "$$tag" != "v$$(cat version)" ]; then \
		echo "release: HEAD is tagged '$$tag' but ./version says $$(cat version)"; exit 1; \
	fi
	@echo "release: xacc_library.sh for $$(git describe --tags --exact-match)"

changelog:
	@helper=$$HOME/.claude/skills/james-dev-conventions/helpers/changelog.sh; \
	if [ -f "$$helper" ]; then bash "$$helper"; \
	else git shortlog --group=trailer:changelog --format=reference "$$(git describe --tags --abbrev=0)..HEAD"; fi
