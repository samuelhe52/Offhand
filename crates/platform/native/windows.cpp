#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include "platform.h"
#include <windows.h>
#include <ole2.h>
#include <endpointvolume.h>
#include <mmdeviceapi.h>
#include <mmsystem.h>
#include <shellscalingapi.h>
#include <shlwapi.h>
#include <uiautomation.h>
#include <wrl/client.h>
#include <climits>
#include <cwchar>
#include <memory>
#include <new>

using Microsoft::WRL::ComPtr;

namespace {
struct Apartment {
    HRESULT status = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    ~Apartment() { if (SUCCEEDED(status)) CoUninitialize(); }
    bool available() const { return SUCCEEDED(status) || status == RPC_E_CHANGED_MODE; }
};

void field(void *output, int key, const wchar_t *text, size_t size) {
    static_assert(sizeof(wchar_t) == sizeof(uint16_t));
    si_field(output, key, reinterpret_cast<const uint16_t *>(text), size);
}

struct Window {
    DWORD pid = 0;
    HWND root = nullptr, focus = nullptr;
    HWND control = nullptr; // focus, or root when the app reports no focused child
    bool direct = false, console = false, shiftPaste = false;

    bool current() const {
        if (!root || GetForegroundWindow() != root) return false;
        DWORD owner = 0;
        GUITHREADINFO gui{};
        gui.cbSize = sizeof(gui);
        DWORD thread = GetWindowThreadProcessId(root, &owner);
        return owner == pid && thread && GetGUIThreadInfo(thread, &gui) &&
            gui.hwndFocus == focus && !(gui.flags & (GUI_INMENUMODE | GUI_POPUPMENUMODE |
            GUI_SYSTEMMENUMODE | GUI_INMOVESIZE)) && IsWindowVisible(control) && IsWindowEnabled(control);
    }
    // WebView2 and UWP apps show another process's control inside their window.
    bool hosts(DWORD process) const {
        DWORD owner = 0;
        GetWindowThreadProcessId(control, &owner);
        if (process == pid || process == owner) return true;
        HWND core = FindWindowExW(root, nullptr, L"Windows.UI.Core.CoreWindow", nullptr);
        return core && GetWindowThreadProcessId(core, &owner) && process == owner;
    }
};

struct Identity {
    Window window;
    // UI Automation runtime IDs are arrays of integers, not apartment-bound interfaces.
    SAFEARRAY *runtime = nullptr;
    // Chromium builds its element tree only once it is first asked, so the first
    // dictation may find just a window or pane. The focused HWND identifies that.
    bool precise = false;
    ~Identity() { if (runtime) SafeArrayDestroy(runtime); }

    bool matches(IUIAutomation *automation, SAFEARRAY *other) const {
        BOOL same = FALSE;
        return runtime && other && SUCCEEDED(automation->CompareRuntimeIds(runtime, other, &same)) && same;
    }
};

void processName(DWORD pid, wchar_t (&name)[260]) {
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!process) return;
    wchar_t path[2048];
    DWORD length = ARRAYSIZE(path);
    if (QueryFullProcessImageNameW(process, 0, path, &length)) {
        const wchar_t *separator = wcsrchr(path, L'\\');
        lstrcpynW(name, separator ? separator + 1 : path, ARRAYSIZE(name));
    }
    CloseHandle(process);
}

void details(const Window &window, const wchar_t *name, bool secure, void *fields) {
    const wchar_t *dot = wcsrchr(name, L'.');
    field(fields, SI_PROCESS, name, wcslen(name));
    field(fields, SI_APP, name, dot ? dot - name : wcslen(name));
    if (!secure && (window.root != window.control ||
        (!window.direct && (GetWindowLongPtrW(window.root, GWL_STYLE) & WS_CAPTION)))) {
        wchar_t title[2048];
        int length = GetWindowTextW(window.root, title, ARRAYSIZE(title));
        if (length > 0) field(fields, SI_TITLE, title, length);
    }
}

using Range = IUIAutomationTextRange;
constexpr auto start = TextPatternRangeEndpoint_Start;
constexpr auto end = TextPatternRangeEndpoint_End;

