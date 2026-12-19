#import "platform.h"
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <CoreAudio/CoreAudio.h>

// MARK: Accessibility

bool si_permissions(bool prompt) {
    @autoreleasepool {
        bool trusted = AXIsProcessTrusted();
        if (!prompt || trusted) return trusted;
        NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES};
        return AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
    }
}

static id attribute(id object, CFStringRef name) {
    if (!object) return nil;
    CFTypeRef result = NULL;
    AXUIElementCopyAttributeValue((__bridge AXUIElementRef)object, name, &result);
    return CFBridgingRelease(result);
}

static id application(pid_t pid) {
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    if (app) AXUIElementSetMessagingTimeout(app, 0.18f);
    return CFBridgingRelease(app);
}

static BOOL extract(id value, AXValueType type, void *result) {
    if (!value || CFGetTypeID((__bridge CFTypeRef)value) != AXValueGetTypeID()) return NO;
    return AXValueGetValue((__bridge AXValueRef)value, type, result);
}

static BOOL writable(id control, CFStringRef name) {
    Boolean allowed = false;
    return AXUIElementIsAttributeSettable((__bridge AXUIElementRef)control, name, &allowed)
               == kAXErrorSuccess && allowed;
}

static void field(void *fields, int key, NSString *text, NSUInteger limit) {
    if (![text isKindOfClass:[NSString class]] || !text.length || text.length > limit) return;
    const UniChar *units = CFStringGetCharactersPtr((__bridge CFStringRef)text);
    UniChar buffer[SI_MAX_SELECTION];
    if (!units) {
        [text getCharacters:buffer range:NSMakeRange(0, text.length)];
        units = buffer;
    }
    si_field(fields, key, units, text.length);
}

// AXValue and AXSelectedText can materialize an entire document. Never request
// either, even as a fallback for a broken range provider.
static void readRange(id control, void *fields, int key, CFIndex location, CFIndex length) {
    if (length <= 0) return;
    CFRange range = CFRangeMake(location, length);
    AXValueRef argument = AXValueCreate(kAXValueTypeCFRange, &range);
    if (!argument) return;
    CFTypeRef result = NULL;
    AXUIElementCopyParameterizedAttributeValue((__bridge AXUIElementRef)control,
                                               kAXStringForRangeParameterizedAttribute,
                                               argument, &result);
    CFRelease(argument);
    NSString *string = CFBridgingRelease(result);
    if (![string isKindOfClass:[NSString class]] ||
        (key == SI_SELECTION && string.length != (NSUInteger)length)) return;
    field(fields, key, string, length);
}

@interface SIFocus : NSObject
@property(nonatomic) pid_t pid;
@property(nonatomic, strong) id window;
@property(nonatomic, strong) id control;
@end
@implementation SIFocus
@end

static void inspectEditor(SIFocus *focus, NSRunningApplication *app, int flags,
                          SIInfo *info, void *fields) {
    id control = focus.control;
    if (!control) return;
    AXUIElementRef element = (__bridge AXUIElementRef)control;
    AXUIElementSetMessagingTimeout(element, 0.18f);
    CFTypeRef raw = NULL;
    AXError error = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute, &raw);
    NSString *subrole = CFBridgingRelease(raw);
    if (error != kAXErrorSuccess && error != kAXErrorAttributeUnsupported && error != kAXErrorNoValue) return;
    if ([subrole isEqual:(__bridge NSString *)kAXSecureTextFieldSubrole] || IsSecureEventInputEnabled()) {
        info->secure = 1;
        info->editable = 0;
        return;
    }
    NSString *role = attribute(control, kAXRoleAttribute);
    BOOL text = [role isEqual:(__bridge NSString *)kAXTextFieldRole] ||
                [role isEqual:(__bridge NSString *)kAXTextAreaRole] ||
                [role isEqual:(__bridge NSString *)kAXComboBoxRole];
    NSNumber *enabled = attribute(control, kAXEnabledAttribute);
    if (enabled && !enabled.boolValue) { info->editable = 0; return; }
    BOOL canReplace = writable(control, kAXSelectedTextAttribute);
    BOOL canSet = text && writable(control, kAXValueAttribute);
    // Terminal emulators paste via the application command, not AXSetValue.
    BOOL terminal = [role isEqual:(__bridge NSString *)kAXTextAreaRole] &&
                    [@[@"com.apple.Terminal", @"com.googlecode.iterm2", @"com.mitchellh.ghostty"]
                        containsObject:app.bundleIdentifier ?: @""];
    info->editable = canReplace || canSet || terminal;
    if (!text && !canReplace && !(flags & SI_SELECTED)) return;

    CFRange range;
    if (!extract(attribute(control, kAXSelectedTextRangeAttribute), kAXValueTypeCFRange, &range) ||
        range.location < 0 || range.length < 0 || range.length > LONG_MAX - range.location) return;
    NSArray *ranges = attribute(control, kAXSelectedTextRangesAttribute);
    if ([ranges isKindOfClass:[NSArray class]] && ranges.count > 1) {
        info->start = info->end = -2;
        return;
    }
    info->start = range.location;
    info->end = range.location + range.length;
    NSNumber *count = attribute(control, kAXNumberOfCharactersAttribute);
    if ([count isKindOfClass:[NSNumber class]] && count.longLongValue >= info->end) {
        info->length = count.longLongValue;
    }
    if ((flags & SI_SELECTED) && range.length <= SI_MAX_SELECTION) {
        readRange(control, fields, SI_SELECTION, range.location, range.length);
    }
    if (flags & SI_LEFT) {
        CFIndex count = MIN(SI_MAX_LEFT, range.location);
        readRange(control, fields, SI_BEFORE, range.location - count, count);
    }
    if (flags & SI_RIGHT) {
        CFIndex count = info->length >= 0 ? MIN(SI_MAX_RIGHT, info->length - info->end) : SI_MAX_RIGHT;
        readRange(control, fields, SI_AFTER, info->end, count);
    }
}

