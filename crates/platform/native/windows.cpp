#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include "platform.h"
#include <windows.h>
#include <ole2.h>
#include <endpointvolume.h>
#include <mmdeviceapi.h>
#include <mmsystem.h>
#include <shellscalingapi.h>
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
    HWND root = nullptr, control = nullptr;
    bool direct = false, terminal = false, console = false, shiftPaste = false;

    bool current() const {
        if (!root || GetForegroundWindow() != root) return false;
        DWORD owner = 0;
        GUITHREADINFO gui{};
        gui.cbSize = sizeof(gui);
        DWORD thread = GetWindowThreadProcessId(root, &owner);
        return owner == pid && thread && GetGUIThreadInfo(thread, &gui) &&
            gui.hwndFocus == control && !(gui.flags & (GUI_INMENUMODE | GUI_POPUPMENUMODE |
            GUI_SYSTEMMENUMODE | GUI_INMOVESIZE)) && IsWindowVisible(control) && IsWindowEnabled(control);
    }
};

struct Identity {
    Window window;
    // UI Automation runtime IDs are arrays of integers, not apartment-bound interfaces.
    SAFEARRAY *runtime = nullptr;
    ~Identity() { if (runtime) SafeArrayDestroy(runtime); }

    bool matches(IUIAutomation *automation, SAFEARRAY *other) const {
        BOOL same = FALSE;
        return runtime && other && SUCCEEDED(automation->CompareRuntimeIds(runtime, other, &same)) && same;
    }
};

void details(const Window &window, bool secure, void *fields) {
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, window.pid);
    if (process) {
        wchar_t path[2048];
        DWORD length = ARRAYSIZE(path);
        if (QueryFullProcessImageNameW(process, 0, path, &length)) {
            const wchar_t *separator = wcsrchr(path, L'\\');
            const wchar_t *name = separator ? separator + 1 : path;
            const wchar_t *dot = wcsrchr(name, L'.');
            field(fields, SI_PROCESS, name, wcslen(name));
            field(fields, SI_APP, name, dot ? dot - name : wcslen(name));
        }
        CloseHandle(process);
    }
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
int64_t offset(Range *range, TextPatternRangeEndpoint endpoint, Range *document) {
    ComPtr<Range> copy;
    int moved = 0, delta = 0;
    if (FAILED(range->Clone(&copy)) || !copy ||
        FAILED(copy->MoveEndpointByUnit(endpoint, TextUnit_Character, -INT_MAX, &moved)) ||
        FAILED(copy->CompareEndpoints(endpoint, document, start, &delta)) || delta != 0) return -1;
    return -static_cast<int64_t>(moved);
}