// Compute positions by moving a cloned endpoint, never by retrieving a document
// prefix. Verify that the provider really traversed all the way to the beginning.
// Chromium walks one character at a time on its UI thread, so a long page has
// to go without a position.
constexpr int REACH = 10000;
int64_t offset(Range *range, TextPatternRangeEndpoint endpoint, Range *document) {
    ComPtr<Range> copy;
    int moved = 0, delta = 0;
    if (FAILED(range->Clone(&copy)) || !copy ||
        FAILED(copy->MoveEndpointByUnit(endpoint, TextUnit_Character, -REACH, &moved)) ||
        FAILED(copy->CompareEndpoints(endpoint, document, start, &delta)) || delta != 0) return -1;
    return -static_cast<int64_t>(moved);
}

bool readText(Range *range, int key, int limit, void *fields) {
    BSTR text = nullptr;
    bool complete = false;
    if (SUCCEEDED(range->GetText(limit, &text)) && text) {
        UINT size = SysStringLen(text);
        // UIA may count a surrogate pair as one TextUnit. At exactly the
        // GetText ceiling we cannot prove the selected string was complete.
        complete = size < static_cast<UINT>(limit) ||
            (key != SI_SELECTION && size == static_cast<UINT>(limit));
        if (complete) field(fields, key, text, size);
    }
    SysFreeString(text);
    return complete;
}

void around(Range *selection, bool left, void *fields) {
    const auto edge = left ? start : end;
    const auto moving = left ? end : start;
    const int distance = left ? -SI_MAX_LEFT : SI_MAX_RIGHT;
    ComPtr<Range> nearby;
    int moved = 0;
    if (SUCCEEDED(selection->Clone(&nearby)) && nearby &&
        SUCCEEDED(nearby->MoveEndpointByRange(moving, selection, edge)) &&
        SUCCEEDED(nearby->MoveEndpointByUnit(edge, TextUnit_Character, distance, &moved)) && moved) {
        readText(nearby.Get(), left ? SI_BEFORE : SI_AFTER, left ? SI_MAX_LEFT : SI_MAX_RIGHT, fields);
    }
}

// Returns false if this element has no selection or caret to offer.
bool inspectText(IUIAutomationElement *element, int flags, SIInfo *info, void *fields) {
    ComPtr<IUIAutomationTextPattern> pattern;
    ComPtr<IUIAutomationTextRangeArray> ranges;
    ComPtr<Range> selected, document;
    int count = 0, extent = 0;
    if (FAILED(element->GetCurrentPatternAs(UIA_TextPatternId, IID_PPV_ARGS(&pattern))) || !pattern) return false;
    if (SUCCEEDED(pattern->GetSelection(&ranges)) && ranges) ranges->get_Length(&count);
    if (count > 0) ranges->GetElement(0, &selected);
    else {
        // Some providers report a bare caret only through the newer pattern.
        ComPtr<IUIAutomationTextPattern2> caret;
        BOOL active = FALSE;
        if (FAILED(element->GetCurrentPatternAs(UIA_TextPattern2Id, IID_PPV_ARGS(&caret))) || !caret ||
            FAILED(caret->GetCaretRange(&active, &selected)) || !active || !selected) return false;
    }
    if (count > 1 || !selected || FAILED(selected->CompareEndpoints(start, selected.Get(), end, &extent))) {
        info->start = info->end = -2;
        return true;
    }
    VARIANT readOnly;
    VariantInit(&readOnly);
    if (SUCCEEDED(selected->GetAttributeValue(UIA_IsReadOnlyAttributeId, &readOnly)) &&
        readOnly.vt == VT_BOOL && readOnly.boolVal != VARIANT_FALSE) info->editable = 0;
    VariantClear(&readOnly);
    if (SUCCEEDED(pattern->get_DocumentRange(&document)) && document) {
        info->start = offset(selected.Get(), start, document.Get());
        info->end = extent ? offset(selected.Get(), end, document.Get()) : info->start;
    }
    if (info->start < 0 || info->end - info->start < (extent ? 1 : 0)) {
        // Without a position, still tell a selection from a bare caret.
        info->start = -1;
        info->end = extent ? 0 : -1;
    }
    if ((flags & SI_SELECTED) && extent && !readText(selected.Get(), SI_SELECTION, SI_MAX_SELECTION, fields) &&
        info->start < 0) info->start = info->end = -2;
    if (flags & SI_LEFT) around(selected.Get(), true, fields);
    if (flags & SI_RIGHT) around(selected.Get(), false, fields);
    return true;
}