static BOOL sameElement(id a, id b) {
    return a && b && CFEqual((__bridge CFTypeRef)a, (__bridge CFTypeRef)b);
}

void *si_capture(const void *expected, int32_t flags, SIInfo *info, void *fields) {
    @autoreleasepool {
        SIFocus *previous = (__bridge SIFocus *)expected;
        NSRunningApplication *app = NSWorkspace.sharedWorkspace.frontmostApplication;
        pid_t pid = app.processIdentifier;
        if (pid <= 0 || (previous && previous.pid != pid)) return NULL;
        SIFocus *focus = [SIFocus new];
        focus.pid = pid;
        if (AXIsProcessTrusted()) {
            id owner = application(pid);
            focus.window = attribute(owner, kAXFocusedWindowAttribute);
            focus.control = attribute(owner, kAXFocusedUIElementAttribute);
        }
        // The remote object identity (CFEqual), not the title, distinguishes
        // identically named windows and multiple input fields in one window.
        if (previous && (!sameElement(previous.window, focus.window) ||
                         !sameElement(previous.control, focus.control))) return NULL;
        inspectEditor(focus, app, flags, info, fields);
        if (flags & SI_DETAILS) {
            field(fields, SI_APP, app.localizedName, 512);
            field(fields, SI_PROCESS, app.executableURL.lastPathComponent, 512);
            field(fields, SI_BUNDLE_ID, app.bundleIdentifier, 512);
            if (!info->secure && focus.window && !sameElement(focus.window, focus.control)) {
                field(fields, SI_TITLE, attribute(focus.window, kAXTitleAttribute), 2048);
            }
        }
        return (__bridge_retained void *)focus;
    }
}

void si_release(void *focus) {
    @autoreleasepool { CFRelease(focus); }
}

// MARK: Pasteboard lease and one targeted command

@interface SIPaste : NSObject
@property(nonatomic, strong) SIFocus *focus;
@property(nonatomic, strong) NSPasteboardItem *item;
@property(nonatomic) NSInteger generation;
@property(nonatomic) BOOL published;
@property(nonatomic, copy) NSArray<NSPasteboardItem *> *saved;
@property(nonatomic, strong) id down;
@property(nonatomic, strong) id up;
@end
@implementation SIPaste
@end

static NSArray<NSPasteboardItem *> *snapshot(NSPasteboard *board) {
    // A pasteboard item belongs to one pasteboard. Materialize every advertised
    // representation into fresh items, retaining file lists and image formats.
    NSMutableArray *items = [NSMutableArray array];
    NSArray *contents = board.pasteboardItems;
    if (!contents.count && board.types.count) return nil;
    for (NSPasteboardItem *item in contents) {
        NSPasteboardItem *copy = [NSPasteboardItem new];
        if (!item.types.count) return nil;
        for (NSString *type in item.types) {
            NSData *data = [item dataForType:type];
            if (!data || ![copy setData:data forType:type]) return nil;
        }
        [items addObject:copy];
    }
    return items;
}

