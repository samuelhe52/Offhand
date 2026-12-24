// The C interface of crates/bridge. Text is UTF-8. A function or callback that
// takes `char *` owns it and must release it with oh_free; `const char *` is
// only valid during the call. Callbacks can come from any thread.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    void (*present)(const char *view);
    void (*localize)(bool chinese);
    bool (*copy)(const char *text);
    bool (*open_url)(const char *url);
    bool (*open_path)(const char *path);
    bool (*reveal)(const char *path);
    bool (*opens_at_login)(void);
    bool (*set_open_at_login)(bool on);
} OhShell;

// The native half, once, before any other function. Returns {"chinese","mayHide",
// "startHidden"} or {"error"}.
char *oh_open(const char *folder, OhShell shell);
// Every text of the interface in one language, as {"key":"text"}.
char *oh_strings(bool chinese);
bool oh_in_chinese(void);

// Dart. Events are {"event","payload"}; replies are {"ok"} or {"error"}.
void oh_listen(void (*event)(char *json));
void oh_call(int64_t id, const char *name, const char *args, void (*reply)(int64_t id, char *json));
// The WAV file of one recording, or NULL. Release it with oh_free_bytes.
uint8_t *oh_recording(const char *id, size_t *length);
void oh_free_bytes(uint8_t *bytes, size_t length);
// Writes a problem report. Returns NULL, or what went wrong.
char *oh_report(const uint8_t *report, size_t length, const char *path);
char *oh_report_name(void);
// Colors for {"wave","width","custom"}: {"bars","timer","progress"}.
char *oh_palette(const char *settings);

// The recording panel. It can only control the turn on screen.
void oh_panel(const char *name, const char *args, void (*failed)(char *error));
void oh_place(uintptr_t window, double width, double height);

// Menus: toggle, ask, translate or toggle-default-ai.
void oh_command(const char *action);
void oh_pause_shortcuts(bool paused);

// Ends the current dictation and unloads the speech engine. On Windows the
// process must not exit before this returns; macOS tells the core by itself.
void oh_stop(void);

void oh_free(char *text);

#ifdef __cplusplus
}
#endif
