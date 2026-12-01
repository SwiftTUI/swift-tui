#pragma once
#include <stddef.h>
#include <stdint.h>

// The primary terminal owner serializes registration, updates and removal.
// The crash callback may run on any thread, including the updating thread.
void stui_crash_begin_reset(const uint8_t *bytes, size_t length);
void stui_crash_update_reset(const uint8_t *bytes, size_t length);

#ifdef _WIN32
void stui_windows_crash_install(void);
void stui_windows_crash_uninstall(void);
#else
void stui_crash_write_reset(int output_fd);
#endif
