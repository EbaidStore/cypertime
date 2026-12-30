# External SDKs are not bundled. Run only with verified, locally installed SDKs.
ifndef OO_PS4_TOOLCHAIN
$(error Set OO_PS4_TOOLCHAIN to OpenOrbis PS4 Toolchain)
endif
ifndef GOLDHEN_SDK
$(error Set GOLDHEN_SDK to the GoldHEN Plugins SDK built with its official Makefile)
endif
ifndef GOLDHEN_REPO
$(error Set GOLDHEN_REPO to the official GoldHEN_Plugins_Repository checkout)
endif
CC=clang
LD=ld.lld
BUILD=../build/ps4/input
CFLAGS=--target=x86_64-pc-freebsd12-elf -std=gnu11 -O2 -fPIC -funwind-tables -D_BSD_SOURCE=1 -D__BSD_VISIBLE=1 -D__PS4__=1 -DOO=1 -D__OPENORBIS__=1 -D__OOPS4__=1 -D__FINAL__=1 -D__USE_PRINTF__ -isysroot "$(OO_PS4_TOOLCHAIN)" -isystem "$(OO_PS4_TOOLCHAIN)/include" -I"$(GOLDHEN_SDK)/include" -I"$(BUILD)" -I"$(GOLDHEN_REPO)/common" -Wall -Werror
LIBS=-lSceUserService -lScePad -lSceVideoOut -lSceLibcInternal -lGoldHEN_Hook -lkernel
.PHONY: all
all: ../build/ps4/cybertime_input.prx
$(BUILD):
	mkdir -p "$@"
$(BUILD)/git_ver.h: | $(BUILD)
	printf '#define GIT_COMMIT "cybertime"\n#define GIT_VER "1.6"\n#define GIT_NUM 16\n#define BUILD_DATE "%s"\n' "$$(date '+%b %d %Y')" > "$@"
$(BUILD)/input.o: cybertime_input.c pad_neutral.h tv_overlay.h ../src/input_gate.h $(BUILD)/git_ver.h | $(BUILD)
	$(CC) $(CFLAGS) -c "$<" -o "$@"
$(BUILD)/controllers.o: controller_count.c | $(BUILD)
	$(CC) $(CFLAGS) -c "$<" -o "$@"
$(BUILD)/overlay.o: tv_overlay.c tv_overlay.h | $(BUILD)
	$(CC) $(CFLAGS) -c "$<" -o "$@"
$(BUILD)/common.o: $(GOLDHEN_REPO)/common/plugin_common.c | $(BUILD)
	$(CC) $(CFLAGS) -c "$<" -o "$@"
$(BUILD)/gate.o: ../src/gate.c ../src/gate.h | $(BUILD)
	$(CC) $(CFLAGS) -c "$<" -o "$@"
$(BUILD)/policy.o: ../src/input_gate.c ../src/input_gate.h | $(BUILD)
	$(CC) $(CFLAGS) -c "$<" -o "$@"
../build/ps4/cybertime_input.prx: $(BUILD)/input.o $(BUILD)/controllers.o $(BUILD)/policy.o $(BUILD)/gate.o $(BUILD)/overlay.o $(BUILD)/common.o
	$(LD) -m elf_x86_64 -pie --script "$(OO_PS4_TOOLCHAIN)/link.x" -e _init --eh-frame-hdr "$(GOLDHEN_SDK)/build/crtprx.o" $^ -L"$(OO_PS4_TOOLCHAIN)/lib" -L"$(GOLDHEN_SDK)" $(LIBS) -o "$(BUILD)/cybertime_input.elf"
	"$(OO_PS4_TOOLCHAIN)/bin/linux/create-fself" -in="$(BUILD)/cybertime_input.elf" -out="$(BUILD)/cybertime_input.oelf" --lib="$@" --paid 0x3800000000000011