void readText(Range *range, int key, int limit, void *fields) {
    BSTR text = nullptr;
    if (SUCCEEDED(range->GetText(limit, &text)) && text) {
        UINT size = SysStringLen(text);
        // UIA may count a surrogate pair as one TextUnit. At exactly the
        // GetText ceiling we cannot prove the selected string was complete.
        if (size < static_cast<UINT>(limit) || (key != SI_SELECTION && size == static_cast<UINT>(limit)))
            field(fields, key, text, size);
    }
    SysFreeString(text);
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

void inspectRange(IUIAutomationTextPattern *pattern, int flags, SIInfo *info, void *fields) {
    ComPtr<IUIAutomationTextRangeArray> ranges;
    int count = 0;
    if (FAILED(pattern->GetSelection(&ranges)) || !ranges || FAILED(ranges->get_Length(&count)) || !count) return;
    ComPtr<Range> selected, document;
    int extent = 0;
    if (count != 1 || FAILED(ranges->GetElement(0, &selected)) || !selected ||
        FAILED(selected->CompareEndpoints(start, selected.Get(), end, &extent))) {
        info->start = info->end = -2;
        return;
    }
    VARIANT readOnly;
    VariantInit(&readOnly);
    if (SUCCEEDED(selected->GetAttributeValue(UIA_IsReadOnlyAttributeId, &readOnly)) && readOnly.vt == VT_BOOL) {
        if (readOnly.boolVal != VARIANT_FALSE) info->editable = 0;
        else if (info->editable < 0) info->editable = 1;
    }
    VariantClear(&readOnly);
    if (SUCCEEDED(pattern->get_DocumentRange(&document)) && document) {
        info->start = offset(selected.Get(), start, document.Get());
        info->end = extent ? offset(selected.Get(), end, document.Get()) : info->start;
    }
    if (extent && (info->start < 0 || info->end <= info->start)) {
        info->start = info->end = -2;
        return;
    }
    if ((flags & SI_SELECTED) && extent && info->end - info->start <= SI_MAX_SELECTION) {
        readText(selected.Get(), SI_SELECTION, SI_MAX_SELECTION, fields);
    }
    if (flags & SI_LEFT) around(selected.Get(), true, fields);
    if (flags & SI_RIGHT) around(selected.Get(), false, fields);
}

// Classic edit controls can expose reliable offsets even when no UIA provider
// implements TextPattern. EM_GETSEL's packed return is invalid above 65535.
void classicRange(HWND edit, SIInfo *info) {
    DWORD_PTR result = 0;
    if (SendMessageTimeoutW(edit, EM_GETSEL, 0, 0, SMTO_ABORTIFHUNG | SMTO_BLOCK, 120, &result)) {
        if (static_cast<DWORD>(result) == MAXDWORD) { info->start = info->end = -2; return; }
        info->start = LOWORD(result);
        info->end = HIWORD(result);
        if (SendMessageTimeoutW(edit, WM_GETTEXTLENGTH, 0, 0, SMTO_ABORTIFHUNG | SMTO_BLOCK, 120, &result))
            info->length = static_cast<int64_t>(result);
    }
}

bool inspect(Identity &id, const Identity *expected, const wchar_t *rootClass,
             int flags, SIInfo *info, void *fields) {
    Window &win = id.window;
    wchar_t name[128] = {};
    GetClassNameW(win.control, name, ARRAYSIZE(name));
    win.direct = !_wcsicmp(name, L"Edit") || !_wcsnicmp(name, L"RichEdit", 8);
    win.shiftPaste = !_wcsicmp(rootClass, L"CASCADIA_HOSTING_WINDOW_CLASS");
    win.console = win.control == win.root && !_wcsicmp(rootClass, L"ConsoleWindowClass");
    win.terminal = win.shiftPaste || win.console;
    if (win.direct) {
        LONG_PTR style = GetWindowLongPtrW(win.control, GWL_STYLE);
        info->secure = (style & ES_PASSWORD) != 0;
        info->editable = !(style & (ES_PASSWORD | ES_READONLY | WS_DISABLED));
        if (info->secure) return true;
    }

    Apartment apartment;
    ComPtr<IUIAutomation> automation;
    ComPtr<IUIAutomationElement> element;
    BOOL password = FALSE, enabled = FALSE;
    int pid = 0, type = 0;
    if (apartment.available() && SUCCEEDED(CoCreateInstance(__uuidof(CUIAutomation), nullptr,
        CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&automation))) &&
        SUCCEEDED(automation->GetFocusedElement(&element)) && element &&
        SUCCEEDED(element->get_CurrentProcessId(&pid)) && static_cast<DWORD>(pid) == win.pid &&
        SUCCEEDED(element->GetRuntimeId(&id.runtime)) && id.runtime) {
        if (expected && !expected->matches(automation.Get(), id.runtime)) return false;
        if (FAILED(element->get_CurrentIsPassword(&password)) || password ||
            FAILED(element->get_CurrentIsEnabled(&enabled)) || !enabled ||
            FAILED(element->get_CurrentControlType(&type))) {
            info->editable = 0;
            info->secure = password;
            return true;
        }
        if (flags & SI_DETAILS) {
            // The stable control ID is metadata. Never fall back to Name or Value.
            BSTR controlId = nullptr;
            if (SUCCEEDED(element->get_CurrentAutomationId(&controlId)) && controlId) {
                UINT size = SysStringLen(controlId);
                if (size <= 2048) field(fields, SI_AUTOMATION_ID, controlId, size);
            }
            SysFreeString(controlId);
        }
        if (type == UIA_EditControlTypeId || type == UIA_DocumentControlTypeId ||
            type == UIA_ComboBoxControlTypeId || win.direct) {
            ComPtr<IUIAutomationValuePattern> value;
            BOOL readOnly = TRUE;
            if (SUCCEEDED(element->GetCurrentPatternAs(UIA_ValuePatternId, IID_PPV_ARGS(&value))) && value &&
                SUCCEEDED(value->get_CurrentIsReadOnly(&readOnly)) && info->editable != 0) {
                info->editable = !readOnly;
            }
            if (type == UIA_EditControlTypeId && info->editable < 0) info->editable = 1;
            ComPtr<IUIAutomationTextPattern> pattern;
            if (SUCCEEDED(element->GetCurrentPatternAs(UIA_TextPatternId, IID_PPV_ARGS(&pattern))) && pattern)
                inspectRange(pattern.Get(), flags, info, fields);
            if (win.terminal) info->editable = 1;
        } else {
            info->editable = win.terminal && (type == UIA_TextControlTypeId || type == UIA_PaneControlTypeId);
        }
    } else {
        if (expected && expected->runtime) return false;
        if (win.terminal) info->editable = 1;
    }
    if (win.direct && info->start == -1) classicRange(win.control, info);
    // A classic console accepts a host command, not an edit to its read-only
    // screen buffer. Do not invent a caret or hide indeterminate selections.
    if (win.console && info->editable == 1 && info->start == -1 && info->end == -1)
        info->start = info->end = SI_CONSOLE_NO_CARET;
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
    win.control = gui.hwndFocus;
    if (expected && (expected->window.root != win.root || expected->window.control != win.control ||
                     expected->window.pid != win.pid)) return nullptr;
    wchar_t rootClass[256] = {};
    int length = GetClassNameW(win.root, rootClass, ARRAYSIZE(rootClass));
    if (!win.control || !win.current()) info->editable = 0;
    else if (!inspect(*id, expected, rootClass, flags, info, fields)) return nullptr;
    if (flags & SI_DETAILS) {
        if (!info->secure && length > 0) field(fields, SI_WINDOW_CLASS, rootClass, length);
        details(win, info->secure != 0, fields);
    }
    return id.release();
}