// Classic edit controls can expose reliable offsets even when no UIA provider
// implements TextPattern. EM_GETSEL's packed return is invalid above 65535.
void classicRange(HWND edit, SIInfo *info) {
    DWORD_PTR result = 0;
    if (SendMessageTimeoutW(edit, EM_GETSEL, 0, 0, SMTO_ABORTIFHUNG | SMTO_BLOCK, 120, &result)) {
        if (static_cast<DWORD>(result) == MAXDWORD) return;
        info->start = LOWORD(result);
        info->end = HIWORD(result);
        if (SendMessageTimeoutW(edit, WM_GETTEXTLENGTH, 0, 0, SMTO_ABORTIFHUNG | SMTO_BLOCK, 120, &result))
            info->length = static_cast<int64_t>(result);
    }
}

bool inspect(Identity &id, const Identity *expected, SIControl &control,
             int flags, SIInfo *info, void *fields) {
    Window &win = id.window;
    GetClassNameW(win.control, control.control, ARRAYSIZE(control.control));
    // Toolkits wrap these classes under longer names, such as WindowsForms10.EDIT.
    win.direct = StrStrIW(control.control, L"edit") || StrStrIW(control.control, L"scintilla");
    win.shiftPaste = !_wcsicmp(control.window, L"CASCADIA_HOSTING_WINDOW_CLASS");
    win.console = win.control == win.root && !_wcsicmp(control.window, L"ConsoleWindowClass");
    if (win.direct) {
        LONG_PTR style = GetWindowLongPtrW(win.control, GWL_STYLE);
        info->secure = (style & ES_PASSWORD) != 0;
        if (style & (ES_PASSWORD | ES_READONLY | WS_DISABLED)) info->editable = 0;
        if (info->secure) return true;
    }

    Apartment apartment;
    ComPtr<IUIAutomation> automation;
    ComPtr<IUIAutomationElement> element;
    BOOL password = FALSE, enabled = FALSE, focusable = FALSE;
    int pid = 0;
    if (apartment.available() && SUCCEEDED(CoCreateInstance(__uuidof(CUIAutomation), nullptr,
        CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&automation))) &&
        SUCCEEDED(automation->GetFocusedElement(&element)) && element &&
        SUCCEEDED(element->get_CurrentProcessId(&pid)) && win.hosts(static_cast<DWORD>(pid)) &&
        SUCCEEDED(element->GetRuntimeId(&id.runtime)) && id.runtime) {
        if (expected && expected->precise && !expected->matches(automation.Get(), id.runtime)) return false;
        if (FAILED(element->get_CurrentIsPassword(&password)) || password ||
            FAILED(element->get_CurrentIsEnabled(&enabled)) || !enabled ||
            FAILED(element->get_CurrentControlType(&control.type))) {
            info->editable = 0;
            info->secure = password;
            return true;
        }
        UIA_HWND host = nullptr;
        id.precise = control.type != UIA_PaneControlTypeId && control.type != UIA_WindowControlTypeId &&
            (FAILED(element->get_CurrentNativeWindowHandle(&host)) || !host);
        if (flags & SI_DETAILS) {
            // The stable control ID is metadata. Never fall back to Name or Value.
            BSTR controlId = nullptr;
            if (SUCCEEDED(element->get_CurrentAutomationId(&controlId)) && controlId) {
                UINT size = SysStringLen(controlId);
                if (size <= 2048) field(fields, SI_AUTOMATION_ID, controlId, size);
            }
            SysFreeString(controlId);
        }
        control.focusable = SUCCEEDED(element->get_CurrentIsKeyboardFocusable(&focusable)) && focusable;
        ComPtr<IUIAutomationValuePattern> value;
        BOOL readOnly = FALSE;
        if (SUCCEEDED(element->GetCurrentPatternAs(UIA_ValuePatternId, IID_PPV_ARGS(&value))) && value)
            control.readOnly = SUCCEEDED(value->get_CurrentIsReadOnly(&readOnly)) && readOnly;
        if (info->editable < 0) info->editable = si_accepts_text(&control);

        // Chromium and Office often keep the caret on an enclosing document.
        ComPtr<IUIAutomationTreeWalker> walker;
        automation->get_RawViewWalker(&walker);
        const int editable = info->editable;
        bool found = inspectText(element.Get(), flags, info, fields);
        for (int depth = 0; !found && walker && depth < 4; ++depth) {
            ComPtr<IUIAutomationElement> parent;
            if (FAILED(walker->GetParentElement(element.Get(), &parent)) || !parent) break;
            element = parent;
            found = inspectText(element.Get(), flags, info, fields);
        }
        if ((win.console || win.shiftPaste) && control.type != UIA_EditControlTypeId) {
            // The screen of a terminal is read-only, and its cursor moves with
            // any output. Neither says anything about where a paste would go.
            info->editable = editable;
            info->start = info->end = -1;
        } else if (!found && value && !readOnly && (flags & SI_LEFT)) {
            // A plain field without a caret. Its text ends where dictation usually starts.
            BSTR text = nullptr;
            if (SUCCEEDED(value->get_CurrentValue(&text)) && text) {
                UINT size = SysStringLen(text), tail = size < SI_MAX_LEFT ? size : SI_MAX_LEFT;
                field(fields, SI_BEFORE, text + size - tail, tail);
            }
            SysFreeString(text);
        }
    } else {
        if (expected && expected->precise) return false;
        if (info->editable < 0) info->editable = si_accepts_text(&control);
    }
    if (win.direct && info->start == -1) classicRange(win.control, info);
    return true;
}
} // namespace

