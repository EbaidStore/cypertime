CC ?= cc
CFLAGS ?= -O2 -g
WARN = -std=c11 -Wall -Wextra -Werror
SOURCES = src/main.c src/core.c src/json.c src/http.c src/platform.c src/gate.c src/input_gate.c src/freeze_ps5.c
.PHONY: all test clean
all: build/playtime-guard-linux-test build/freeze-probe build/input-probe
build/playtime-guard-linux-test: $(SOURCES) src/core.h src/json.h src/http.h src/gate.h src/input_gate.h src/freeze.h
	mkdir -p build
	$(CC) $(CFLAGS) $(WARN) $(SOURCES) -o $@
build/core-test: tests/core_test.c src/core.c src/core.h
	mkdir -p build
	$(CC) $(CFLAGS) $(WARN) -Isrc tests/core_test.c src/core.c -o $@
build/freeze-probe: plugin/freeze_probe.c plugin/game_freeze.c plugin/game_freeze.h src/gate.c src/gate.h
	mkdir -p build
	$(CC) $(CFLAGS) $(WARN) plugin/freeze_probe.c plugin/game_freeze.c src/gate.c -o $@
build/input-probe: tests/input_probe.c src/input_gate.c src/gate.c src/gate.h src/input_gate.h goldhen/pad_neutral.h
	mkdir -p build
	$(CC) $(CFLAGS) $(WARN) -Isrc tests/input_probe.c src/input_gate.c src/gate.c -o $@
test: all build/core-test
	./build/core-test
	python3 tests/integration.py
	python3 tests/freeze_integration.py
	python3 tests/input_integration.py
clean:
	rm -rf build
