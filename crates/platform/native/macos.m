#import "platform.h"
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <CoreAudio/CoreAudio.h>

// MARK: Accessibility

int32_t si_control_settings(void) {
    if (@available(macOS 27.3, *)) return 2;
    if (@available(macOS 27.0, *)) return 1;
    return 0;
}

bool si_running(const char *bundle) {
    @autoreleasepool {
        return [NSRunningApplication runningApplicationsWithBundleIdentifier:@(bundle)].count > 0;
    }
}

bool si_permissions(bool prompt) {
    @autoreleasepool {
        if (@available(macOS 27.3, *)) {
            // AXIsProcessTrusted also accepts "Choose Apps". Global shortcuts
            // and synthesized keystrokes require the all-apps grant.
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270300
            NSString *target = (__bridge NSString *)kAXTrustedCheckOptionTargetBundleIdentifier;
            NSString *all = (__bridge NSString *)kAXTrustedCheckTargetAllApplications;
#else
            NSString *target = @"AXTrustedCheckOptionTargetBundleIdentifier";
            NSString *all = @"*";
#endif
            NSDictionary *options = @{target: all, (__bridge NSString *)kAXTrustedCheckOptionPrompt: @(prompt)};
            return AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
        }
        if (!prompt) return AXIsProcessTrusted();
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

// This probe supplies optional AI context only. It never authorizes delivery.
static void inspectEditor(id control, int flags, SIInfo *info, void *fields) {
    if (!control) return;
    AXUIElementRef element = (__bridge AXUIElementRef)control;
    AXUIElementSetMessagingTimeout(element, 0.18f);
    CFTypeRef raw = NULL;
    AXError error = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute, &raw);
    NSString *subrole = CFBridgingRelease(raw);
    if (error != kAXErrorSuccess && error != kAXErrorAttributeUnsupported && error != kAXErrorNoValue) return;
    if ([subrole isEqual:(__bridge NSString *)kAXSecureTextFieldSubrole] || IsSecureEventInputEnabled()) {
        info->secure = 1;
        return;
    }
    if (!(flags & (SI_SELECTED | SI_LEFT | SI_RIGHT))) return;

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
        NSRunningApplication *app = NSWorkspace.sharedWorkspace.frontmostApplication;
        if (app.processIdentifier <= 0 || expected) return NULL;
        id window = nil, control = nil;
        if (AXIsProcessTrusted()) {
            id owner = application(app.processIdentifier);
            window = attribute(owner, kAXFocusedWindowAttribute);
            control = attribute(owner, kAXFocusedUIElementAttribute);
            inspectEditor(control, flags, info, fields);
        }
        if (flags & SI_DETAILS) {
            field(fields, SI_APP, app.localizedName, 512);
            field(fields, SI_PROCESS, app.executableURL.lastPathComponent, 512);
            field(fields, SI_BUNDLE_ID, app.bundleIdentifier, 512);
            if (!info->secure && window && !sameElement(window, control)) {
                field(fields, SI_TITLE, attribute(window, kAXTitleAttribute), 2048);
            }
        }
        return (__bridge_retained void *)app;
    }
}

void si_release(void *focus) {
    @autoreleasepool { CFRelease(focus); }
}

// MARK: Clipboard delivery

static void onMain(dispatch_block_t block) {
    if (NSThread.isMainThread) block();
    else dispatch_sync(dispatch_get_main_queue(), block);
}

// AppKit asks for the promised string on its first read. Neither the reader
// nor its intent is known: an early read cannot establish paste success.
@interface SIPaste : NSObject <NSPasteboardItemDataProvider>
@property(nonatomic, copy) NSString *text;
@property(nonatomic, strong) NSArray<NSPasteboardItem *> *saved;
@property(nonatomic) NSInteger generation;
@property(nonatomic) BOOL started;
@property(nonatomic) int32_t status;
@property(nonatomic, strong) id recipient;
@end