void *si_capture(const void *prior, int32_t flags, SIInfo *info, void *fields) {
    const auto *expected = static_cast<const Identity *>(prior);
    std::unique_ptr<Identity> id(new (std::nothrow) Identity);
    if (!id) return nullptr;
    Window &win = id->window;
    win.root = GetForegroundWindow();
    if (!win.root) return nullptr;
    DWORD thread = GetWindowThreadProcessId(win.root, &win.pid);
    GUITHREADINFO gui{};
    gui.cbSize = sizeof(gui);
    if (!thread || !GetGUIThreadInfo(thread, &gui)) return nullptr;
    win.focus = gui.hwndFocus;
    win.control = win.focus ? win.focus : win.root;
    if (expected && (expected->window.root != win.root || expected->window.focus != win.focus ||
                     expected->window.pid != win.pid)) return nullptr;
    SIControl control{};
    control.readOnly = -1;
    control.caret = gui.hwndCaret &&
        (gui.rcCaret.right > gui.rcCaret.left || gui.rcCaret.bottom > gui.rcCaret.top);
    processName(win.pid, control.process);
    int length = GetClassNameW(win.root, control.window, ARRAYSIZE(control.window));
    if (!win.current()) info->editable = 0;
    else if (!inspect(*id, expected, control, flags, info, fields)) return nullptr;
    if (flags & SI_DETAILS) {
        if (!info->secure && length > 0) field(fields, SI_WINDOW_CLASS, control.window, length);
        details(win, control.process, info->secure != 0, fields);
    }
    return id.release();
}

void si_release(void *id) { delete static_cast<Identity *>(id); }

namespace {
struct LockedClipboard {
    bool locked = false;
    explicit LockedClipboard(HWND owner) {
        for (int i = 0; i < 12; ++i) {
            if (i) Sleep(10);
            if (OpenClipboard(owner)) { locked = true; break; }
        }
    }
    ~LockedClipboard() { if (locked) CloseClipboard(); }
};

struct Format {
    UINT type = 0;
    HANDLE data = nullptr;

