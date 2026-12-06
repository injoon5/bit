#include "HotReloadBoot.h"

// Runs when dyld loads the injected dylib, before the app's main. InjectionLite
// starts its own file watcher from an Objective-C +load in the same dylib.
__attribute__((constructor)) static void bit_hotreload_boot(void) {
    bit_hotreload_start();
}