static BOOL restore(SIPaste *paste) {
    if (!paste.published) return YES;
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    if (board.changeCount != paste.generation) return YES; // a later copy wins
    NSInteger empty = [board clearContents];
    return !paste.saved.count || board.changeCount != empty || [board writeObjects:paste.saved];
}

static CGKeyCode commandV(void) {
    // Translate with Command active: some layouts switch to QWERTY for shortcuts.
    CGKeyCode code = kVK_ANSI_V;
    TISInputSourceRef source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource();
    if (!source) return code;
    CFDataRef bytes = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData);
    if (bytes) {
        const UCKeyboardLayout *layout = (const UCKeyboardLayout *)CFDataGetBytePtr(bytes);
        for (CGKeyCode key = 0; key < 128; key++) {
            UInt32 state = 0;
            UniChar chars[4];
            UniCharCount size = 0;
            if (UCKeyTranslate(layout, key, kUCKeyActionDown, cmdKey >> 8, LMGetKbdType(),
                               kUCKeyTranslateNoDeadKeysMask, &state, 4, &size, chars) == noErr &&
                size == 1 && (chars[0] == 'v' || chars[0] == 'V')) {
                code = key;
                break;
            }
        }
    }
    CFRelease(source);
    return code;
}

static void onMain(dispatch_block_t block) {
    if (NSThread.isMainThread) block();
    else dispatch_sync(dispatch_get_main_queue(), block);
}

void *si_prepare(const void *identity, const char *utf8, size_t size) {
    @autoreleasepool {
        SIPaste *paste = [SIPaste new];
        paste.focus = (__bridge SIFocus *)identity;
        if (!CGPreflightPostEventAccess()) return NULL;
        __block CGKeyCode code;
        onMain(^{ code = commandV(); });
        CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStatePrivate);
        if (!source) return NULL;
        paste.down = CFBridgingRelease(CGEventCreateKeyboardEvent(source, code, true));
        paste.up = CFBridgingRelease(CGEventCreateKeyboardEvent(source, code, false));
        CFRelease(source);
        if (!paste.down || !paste.up) return NULL;
        CGEventSetFlags((__bridge CGEventRef)paste.down, kCGEventFlagMaskCommand);
        CGEventSetFlags((__bridge CGEventRef)paste.up, kCGEventFlagMaskCommand);

        NSString *text = [[NSString alloc] initWithBytes:utf8 length:size encoding:NSUTF8StringEncoding];
        NSPasteboardItem *item = [NSPasteboardItem new];
        NSString *transient = @"org.nspasteboard.TransientType";
        NSData *tag = [NSUUID.UUID.UUIDString dataUsingEncoding:NSUTF8StringEncoding];
        if (!text || ![item setString:text forType:NSPasteboardTypeString] ||
            ![item setData:tag forType:transient]) return NULL;
        paste.item = item;
        NSPasteboard *board = NSPasteboard.generalPasteboard;
        paste.generation = board.changeCount;
        paste.saved = snapshot(board);
        if (!paste.saved || board.changeCount != paste.generation) return NULL;
        return (__bridge_retained void *)paste;
    }
}

bool si_publish(void *lease, const void *gate) {
    @autoreleasepool {
        SIPaste *paste = (__bridge SIPaste *)lease;
        NSPasteboard *board = NSPasteboard.generalPasteboard;
        NSString *transient = @"org.nspasteboard.TransientType";
        NSData *tag = [paste.item dataForType:transient];
        if (paste.published || IsSecureEventInputEnabled() ||
            NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != paste.focus.pid ||
            board.changeCount != paste.generation || !si_authorize(gate)) return false;
        paste.generation = [board clearContents];
        paste.published = YES;
        if (board.changeCount != paste.generation || ![board writeObjects:@[paste.item]]) return false;
        // Some providers advance the generation on publish as well as clear.
        // Never adopt a different writer's generation as our own.
        NSInteger published = board.changeCount;
        if (published != paste.generation) {
            if (![tag isEqualToData:[board dataForType:transient]]) return false;
            paste.generation = published;
        }
        return true;
    }
}

bool si_dispatch(const void *lease, const void *gate) {
    @autoreleasepool {
        SIPaste *paste = (__bridge SIPaste *)lease;
        SIFocus *focus = paste.focus;
        // The post-publication AX probe already checked this element and range.
        if (!paste.published || IsSecureEventInputEnabled() ||
            NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != focus.pid ||
            NSPasteboard.generalPasteboard.changeCount != paste.generation ||
            !si_authorize(gate)) return false;
        CGEventPostToPid(focus.pid, (__bridge CGEventRef)paste.down);
        CGEventPostToPid(focus.pid, (__bridge CGEventRef)paste.up);
        return true; // posting itself has no success signal
    }
}