@implementation SIPaste
- (void)pasteboard:(NSPasteboard *)board item:(NSPasteboardItem *)item
        provideDataForType:(NSPasteboardType)type {
    @synchronized (self) {
        if ([item setString:self.text forType:type] && !self.status)
            self.status = self.started ? 1 : -1;
    }
}
@end

static NSArray<NSPasteboardItem *> *snapshot(NSPasteboard *board) {
    // A partial snapshot is not a substitute for the original image or file.
    // If a format cannot be saved, skip restoration, not the dictation.
    NSArray *contents = board.pasteboardItems;
    if (!contents.count && board.types.count) return nil;
    NSMutableArray *items = [NSMutableArray arrayWithCapacity:contents.count];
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

void *si_publish(const char *utf8, size_t size, bool protect, const void *gate) {
    @autoreleasepool {
        NSPasteboard *board = NSPasteboard.generalPasteboard;
        NSInteger original = board.changeCount;
        SIPaste *paste = [SIPaste new];
        paste.text = [[NSString alloc] initWithBytes:utf8 length:size encoding:NSUTF8StringEncoding];
        if (protect) paste.saved = snapshot(board);
        NSPasteboardItem *item = [NSPasteboardItem new];
        NSString *transient = @"org.nspasteboard.TransientType";
        NSData *tag = [NSUUID.UUID.UUIDString dataUsingEncoding:NSUTF8StringEncoding];
        if (!paste.text || ![item setDataProvider:paste forTypes:@[NSPasteboardTypeString]] ||
            ![item setData:tag forType:transient]) return NULL;

        // Register the promise on the app run loop, not a short-lived worker.
        __block BOOL published = NO;
        onMain(^{
            if (board.changeCount != original || !si_authorize(gate)) return;
            NSInteger empty = [board clearContents];
            if (board.changeCount != empty || ![board writeObjects:@[item]]) return;
            paste.generation = board.changeCount;
            published = paste.generation == empty || [tag isEqualToData:[board dataForType:transient]];
        });
        return published ? (__bridge_retained void *)paste : NULL;
    }
}

bool si_start_command(const void *lease) {
    @autoreleasepool {
        SIPaste *paste = (__bridge SIPaste *)lease;
        // Only the response timer uses this PID. macOS routes the keystrokes.
        pid_t pid = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
        if (pid > 0) {
            paste.recipient = application(pid);
            if (paste.recipient)
                AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)paste.recipient, 0.1f);
        }
        if (NSPasteboard.generalPasteboard.changeCount != paste.generation) return false;
        @synchronized (paste) { paste.started = YES; }
        return true;
    }
}

int32_t si_read_status(const void *lease) {
    @autoreleasepool {
        SIPaste *paste = (__bridge SIPaste *)lease;
        if (NSPasteboard.generalPasteboard.changeCount != paste.generation) return -1;
        @synchronized (paste) { return paste.status; }
    }
}

bool si_responsive(const void *lease) {
    @autoreleasepool {
        SIPaste *paste = (__bridge SIPaste *)lease;
        return attribute(paste.recipient, kAXRoleAttribute) != nil;
    }
}

bool si_finish(void *lease, bool restore) {
    @autoreleasepool {
        SIPaste *paste = (__bridge_transfer SIPaste *)lease;
        NSPasteboard *board = NSPasteboard.generalPasteboard;
        __block BOOL ok = YES;
        onMain(^{
            if (board.changeCount != paste.generation) return;
            if (restore && paste.saved) {
                NSInteger empty = [board clearContents];
                if (board.changeCount != empty) return;
                ok = !paste.saved.count || [board writeObjects:paste.saved];
            } else {
                // Fulfil any outstanding promise before releasing its provider.
                // Do this only after the read verdict, never as a paste signal.
                ok = [board dataForType:NSPasteboardTypeString] != nil;
            }
        });
        return ok;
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
        object:NSApp queue:nil usingBlock:^(__unused NSNotification *event) { stop(); }];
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
