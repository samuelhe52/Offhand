#pragma once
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
enum { SI_CONSOLE_NO_CARET = -3 };
typedef struct {
    int64_t start, end, length; // -1 unavailable, -2 multiple or indeterminate selections
    int32_t editable, secure;   // editable: -1 unknown, 0 no, 1 yes
} SIInfo;
typedef struct { double x, y, width, height; } SIArea;

// Rust copies each UTF-16 slice synchronously, before the provider releases it.
void si_field(void *fields, int32_t key, const uint16_t *text, size_t size);
// With expected != NULL, return NULL before inspecting the text of a different control.
void *si_capture(const void *expected, int32_t flags, SIInfo *info, void *fields);
void si_release(void *focus);

// Thread-confined lease. Each gate is borrowed only for the duration of
// its native call. Authorize after preflight, never across a clipboard wait.
// A rollback snapshot is mandatory until a command actually dispatches.
void *si_prepare(const void *focus, const char *utf8, size_t size);
bool si_authorize(const void *gate);
bool si_publish(void *paste, const void *gate);
bool si_dispatch(const void *paste, const void *gate);
bool si_finish(void *paste, bool restore);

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
#endif

#ifdef __cplusplus
}
#endif
