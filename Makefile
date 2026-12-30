SHELL := /bin/bash
.DEFAULT_GOAL := check
.SILENT:
.DELETE_ON_ERROR:
# При параллельном запуске две команды Xcode блокируют общую базу сборки.
.NOTPARALLEL:

QUIET := bash quality/quiet.sh
UV := uv run --locked
XCODE := xcodebuild -project Native/PinchFrame.xcodeproj -scheme PinchFrame \
         -derivedDataPath build/DerivedData -destination 'platform=macOS,arch=arm64' \
         -quiet CODE_SIGN_IDENTITY=-

.PHONY: check check-static versions build test test-fast
check: check-static build types test coverage dead

# Всё, чему не нужны сборка и тесты. На GitHub запускается только это.
check-static: versions format lint complexity arch guards baseline dead-python dup workflows secrets

versions:
	test "$$(xcodebuild -version | awk 'NR==1 {print $$2}')" = "$$(cat .xcode-version)" || { echo "Нужен Xcode $$(cat .xcode-version)" >&2; exit 1; }
	test "$$(node -p process.versions.node)" = "$$(cat .node-version)" || { echo "Нужен Node.js $$(cat .node-version)" >&2; exit 1; }
	test "$$($(UV) python -c 'import platform; print(platform.python_version())')" = "$$(cat .python-version)" || { echo "Нужен Python $$(cat .python-version)" >&2; exit 1; }

build:
	$(QUIET) Release $(XCODE) -configuration Release build

test: test-fast
	bash quality/reports.sh

test-fast:
	$(QUIET) Swift $(XCODE) -configuration Debug -enableCodeCoverage YES test
	$(QUIET) Python $(UV) python -m pytest -q -m "not integration" --cov --cov-report=

export PATH := $(CURDIR)/build/bin:$(CURDIR)/quality/js/node_modules/.bin:$(PATH)

.PHONY: setup repository-tools workflows secrets
setup: repository-tools
	bash quality/tools.sh swift
	uv sync --locked
	npm --prefix quality/js ci --ignore-scripts --no-audit --no-fund

repository-tools:
	bash quality/tools.sh git

workflows:
	$(QUIET) actionlint actionlint .github/workflows/*.yml

secrets:
	$(QUIET) Gitleaks gitleaks git --redact --no-banner
	$(QUIET) staged gitleaks git --redact --no-banner --staged

SWIFT_FILES := Native/Sources Native/Tests
.PHONY: fmt format
fmt:
	swift format format --in-place --recursive $(SWIFT_FILES)
	$(UV) ruff check -q --fix-only --unfixable F401 Native
	$(UV) ruff format -q Native

format:
	swift format lint --strict --recursive $(SWIFT_FILES)
	$(UV) ruff format -q --check Native

# До появления origin/main сравниваем с местной историей. Явно заданную базу не подменяем.
BASE ?= $(shell git rev-parse --verify --quiet refs/remotes/origin/main || git rev-parse HEAD)
BASELINE_FILES := .swiftlint-baseline.json .periphery-baseline.json .basedpyright/baseline.json whitelist.py
SWIFTLINT := build/bin/swiftlint lint --quiet --strict --cache-path build/swiftlint

.PHONY: lint types guards baseline check-fast
check-fast: types
	bash quality/check-fast.sh

lint:
	$(SWIFTLINT) --baseline .swiftlint-baseline.json
	$(UV) ruff check -q Native

types:
	$(QUIET) SwiftTests $(XCODE) -configuration Debug -enableCodeCoverage YES build-for-testing
	$(QUIET) basedpyright $(UV) basedpyright

guards:
	$(UV) python scripts/check-suppressions.py

baseline:
	git rev-parse --verify "$(BASE)^{commit}" >/dev/null
	$(UV) python scripts/check-baseline.py --base "$(BASE)" $(BASELINE_FILES)
	bash quality/initial-baseline.sh "$(BASE)" $(BASELINE_FILES)

DOMAIN := Native/Sources/Geometry/*.swift
PERIPHERY := build/bin/periphery scan --project Native/PinchFrame.xcodeproj \
             --schemes PinchFrame --disable-update-check --quiet --relative-results \
             --index-store-path build/DerivedData/Index.noindex/DataStore

.PHONY: complexity arch dead dup
complexity:
	$(SWIFTLINT) --only-rule cyclomatic_complexity
	$(SWIFTLINT) --only-rule function_body_length --baseline .swiftlint-baseline.json
	$(QUIET) complexipy $(UV) complexipy --plain Native

arch:
	$(UV) python quality/layers.py
	$(SWIFTLINT) --only-rule geometry_imports --only-rule geometry_is_pure --only-rule no_commands_or_raw_sql
	xcrun swiftc -swift-version 6 -warnings-as-errors -typecheck -module-cache-path build/modules $(DOMAIN)
	$(UV) ruff check -q --select S102,S307,S602,S603,S604,S605,S606,S607,S608 Native

.PHONY: dead-swift dead-python
dead: dead-python dead-swift

dead-python:
	$(UV) vulture Native $(wildcard whitelist.py) --min-confidence 60

dead-swift: build test
	$(PERIPHERY) --strict --baseline .periphery-baseline.json

dup:
	$(QUIET) jscpd jscpd Native --min-tokens 100 --min-lines 9 --format swift,python \
	    --baseline-from-ref "$(BASE)" --fail-on-empty --fail-on-new-clones

.PHONY: coverage
coverage: test
	$(QUIET) diff-cover bash quality/coverage.sh "$(BASE)" "$(DOMAIN)"

.PHONY: hooks
hooks:
	test "$$(lefthook version)" = 2.2.2 || { echo 'Нужен Lefthook 2.2.2' >&2; exit 1; }
	test "$$(gitleaks version)" = 8.30.1 || { echo 'Нужен Gitleaks 8.30.1' >&2; exit 1; }
	lefthook install

.PHONY: release release-check
release:
	bash scripts/release.sh

release-check:
	bash scripts/release-check.sh

.PHONY: mutation audit check-full
mutation:
	bash quality/mutation.sh

audit:
	$(QUIET) uv-production uv audit --locked --no-dev
	$(QUIET) uv-development uv audit --locked
	$(QUIET) npm npm --prefix quality/js audit

check-full: check mutation audit risks

.PHONY: risks
risks: test
	$(UV) lizard --csv Native/Sources Native/build.py > build/complexity.csv
	$(UV) python scripts/crap.py --complexity build/complexity.csv \
	    --coverage build/swift.info build/coverage.xml --top 20 > build/risks.txt
	echo "CRAP → build/risks.txt"