    // Display variants have the same handle layout, but OleDuplicateData
    // only special-cases the ordinary formats.
    CLIPFORMAT storageType() const {
        switch (type) {
        case CF_DSPBITMAP: return CF_BITMAP;
        case CF_DSPMETAFILEPICT: return CF_METAFILEPICT;
        case CF_DSPENHMETAFILE: return CF_ENHMETAFILE;
        default: return static_cast<CLIPFORMAT>(type);
        }
    }
    ~Format() {
        if (!data) return;
        switch (storageType()) {
        case CF_BITMAP: case CF_PALETTE: DeleteObject(data); return;
        case CF_ENHMETAFILE: DeleteEnhMetaFile(static_cast<HENHMETAFILE>(data)); return;
        case CF_METAFILEPICT: {
            // The HGLOBAL owns a nested HMETAFILE.
            STGMEDIUM medium{};
            medium.tymed = TYMED_MFPICT;
            medium.hMetaFilePict = static_cast<HMETAFILEPICT>(data);
            ReleaseStgMedium(&medium);
            return;
        }
        default: GlobalFree(data);
        }
    }
    bool duplicate(UINT format, size_t &budget) {
        // These formats require the original owner's display or cleanup code.
        if (format == CF_OWNERDISPLAY || (format >= CF_PRIVATEFIRST && format <= CF_PRIVATELAST) ||
            (format >= CF_GDIOBJFIRST && format <= CF_GDIOBJLAST)) return false;
        HANDLE source = GetClipboardData(format);
        if (!source) return false;
        type = format;
        CLIPFORMAT kind = storageType();
        if (kind == CF_METAFILEPICT && GlobalSize(source) < sizeof(METAFILEPICT)) return false;
        if (kind != CF_BITMAP && kind != CF_PALETTE && kind != CF_ENHMETAFILE) {
            size_t size = GlobalSize(source);
            if (size > budget) return false;
            budget -= size;
        }
        HANDLE copy = kind == CF_ENHMETAFILE
            ? CopyEnhMetaFileW(static_cast<HENHMETAFILE>(source), nullptr)
            : OleDuplicateData(source, kind, GMEM_MOVEABLE);
        if (!copy || copy == source) return false;
        data = copy;
        return true;
    }
    bool publish() {
        if (!SetClipboardData(type, data)) return false;
        data = nullptr;
        return true;
    }
};

// Neither a dictation nor content put back after one belongs in clipboard
// history or sync.
struct Exclusion {
    Format formats[4];

    bool create() {
        const wchar_t *names[] = {L"CanIncludeInClipboardHistory", L"CanUploadToCloudClipboard",
            L"ExcludeClipboardContentFromMonitorProcessing", L"Clipboard Viewer Ignore"};
        for (int i = 0; i < 4; ++i) {
            formats[i].type = RegisterClipboardFormatW(names[i]);
            formats[i].data = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, sizeof(DWORD));
            if (!formats[i].type || !formats[i].data) return false;
        }
        return true;
    }
    bool publish() {
        for (auto &format : formats) if (!format.publish()) return false;
        return true;
    }
};

// Windows drops keys sent to an elevated window without reporting it.
bool elevated(HANDLE process) {
    HANDLE token = nullptr;
    TOKEN_ELEVATION state{};
    DWORD size = 0;
    if (!OpenProcessToken(process, TOKEN_QUERY, &token)) return GetLastError() == ERROR_ACCESS_DENIED;
    bool known = GetTokenInformation(token, TokenElevation, &state, sizeof(state), &size);
    CloseHandle(token);
    return known && state.TokenIsElevated;
}

bool reachable(DWORD pid) {
    if (elevated(GetCurrentProcess())) return true;
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!process) return GetLastError() != ERROR_ACCESS_DENIED;
    bool blocked = elevated(process);
    CloseHandle(process);
    return !blocked;
}

