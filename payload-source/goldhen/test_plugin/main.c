// CyberTime plugin-loading test: built with the unmodified official GoldHEN template Makefile.
// It only shows a notification and leaves /data/cybertime/test-plugin-loaded, so the cashier's
// "device check" can tell whether GoldHEN loads plugins at all on this console.
#include <stdio.h>
#include <stddef.h>
#include <stdint.h>
#include <unistd.h>
#include "plugin_common.h"

attr_public const char *g_pluginName = "cybertime_test";
attr_public const char *g_pluginDesc = "CyberTime plugin loading test";
attr_public const char *g_pluginAuth = "CyberTime";
attr_public uint32_t g_pluginVersion = 0x00000100;

int32_t attr_public plugin_load(int32_t argc, const char* argv[]) {
    FILE *f = fopen("/data/cybertime/test-plugin-loaded", "w");
    if (f) { fprintf(f, "loaded pid %d\n", (int)getpid()); fclose(f); }
    NotifyStatic(TEX_ICON_SYSTEM, "سيبر تايم: اختبار البلجنات نجح - GoldHEN بيشغل البلجنات");
    return 0;
}
int32_t attr_public plugin_unload(int32_t argc, const char* argv[]) { return 0; }
s32 attr_module_hidden module_start(s64 argc, const void *args) { return 0; }
s32 attr_module_hidden module_stop(s64 argc, const void *args) { return 0; }