void si_release(void *id) { delete static_cast<Identity *>(id); }

// Clipboard snapshots own the actual Win32 handles, including GDI data, DIBs,
// CF_HDROP and registered formats. An incomplete snapshot aborts before mutation.
namespace {
struct LockedClipboard {
    bool locked = false;
    explicit LockedClipboard(HWND owner, int attempts = 12) {
        for (int i = 0; i < attempts; ++i) {
            if (i) Sleep(10);
            if (OpenClipboard(owner)) { locked = true; break; }
        }
    }
    ~LockedClipboard() { if (locked) CloseClipboard(); }
};

struct Format {
    UINT type = 0;
    HANDLE data = nullptr;
    ~Format() {
        if (!data) return;
        switch (type) {
        case CF_BITMAP: case CF_DSPBITMAP: case CF_PALETTE: DeleteObject(data); return;
        case CF_ENHMETAFILE: case CF_DSPENHMETAFILE: DeleteEnhMetaFile(static_cast<HENHMETAFILE>(data)); return;
        case CF_METAFILEPICT: case CF_DSPMETAFILEPICT:
            if (auto *picture = static_cast<METAFILEPICT *>(GlobalLock(data))) {
                DeleteMetaFile(picture->hMF);
                GlobalUnlock(data);
            }
            break;
        }
        GlobalFree(data);
    }
    bool publish() {
        if (!SetClipboardData(type, data)) return false;
        data = nullptr;
        return true;
    }
};

struct Paste {
    const Identity *target = nullptr; // borrowed from Rust's Target until si_finish
    HWND owner = CreateWindowExW(0, L"STATIC", L"", 0, 0, 0, 0, 0, HWND_MESSAGE,
                                  nullptr, GetModuleHandleW(nullptr), nullptr);
    DWORD generation = 0;
    bool published = false;
    Format text, markers[4];
    int count = 0;
    std::unique_ptr<Format[]> saved;
    ~Paste() { if (owner) DestroyWindow(owner); }

    bool snapshot() {
        int total = CountClipboardFormats();
        saved.reset(new (std::nothrow) Format[total]);
        if (!saved) return false;
        UINT type = 0;
        for (int i = 0; i < total; ++i) {
            type = EnumClipboardFormats(type);
            if (!type || type == CF_OWNERDISPLAY || (type >= CF_GDIOBJFIRST && type <= CF_GDIOBJLAST)) return false;
            HANDLE source = GetClipboardData(type);
            if (!source) return false;
            saved[count].type = type;
            saved[count].data = OleDuplicateData(source, static_cast<CLIPFORMAT>(type), GMEM_MOVEABLE);
            if (!saved[count].data) return false;
            ++count;
        }
        return true;
    }
    bool owns() const {
        return published && GetClipboardOwner() == owner && generation == GetClipboardSequenceNumber();
    }
    // Rust rechecks the full UIA identity and range on either side of
    // publication. Also reject held modifiers before touching the clipboard.
    bool canSend() const {
        const Window &window = target->window;
        if (!window.current()) return false;
        if (window.direct)
            return !(GetWindowLongPtrW(window.control, GWL_STYLE) & (ES_PASSWORD | ES_READONLY));
        if (!window.console) {
            for (int key : {VK_CONTROL, VK_MENU, VK_SHIFT, VK_LWIN, VK_RWIN})
                if (GetAsyncKeyState(key) & 0x8000) return false;
        }
        return true;
    }
    bool restoreLocked() {
        if (!EmptyClipboard()) return false;
        bool complete = true;
        for (int i = 0; i < count; ++i) if (!saved[i].publish()) complete = false;
        return complete;
    }
};

bool marker(Format &data, const wchar_t *name) {
    data.type = RegisterClipboardFormatW(name);
    data.data = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, sizeof(DWORD));
    return data.type && data.data;
}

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