struct Paste {
    HWND owner = CreateWindowExW(0, L"STATIC", L"", 0, 0, 0, 0, 0, HWND_MESSAGE,
                                  nullptr, GetModuleHandleW(nullptr), nullptr);
    DWORD generation = 0;
    int savedCount = -1; // An empty clipboard (zero formats) is restorable.
    std::unique_ptr<Format[]> saved;
    ~Paste() { if (owner) DestroyWindow(owner); }

    // Keep the clipboard open through publication, but retain only a complete
    // snapshot. A failed read must not prevent copying the transcript, and nor
    // may a program such as Excel that renders dozens of formats on request.
    void snapshot() {
        const ULONGLONG started = GetTickCount64();
        size_t budget = 256 * 1024 * 1024; // a 5K screenshot needs over 100 MB
        SetLastError(ERROR_SUCCESS);
        int total = CountClipboardFormats();
        if (!total && GetLastError() != ERROR_SUCCESS) return;
        std::unique_ptr<Format[]> formats;
        if (total) {
            formats.reset(new (std::nothrow) Format[total]);
            if (!formats) return;
        }
        UINT type = 0;
        for (int i = 0; i < total; ++i) {
            type = EnumClipboardFormats(type);
            if (!type || GetTickCount64() - started > 500 || !formats[i].duplicate(type, budget)) return;
        }
        SetLastError(ERROR_SUCCESS);
        if (EnumClipboardFormats(type) || GetLastError() != ERROR_SUCCESS) return;
        saved.swap(formats);
        savedCount = total;
    }

    bool owns() const {
        return GetClipboardOwner() == owner && generation == GetClipboardSequenceNumber();
    }
    static bool canSend(const Window &window) {
        if (!window.current()) return false;
        if (window.direct)
            return !(GetWindowLongPtrW(window.control, GWL_STYLE) & (ES_PASSWORD | ES_READONLY));
        return window.console || reachable(window.pid);
    }
};

bool encode(Format &text, const char *utf8, size_t size) {
    if (size > INT_MAX) return false;
    int length = static_cast<int>(size);
    int units = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8, length, nullptr, 0);
    if (!units) return false;
    size_t extra = 0;
    for (int i = 0; i < length; ++i) if (utf8[i] == '\n' && (!i || utf8[i-1] != '\r')) ++extra;
    text.type = CF_UNICODETEXT;
    text.data = GlobalAlloc(GMEM_MOVEABLE, (units + extra + 1) * sizeof(wchar_t));
    if (!text.data) return false;
    auto *out = static_cast<wchar_t *>(GlobalLock(text.data));
    if (!out) return false;
    int written = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8, length, out, units);
    if (written == units) {
        size_t cursor = units + extra;
        out[cursor] = L'\0';
        for (int i = units - 1; i >= 0 && cursor > static_cast<size_t>(i+1); --i) {
            out[--cursor] = out[i];
            if (out[i] == L'\n' && (!i || out[i-1] != L'\r')) out[--cursor] = L'\r';
        }
    }
    GlobalUnlock(text.data);
    return written == units;
}
} // namespace

void *si_publish(const char *utf8, size_t size, bool protect, const void *gate) {
    DWORD original = GetClipboardSequenceNumber();
    std::unique_ptr<Paste> paste(new (std::nothrow) Paste);
    Format text;
    Exclusion exclusion;
    if (!paste || !paste->owner || !encode(text, utf8, size) || !exclusion.create()) return nullptr;
    {
        LockedClipboard access(paste->owner);
        if (!access.locked || GetClipboardSequenceNumber() != original) return nullptr;
        if (protect) paste->snapshot();
        if (!si_authorize(gate) || !EmptyClipboard()) return nullptr;
        if (!exclusion.publish() || !text.publish()) return nullptr;
    }
    // Closing can add converted formats and advance the number again. A writer
    // that got in since has also taken ownership, which owns() checks.
    paste->generation = GetClipboardSequenceNumber();
    return paste.release();
}