bool si_finish(void *lease, bool protect) {
    @autoreleasepool {
        SIPaste *paste = (__bridge_transfer SIPaste *)lease;
        return !protect || restore(paste);
    }
}

// MARK: System audio

static AudioDeviceID defaultDevice(BOOL input) {
    AudioObjectPropertyAddress address = {
        input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain
    };
    AudioDeviceID device = kAudioObjectUnknown;
    UInt32 size = sizeof(device);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, &size, &device) != noErr)
        return kAudioObjectUnknown;
    return device;
}

static UInt32 channels(AudioDeviceID device, AudioObjectPropertyScope scope) {
    AudioObjectPropertyAddress addr = {kAudioDevicePropertyStreamConfiguration,scope,0};
    UInt32 size = 0, count = 0;
    if (AudioObjectGetPropertyDataSize(device, &addr, 0, NULL, &size) != noErr || !size) return 0;
    AudioBufferList *buffers = malloc(size);
    if (!buffers) return 0;
    if (AudioObjectGetPropertyData(device, &addr, 0, NULL, &size, buffers) == noErr)
        for (UInt32 i=0; i<buffers->mNumberBuffers; i++) count += buffers->mBuffers[i].mNumberChannels;
    free(buffers);
    return count;
}

static bool readControl(AudioDeviceID device, AudioObjectPropertyAddress addr, UInt32 *val) {
    UInt32 size = sizeof(*val);
    return device != kAudioObjectUnknown && AudioObjectGetPropertyData(device,&addr,0,NULL,&size,val)==noErr;
}

typedef struct { AudioObjectPropertyAddress addr; UInt32 old, silent; } OutputChange;
typedef struct { AudioDeviceID device; UInt32 count; OutputChange controls[]; } MuteToken;

static bool silence(MuteToken *token, UInt32 element) {
    AudioObjectPropertyAddress addr = {kAudioDevicePropertyMute,kAudioDevicePropertyScopeOutput,element};
    for (int i=0; i<2; i++) {
        UInt32 old = 0, silent = i ? 0 : 1; // Float32 zero and UInt32 zero share a representation.
        if (i) addr.mSelector = kAudioDevicePropertyVolumeScalar;
        if (!readControl(token->device,addr,&old)) continue;
        if (old == silent) return true;
        if (AudioObjectSetPropertyData(token->device,&addr,0,NULL,sizeof(silent),&silent) == noErr) {
            token->controls[token->count++] = (OutputChange){addr,old,silent};
            return true;
        }
    }
    return false;
}

bool si_input_muted(const char *uid, size_t size) {
    AudioDeviceID device = kAudioObjectUnknown;
    if (!size) {
        device = defaultDevice(YES);
    } else {
        CFStringRef name = CFStringCreateWithBytes(NULL, (const UInt8 *)uid, size, kCFStringEncodingUTF8, false);
        if (!name) return false;
        AudioObjectPropertyAddress address = {
            kAudioHardwarePropertyTranslateUIDToDevice, kAudioObjectPropertyScopeGlobal,
            kAudioObjectPropertyElementMain
        };
        UInt32 bytes = sizeof(device);
        OSStatus result = AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, sizeof(name),
                                                       &name, &bytes, &device);
        CFRelease(name);
        if (result != noErr) return false;
    }
    UInt32 value = 0;
    AudioObjectPropertyAddress addr = {kAudioDevicePropertyMute,kAudioDevicePropertyScopeInput,0};
    if (readControl(device,addr,&value) && value) return true;
    UInt32 count = channels(device,addr.mScope);
    for (addr.mElement=1; addr.mElement<=count; addr.mElement++) {
        if (!readControl(device,addr,&value) || !value) return false;
    }
    return count > 0;
}

bool si_mute(void **changed) {
    AudioDeviceID device = defaultDevice(NO);
    UInt32 count = channels(device,kAudioDevicePropertyScopeOutput);
    MuteToken *token = calloc(1,sizeof(MuteToken)+(count+1)*sizeof(OutputChange));
    if (!token) return false;
    token->device = device;
    if (!silence(token,0)) {
        if (!count) { free(token); return false; }
        for (UInt32 i=1; i<=count; i++) {
            if (!silence(token,i)) { si_unmute(token); return false; }
        }
    }
    *changed = token;
    return true;
}