void *si_prepare(const void *id, const char *utf8, size_t size) {
    std::unique_ptr<Paste> paste(new (std::nothrow) Paste);
    if (!paste || !paste->owner || !encode(paste->text, utf8, size)) return nullptr;
    paste->target = static_cast<const Identity *>(id);
    // Always suppress history and sync, independently of clipboard restoration.
    if (!marker(paste->markers[0], L"CanIncludeInClipboardHistory") ||
        !marker(paste->markers[1], L"CanUploadToCloudClipboard") ||
        !marker(paste->markers[2], L"ExcludeClipboardContentFromMonitorProcessing") ||
        !marker(paste->markers[3], L"Clipboard Viewer Ignore")) return nullptr;
    LockedClipboard access(paste->owner);
    if (!access.locked || !paste->snapshot()) return nullptr;
    paste->generation = GetClipboardSequenceNumber();
    return paste.release();
}

bool si_publish(void *lease, const void *gate) {
    auto *paste = static_cast<Paste *>(lease);
    LockedClipboard access(paste->owner, 1);
    if (!access.locked || paste->published || !paste->canSend() ||
        GetClipboardSequenceNumber() != paste->generation || !si_authorize(gate) ||
        !EmptyClipboard()) return false;
    paste->published = true;
    for (auto &marker : paste->markers) {
        if (!marker.publish()) {
            paste->generation = GetClipboardSequenceNumber();
            return false;
        }
    }
    bool written = paste->text.publish();
    paste->generation = GetClipboardSequenceNumber();
    return written;
}

bool si_dispatch(const void *lease, const void *gate) {
    const auto *paste = static_cast<const Paste *>(lease);
    const Window &window = paste->target->window;
    if (window.direct || window.console) {
        // Ctrl+V is application input in raw-mode consoles. Ask the verified
        // foreground host to paste once, never activate it or fall back to keys.
        HWND recipient = window.console ? window.root : window.control;
        UINT message = window.console ? WM_COMMAND : WM_PASTE;
        WPARAM command = window.console ? 0xfff1 : 0;
        DWORD_PTR result = 0;
        if (!paste->canSend() || !paste->owns() || !si_authorize(gate)) return false;
        SetLastError(ERROR_SUCCESS);
        if (SendMessageTimeoutW(recipient, message, command, 0, SMTO_BLOCK | SMTO_ABORTIFHUNG,
                                350, &result)) return true;
        // A timeout is not a rejection; the recipient may still paste. Never resend.
        return GetLastError() == ERROR_TIMEOUT || GetLastError() == ERROR_SUCCESS;
    }
    INPUT keys[6]{};
    UINT count = 0;
    auto key = [&](WORD code, DWORD flags) {
        INPUT &event = keys[count++];
        event.type = INPUT_KEYBOARD;
        event.ki.wVk = code;
        event.ki.dwFlags = flags;
    };
    key(VK_CONTROL, 0);
    if (window.shiftPaste) key(VK_SHIFT, 0);
    key('V', 0);
    UINT pressed = count;
    key('V', KEYEVENTF_KEYUP);
    if (window.shiftPaste) key(VK_SHIFT, KEYEVENTF_KEYUP);
    key(VK_CONTROL, KEYEVENTF_KEYUP);
    if (!paste->canSend() || !paste->owns() || !si_authorize(gate)) return false;
    UINT sent = SendInput(count, keys, sizeof(INPUT));
    // Only release our own still-depressed keys on a partial send.
    if (sent && sent < count) {
        UINT held = sent < pressed ? sent : count - sent;
        SendInput(held, keys + count - held, sizeof(INPUT));
    }
    return sent >= pressed;
}

bool si_finish(void *lease, bool restore) {
    std::unique_ptr<Paste> paste(static_cast<Paste *>(lease));
    if (!restore || !paste->owns()) return true;
    LockedClipboard access(paste->owner);
    if (!access.locked) return !paste->owns();
    return !paste->owns() || paste->restoreLocked();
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
    HMONITOR screen = MonitorFromWindow(GetForegroundWindow(), MONITOR_DEFAULTTOPRIMARY);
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