int32_t si_dispatch(const void *lease, const void *identity, const void *gate) {
    const auto *paste = static_cast<const Paste *>(lease);
    const Window &window = static_cast<const Identity *>(identity)->window;
    if (window.direct || window.console) {
        // Ctrl+V is application input in raw-mode consoles. Ask the verified
        // foreground host to paste once, never activate it or fall back to keys.
        HWND recipient = window.console ? window.root : window.control;
        UINT message = window.console ? WM_COMMAND : WM_PASTE;
        WPARAM command = window.console ? 0xfff1 : 0;
        DWORD_PTR result = 0;
        if (!Paste::canSend(window) || !paste->owns() || !si_authorize(gate)) return SI_NOT_SENT;
        SetLastError(ERROR_SUCCESS);
        if (SendMessageTimeoutW(recipient, message, command, 0, SMTO_BLOCK | SMTO_ABORTIFHUNG,
                                350, &result)) return SI_SENT;
        // A timeout is not a rejection; the recipient may still paste. Never resend.
        return GetLastError() == ERROR_TIMEOUT || GetLastError() == ERROR_SUCCESS ? SI_TIMED_OUT : SI_NOT_SENT;
    }
    INPUT keys[14]{};
    UINT count = 0;
    auto key = [&](WORD code, DWORD flags) {
        INPUT &event = keys[count++];
        event.type = INPUT_KEYBOARD;
        event.ki.wVk = code;
        event.ki.dwFlags = flags;
    };
    key(VK_CONTROL, 0);
    // A modifier still down would turn this into another command. Release it
    // after our Ctrl, so that Alt or Win alone does not open a menu.
    for (WORD code : {VK_LMENU, VK_RMENU, VK_LSHIFT, VK_RSHIFT, VK_LWIN, VK_RWIN})
        if (GetAsyncKeyState(code) & 0x8000)
            key(code, KEYEVENTF_KEYUP | (code == VK_LMENU || code == VK_LSHIFT || code == VK_RSHIFT
                ? 0 : KEYEVENTF_EXTENDEDKEY));
    if (window.shiftPaste) key(VK_SHIFT, 0);
    key('V', 0);
    UINT pressed = count;
    key('V', KEYEVENTF_KEYUP);
    if (window.shiftPaste) key(VK_SHIFT, KEYEVENTF_KEYUP);
    key(VK_CONTROL, KEYEVENTF_KEYUP);
    if (!Paste::canSend(window) || !paste->owns() || !si_authorize(gate)) return SI_NOT_SENT;
    UINT sent = SendInput(count, keys, sizeof(INPUT));
    // Release our own keys after a partial send. An extra key-up is harmless.
    if (sent && sent < count) {
        UINT rest = sent < pressed ? pressed : sent;
        SendInput(count - rest, keys + rest, sizeof(INPUT));
    }
    return sent >= pressed ? SI_SENT : SI_NOT_SENT;
}

bool si_finish(void *lease, bool restore) {
    std::unique_ptr<Paste> paste(static_cast<Paste *>(lease));
    if (!restore || paste->savedCount < 0 || !paste->owns()) return true;
    Exclusion exclusion;
    const bool excluded = exclusion.create();
    LockedClipboard access(paste->owner);
    // Another writer may have won while we waited for OpenClipboard.
    if (!paste->owns()) return true;
    if (!access.locked || !EmptyClipboard()) return false;
    bool complete = true;
    for (int i = 0; i < paste->savedCount; ++i) {
        if (!paste->saved[i].publish()) complete = false;
    }
    // Clipboard history recorded this content when it was first copied.
    if (excluded && paste->savedCount) exclusion.publish();
    return complete;
}

// Endpoint IDs, rather than COM interfaces, survive a worker-thread handoff.
namespace {
ComPtr<IMMDevice> endpoint(EDataFlow flow, const wchar_t *id) {
    ComPtr<IMMDeviceEnumerator> devices;
    ComPtr<IMMDevice> device;
    if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&devices)))) return nullptr;
    if (id) {
        ComPtr<IMMEndpoint> exact;
        EDataFlow direction;
        if (FAILED(devices->GetDevice(id, &device)) || FAILED(device.As(&exact)) ||
            FAILED(exact->GetDataFlow(&direction)) || direction != flow) return nullptr;
    } else if (FAILED(devices->GetDefaultAudioEndpoint(flow, eConsole, &device))) return nullptr;
    return device;
}

