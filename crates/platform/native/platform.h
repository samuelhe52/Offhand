#pragma once
// The Rust side repeats these declarations and constants in src/lib.rs and src/paste.rs.
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
    SI_APP, SI_PROCESS, SI_TITLE, SI_SELECTION, SI_BEFORE, SI_AFTER, SI_BUNDLE_ID,
    SI_WINDOW_CLASS, SI_AUTOMATION_ID
};
enum { SI_DETAILS = 1, SI_SELECTED = 2, SI_LEFT = 4, SI_RIGHT = 8 };
enum { SI_MAX_SELECTION = 6000, SI_MAX_LEFT = 500, SI_MAX_RIGHT = 300 };
typedef struct {
    // -1 unavailable, -2 multiple or indeterminate selections. A start of -1
    // with an end of 0 is one selection at an unknown position (Windows only).
    int64_t start, end, length;
    int32_t editable, secure;   // editable: -1 unknown, 0 no, 1 yes
} SIInfo;
typedef struct { double x, y, width, height; } SIArea;

// Rust copies each UTF-16 slice synchronously, before the provider releases it.
void si_field(void *fields, int32_t key, const uint16_t *text, size_t size);
// With expected != NULL, return NULL before inspecting the text of a different control.
void *si_capture(const void *expected, int32_t flags, SIInfo *info, void *fields);
void si_release(void *focus);

// Gates are synchronous, borrowed only until the native call returns.
bool si_authorize(const void *gate);
void *si_publish(const char *utf8, size_t size, bool protect, const void *gate);
bool si_finish(void *paste, bool restore);
#ifdef __APPLE__
int32_t si_control_settings(void);
bool si_start_command(const void *paste);
int32_t si_read_status(const void *paste); // -1 early or replaced, 0 pending, 1 read
bool si_responsive(const void *paste);
enum { SI_PASTE, SI_APPLE_SCRIPT, SI_TYPE_TEXT, SI_TYPE_KEYS };
int32_t si_send(int32_t method, const char *utf8, size_t size, const void *gate, const void *active);
#else
// What a focused control reveals about itself. src/editable.rs decides.
typedef struct {
    wchar_t process[260], window[256], control[256]; // executable and class names
    int32_t type, readOnly; // UIA control type or 0; ValuePattern or -1
    bool caret, focusable;
} SIControl;
bool si_accepts_text(const SIControl *control);
enum { SI_NOT_SENT, SI_SENT, SI_TIMED_OUT }; // after a timeout, the app may still paste
int32_t si_dispatch(const void *paste, const void *focus, const void *gate);
#endif

bool si_permissions(bool prompt);
void si_bell(void);
void si_ready_sound(void);
bool si_input_muted(const char *uid, size_t size);
bool si_mute(void **changed);
void si_unmute(void *changed);
bool si_area(SIArea *area);
#ifdef __APPLE__
bool si_window_pointer(uintptr_t native_window, double *x, double *y);
void si_set_frame(uintptr_t native_window, SIArea frame);
bool si_running(const char *bundle);
void si_will_terminate(void (*stop)(void));
#else
double si_scale(void);
uintptr_t si_foreground(void);
void si_raise(uintptr_t window, uintptr_t editor);
#endif

#ifdef __cplusplus
}
#endif
