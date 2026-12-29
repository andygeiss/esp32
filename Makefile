# Copied from the baseline (stack/makefile.md). MAIN and clean follow its rule 5
# for a single-binary CLI. firmware and flash are rule-3 targets, with the two
# variables they need; override those on the command line, for example
# make firmware TARGET=esp32s3

# The main package: this module ships one binary, so it sits at the root.
MAIN = .

# The chip the firmware is built for. The classic ESP32 unless you say so.
TARGET = esp32

# The tool that turns the controller into an Arduino sketch. Pinned like a
# dependency rather than floated like a linter: its output is the firmware.
TRANSPILER = github.com/andygeiss/esp32-transpiler@v0.3.1

# Targets are alphabetical, so the default is named rather than first.
PKG = ./...
.DEFAULT_GOAL = check
.PHONY: build check ci ci-full ci-plan clean firmware flash fmt run test

# Release-shaped local binary in bin/ (go build creates the directory).
build:
	CGO_ENABLED=0 go build -trimpath -o bin/ $(MAIN)

# Default. Every gate, in this order (operations/ci.md), against the working
# tree. Run before every commit.
check:
	test -z "$$(gofmt -l .)" || (gofmt -l . && exit 1)
	go vet ./...
	go fix -diff ./...
	go run honnef.co/go/tools/cmd/staticcheck@latest ./...
	go run golang.org/x/vuln/cmd/govulncheck@latest ./...
	go mod tidy -diff
	go run ./scripts/testscope.go test
	CGO_ENABLED=0 go build -trimpath ./...

# Record the tested commit only after the entire archive passes.
ci ci-full:
	@set -eu; h=$$(git rev-parse HEAD); t=$$(mktemp); d=$$(mktemp -d); trap 'rm -rf "$$t" "$$d"' EXIT; \
	git archive -o "$$t" "$$h"; tar -xf "$$t" -C "$$d"; go -C "$$d" version; \
	$(MAKE) -C "$$d" check TEST_REPO="$(CURDIR)" TEST_HEAD="$$h" TEST_SCOPE="$@" TEST_RESULT="$$t"; \
	TEST_REPO="$(CURDIR)" go -C "$$d" run ./scripts/testscope.go record "$$h" "$$t"

ci-plan:
	go run ./scripts/testscope.go plan

clean:
	rm -rf bin/ esp32 firmware/build firmware/main/controller.ino

# Transpiles the controller into an Arduino sketch, then builds the image the
# board runs. Needs ESP-IDF exported into the shell first
# (. ~/esp/esp-idf/export.sh). Deliberately not part of check: that has to stay
# runnable on a Mac with nothing on it but Homebrew.
firmware:
	go run $(TRANSPILER) -source internal/device/controller.go -target firmware/main/controller.ino
	idf.py -C firmware -DIDF_TARGET=$(TARGET) build

# The image onto the board, then its log. Ctrl-] leaves the monitor.
flash:
	idf.py -C firmware -DIDF_TARGET=$(TARGET) flash monitor

# goimports first: go fix type-checks, so a missing import would stop the
# recipe before goimports could add it. go fix manages the imports its own
# rewrites need.
fmt:
	go run golang.org/x/tools/cmd/goimports@latest -w .
	go fix ./...

# Loads .env when it is there, so a local start is one command. Only run:
# check and test MUST NOT depend on a developer's machine (rule 6). One shell
# line, because each recipe line gets its own shell.
run:
	set -a; if [ -f .env ]; then . ./.env; fi; set +a; go run $(MAIN)

# The inner loop.
test:
	go test -race -shuffle=on $(PKG)