ComPtr<IAudioEndpointVolume> volume(IMMDevice *device) {
    ComPtr<IAudioEndpointVolume> control;
    if (!device || FAILED(device->Activate(__uuidof(IAudioEndpointVolume), CLSCTX_INPROC_SERVER,
        nullptr, reinterpret_cast<void **>(control.GetAddressOf())))) return nullptr;
    return control;
}
} // namespace

bool si_input_muted(const char *uid, size_t size) {
    Apartment apartment;
    if (!apartment.available() || size > INT_MAX) return false;
    std::unique_ptr<wchar_t[]> id;
    if (size) {
        id.reset(new (std::nothrow) wchar_t[size + 1]);
        if (!id) return false;
        int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, uid, static_cast<int>(size),
                                         id.get(), static_cast<int>(size));
        if (!length) return false;
        id[length] = 0;
    }
    auto control = volume(endpoint(eCapture, id.get()).Get());
    BOOL muted = FALSE;
    return control && SUCCEEDED(control->GetMute(&muted)) && muted;
}

bool si_mute(void **changed) {
    Apartment apartment;
    if (!apartment.available()) return false;
    auto device = endpoint(eRender, nullptr);
    auto control = volume(device.Get());
    BOOL muted = FALSE;
    if (!control || FAILED(control->GetMute(&muted))) return false;
    if (muted) return true;
    LPWSTR id = nullptr;
    if (FAILED(device->GetId(&id))) return false;
    if (FAILED(control->SetMute(TRUE, nullptr))) { CoTaskMemFree(id); return false; }
    *changed = id;
    return true;
}

void si_unmute(void *changed) {
    Apartment apartment;
    if (apartment.available()) {
        auto control = volume(endpoint(eRender, static_cast<LPCWSTR>(changed)).Get());
        if (control) control->SetMute(FALSE, nullptr);
    }
    CoTaskMemFree(changed);
}

void si_bell() { MessageBeep(MB_ICONEXCLAMATION); }
void si_ready_sound() { PlaySoundW(L"SystemAsterisk", nullptr, SND_ALIAS | SND_ASYNC | SND_NODEFAULT); }

bool si_permissions(bool) {
    // Desktop UI Automation has no consent dialog; UIPI is checked per dispatch.
    Apartment apartment;
    ComPtr<IUIAutomation> automation;
    return apartment.available() && SUCCEEDED(CoCreateInstance(__uuidof(CUIAutomation), nullptr,
        CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&automation)));
}

static thread_local double destinationScale = 1.0;
extern "C" double si_scale() { return destinationScale; }

bool si_area(SIArea *area) {
    // The pointer is on the display being looked at. The focused window may not be.
    POINT pointer{};
    HMONITOR screen = GetCursorPos(&pointer) ? MonitorFromPoint(pointer, MONITOR_DEFAULTTONEAREST)
        : MonitorFromWindow(GetForegroundWindow(), MONITOR_DEFAULTTOPRIMARY);
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(monitor);
    if (!GetMonitorInfoW(screen, &monitor)) return false;
    UINT horizontal = 96, vertical = 96;
    if (FAILED(GetDpiForMonitor(screen, MDT_EFFECTIVE_DPI, &horizontal, &vertical))) return false;
    destinationScale = horizontal / 96.0;
    const RECT &work = monitor.rcWork;
    *area = {96.0 * work.left / horizontal, 96.0 * work.top / vertical,
             96.0 * (work.right - work.left) / horizontal, 96.0 * (work.bottom - work.top) / vertical};
    return true;
}

uintptr_t si_foreground() { return reinterpret_cast<uintptr_t>(GetForegroundWindow()); }

void si_raise(uintptr_t window, uintptr_t editor) {
    HWND panel = reinterpret_cast<HWND>(window);
    SetWindowPos(panel, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    if (editor && editor != window && GetForegroundWindow() == panel)
        SetForegroundWindow(reinterpret_cast<HWND>(editor));
}
