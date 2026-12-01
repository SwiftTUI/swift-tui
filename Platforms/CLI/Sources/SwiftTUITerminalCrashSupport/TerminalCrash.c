#include "SwiftTUITerminalCrashSupport.h"

#include <stdatomic.h>
#include <string.h>

_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "Crash-path publication requires lock-free integers");

struct reset_bytes {
  size_t length;
  uint8_t bytes[256];
};

static struct reset_bytes resets[2];
static atomic_int active_reset;
static atomic_int crashing;

void stui_crash_update_reset(const uint8_t *bytes, size_t length) {
  // A fatal handler only reads the published slot. Once it starts, no
  // subsequent update can recycle that slot while it is being written out.
  if (atomic_load(&crashing)) return;
  int slot = 1 - atomic_load(&active_reset);
  if (length > sizeof(resets[slot].bytes)) length = sizeof(resets[slot].bytes);
  if (length) memcpy(resets[slot].bytes, bytes, length);
  resets[slot].length = length;
  atomic_store(&active_reset, slot);
}

void stui_crash_begin_reset(const uint8_t *bytes, size_t length) {
  atomic_store(&crashing, 0);
  stui_crash_update_reset(bytes, length);
}

static const struct reset_bytes *crash_reset(void) {
  atomic_store(&crashing, 1);
  return &resets[atomic_load(&active_reset)];
}

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <signal.h>

static HANDLE console_input, console_output;
static DWORD input_mode, output_mode;
static UINT input_code_page, output_code_page;
static LPTOP_LEVEL_EXCEPTION_FILTER previous_filter;
static void (*previous_abort)(int);
static int installed;

static void restore_console(void) {
  const struct reset_bytes *reset = crash_reset();
  DWORD written;
  if (reset->length) WriteFile(console_output, reset->bytes, (DWORD)reset->length, &written, NULL);
  SetConsoleMode(console_input, input_mode);
  SetConsoleMode(console_output, output_mode);
  if (input_code_page) SetConsoleCP(input_code_page);
  if (output_code_page) SetConsoleOutputCP(output_code_page);
}

static LONG WINAPI on_exception(EXCEPTION_POINTERS *exception) {
  restore_console();
  return previous_filter ? previous_filter(exception) : EXCEPTION_CONTINUE_SEARCH;
}

static void on_abort(int sig) {
  restore_console();
  signal(sig, previous_abort == SIG_ERR ? SIG_DFL : previous_abort);
  raise(sig);
}

void stui_windows_crash_install(void) {
  console_input = GetStdHandle(STD_INPUT_HANDLE);
  console_output = GetStdHandle(STD_OUTPUT_HANDLE);
  if (!GetConsoleMode(console_input, &input_mode) || !GetConsoleMode(console_output, &output_mode)) return;
  input_code_page = GetConsoleCP();
  output_code_page = GetConsoleOutputCP();
  stui_crash_begin_reset(NULL, 0);
  previous_filter = SetUnhandledExceptionFilter(on_exception);
  previous_abort = signal(SIGABRT, on_abort);
  installed = 1;
}

void stui_windows_crash_uninstall(void) {
  if (!installed) return;
  SetUnhandledExceptionFilter(previous_filter);
  if (previous_abort != SIG_ERR) signal(SIGABRT, previous_abort);
  installed = 0;
}

#else
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>

void stui_crash_write_reset(int output_fd) {
  const struct reset_bytes *reset = crash_reset();
  if (!reset->length || output_fd < 0) return;
  int flags = fcntl(output_fd, F_GETFL);
  if (flags < 0 || fcntl(output_fd, F_SETFL, flags | O_NONBLOCK) < 0) return;
  size_t offset = 0;
  while (offset < reset->length) {
    ssize_t count = write(output_fd, reset->bytes + offset, reset->length - offset);
    if (count < 0 && errno == EINTR) continue;
    if (count <= 0) break;
    offset += (size_t)count;
  }
  (void)fcntl(output_fd, F_SETFL, flags);
}
#endif