void si_unmute(void *changed) {
    // Output routing may have changed during the recording. Never unmute the
    // newly selected endpoint in place of the one we actually muted.
    MuteToken *token = changed;
    for (UInt32 i=0; i<token->count; i++) {
        OutputChange c = token->controls[i];
        UInt32 current;
        if (readControl(token->device,c.addr,&current) && current == c.silent)
            AudioObjectSetPropertyData(token->device,&c.addr,0,NULL,sizeof(c.old),&c.old);
    }
    free(token);
}

void si_bell(void) {
    dispatch_async(dispatch_get_main_queue(), ^{ NSBeep(); });
}

void si_ready_sound(void) {
    dispatch_async(dispatch_get_main_queue(), ^{ [[NSSound soundNamed:@"Pop"] play]; });
}

// MARK: Display geometry

bool si_area(SIArea *area) {
    @autoreleasepool {
        CGPoint origin;
        CGSize size;
        CGRect target = CGRectNull;
        NSRunningApplication *app = NSWorkspace.sharedWorkspace.frontmostApplication;
        if (app && AXIsProcessTrusted()) {
            id window = attribute(application(app.processIdentifier), kAXFocusedWindowAttribute);
            if (extract(attribute(window, kAXPositionAttribute), kAXValueTypeCGPoint, &origin) &&
                extract(attribute(window, kAXSizeAttribute), kAXValueTypeCGSize, &size)) {
                target = (CGRect){origin, size};
            }
        }
        onMain(^{
            NSArray<NSScreen *> *screens = NSScreen.screens;
            CGFloat top = NSMaxY(screens.firstObject.frame);
            NSScreen *best = nil;
            CGFloat largest = 0;
            for (NSScreen *screen in screens) {
                NSRect frame = screen.frame;
                frame.origin.y = top - NSMaxY(frame);
                CGRect overlap = CGRectIntersection(frame, target);
                CGFloat covered = overlap.size.width * overlap.size.height;
                if (covered > largest) { best = screen; largest = covered; }
                if (!largest && NSPointInRect(NSEvent.mouseLocation, screen.frame)) best = screen;
            }
            NSRect work = (best ?: screens.firstObject).visibleFrame;
            *area = (SIArea){NSMinX(work), top - NSMaxY(work), NSWidth(work), NSHeight(work)};
        });
        return area->width > 0 && area->height > 0;
    }
}

void si_will_terminate(void (*stop)(void)) {
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillTerminateNotification
        object:NSApp queue:nil usingBlock:^(NSNotification *event) { stop(); }];
}

bool si_window_pointer(uintptr_t native_window, double *x, double *y) {
    @autoreleasepool {
        __block bool found = false;
        onMain(^{
            for (NSWindow *window in NSApp.windows) {
                if ((uintptr_t)(__bridge void *)window != native_window) continue;
                NSView *view = window.contentView;
                if (!view) return;
                // This works even while the overlay ignores mouse events. No
                // global pixel coordinates or display scale enter the conversion.
                NSPoint p = [view convertPoint:window.mouseLocationOutsideOfEventStream fromView:nil];
                NSRect bounds = view.bounds;
                *x = p.x - NSMinX(bounds);
                *y = view.isFlipped ? p.y - NSMinY(bounds) : NSMaxY(bounds) - p.y;
                found = true;
                return;
            }
        });
        return found;
    }
}

void si_set_frame(uintptr_t native_window, SIArea frame) {
    @autoreleasepool {
        if (!NSThread.isMainThread) return;
        for (NSWindow *window in NSApp.windows) {
            if ((uintptr_t)(__bridge void *)window != native_window) continue;
            // NSWindow uses Tauri's non-focusable creation setting. The native
            // nonactivation mask is valid only for NSPanel subclasses.
            if ([window isKindOfClass:[NSPanel class]]) {
                window.styleMask |= NSWindowStyleMaskNonactivatingPanel;
            }
            window.level = NSStatusWindowLevel;
            window.hidesOnDeactivate = NO;
            window.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorStationary |
                NSWindowCollectionBehaviorIgnoresCycle;
            CGFloat top = NSMaxY(NSScreen.screens.firstObject.frame);
            [window setFrame:NSMakeRect(frame.x, top - frame.y - frame.height, frame.width, frame.height)
                     display:YES animate:NO];
            return;
        }
    }
}
