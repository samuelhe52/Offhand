#import "platform.h"
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>

static void onMain(dispatch_block_t block) {
    if (NSThread.isMainThread) block();
    else dispatch_sync(dispatch_get_main_queue(), block);
}

// Keep TIS and its borrowed layout bytes on the main thread. For shortcuts an
// IME can use its ASCII layout; physical typing requires an actual key map.
static void withLayout(bool shortcut, void (^use)(const UCKeyboardLayout *, UInt32)) {
    onMain(^{
        TISInputSourceRef input = shortcut ? TISCopyCurrentASCIICapableKeyboardLayoutInputSource()
                                          : TISCopyCurrentKeyboardInputSource();
        if (!input) return;
        CFDataRef data = TISGetInputSourceProperty(input, kTISPropertyUnicodeKeyLayoutData);
        if (data && CFDataGetLength(data)) {
            use((const UCKeyboardLayout *)CFDataGetBytePtr(data), LMGetKbdType());
        }
        CFRelease(input);
    });
}

enum { LayoutUnits = 8 };

static UniCharCount translateKey(const UCKeyboardLayout *layout, UInt32 type, CGKeyCode key,
                                 UInt32 modifiers, UniChar *units) {
    UInt32 dead = 0;
    UniCharCount count = 0;
    OSStatus status = UCKeyTranslate(layout, key, kUCKeyActionDown, modifiers >> 8, type,
                                     0, &dead, LayoutUnits, &count, units);
    return status == noErr && !dead ? count : 0;
}

static CGKeyCode commandV(void) {
    __block CGKeyCode key = kVK_ANSI_V;
    withLayout(true, ^(const UCKeyboardLayout *layout, UInt32 type) {
        // Some layouts change the letter under a key when Command is held.
        UniChar units[LayoutUnits];
        for (CGKeyCode code = 0; code < 128; code++) {
            if (translateKey(layout, type, code, cmdKey, units) == 1 &&
                (units[0] == 'v' || units[0] == 'V')) {
                key = code;
                break;
            }
        }
    });
    return key;
}

static bool pasteWithScript(const void *gate) {
    __block bool sent = false;
    onMain(^{
        // System Events resolves a keystroke before applying Command. On
        // “QWERTY ⌘” layouts use the physical QWERTY V instead.
        TISInputSourceRef input = TISCopyCurrentKeyboardInputSource();
        NSString *name = input ? (__bridge NSString *)TISGetInputSourceProperty(input, kTISPropertyLocalizedName) : nil;
        BOOL qwerty = [name hasSuffix:@"⌘"];
        if (input) CFRelease(input);
        NSString *source = qwerty
            ? @"tell application \"System Events\" to key code 9 using command down"
            : @"tell application \"System Events\" to keystroke \"v\" using command down";
        NSAppleScript *script = [[NSAppleScript alloc] initWithSource:source];
        NSDictionary *error = nil;
        if (![script compileAndReturnError:&error] || !si_authorize(gate)) return;
        [script executeAndReturnError:&error];
        sent = error == nil;
    });
    return sent;
}

typedef struct {
    CGEventSourceRef source;
    const void *gate, *active;
    bool posted;
} Sender;

// Prepare an entire stroke before authorizing it. Once a modifier or character
// goes down, always post its release, even if cancellation arrives mid-chord.
static bool postStroke(Sender *sender, CGKeyCode key, CGEventFlags modifier,
                       const UniChar *units, size_t count) {
    if (sender->posted) [NSThread sleepForTimeInterval:units ? 0.010 : 0.005];
    CGKeyCode modKey = modifier == kCGEventFlagMaskCommand ? kVK_Command : kVK_Shift;
    CGEventSourceRef source = sender->source;
    id events[] = {
        modifier ? CFBridgingRelease(CGEventCreateKeyboardEvent(source, modKey, true)) : nil,
        CFBridgingRelease(CGEventCreateKeyboardEvent(source, key, true)),
        CFBridgingRelease(CGEventCreateKeyboardEvent(source, key, false)),
        modifier ? CFBridgingRelease(CGEventCreateKeyboardEvent(source, modKey, false)) : nil,
    };
    int first = modifier ? 0 : 1, end = 4 - first;
    for (int i = first; i < end; i++) {
        if (!events[i]) return false;
        CGEventSetFlags((__bridge CGEventRef)events[i], i == 3 ? 0 : modifier);
    }
    if (units) {
        CGEventRef down = (__bridge CGEventRef)events[1];
        CGEventKeyboardSetUnicodeString(down, count, units);
        // A Unicode CR with Shift requests a line break, not a Return shortcut.
        if (units[0] == '\r') CGEventSetFlags(down, kCGEventFlagMaskShift);
    }
    if (!si_authorize(sender->posted ? sender->active : sender->gate)) return false;
    for (int i = first; i < end; i++) {
        if (i && modifier == kCGEventFlagMaskCommand) [NSThread sleepForTimeInterval:0.010];
        CGEventPost(kCGHIDEventTap, (__bridge CGEventRef)events[i]);
    }
    sender->posted = true;
    return true;
}

static bool typeUnicode(Sender *sender, NSString *text) {
    // Reject C0/C1 controls before the first event, without rejecting format
    // characters such as the joiners in emoji sequences.
    NSMutableCharacterSet *invalid = [NSMutableCharacterSet new];
    [invalid addCharactersInRange:NSMakeRange(0, 0x20)];
    [invalid addCharactersInRange:NSMakeRange(0x7f, 0x21)];
    [invalid removeCharactersInString:@"\n\t"];
    if ([text rangeOfCharacterFromSet:invalid].location != NSNotFound) return false;

    enum { ChunkUnits = 20 };
    NSUInteger length = text.length;
    for (NSUInteger start = 0; start < length;) {
        UniChar units[ChunkUnits];
        size_t count = 0;
        while (count < ChunkUnits && start + count < length) {
            UniChar c = [text characterAtIndex:start + count];
            if (c == '\n' || c == '\t') {
                if (!count) units[count++] = c == '\n' ? '\r' : '\t';
                break;
            }
            if (count == ChunkUnits - 1 && CFStringIsSurrogateHighCharacter(c)) break;
            units[count++] = c;
        }
        if (!postStroke(sender, kVK_Space, 0, units, count)) return false;
        start += count;
    }
    return sender->posted;
}

// Pack the Shift bit above the seven-bit virtual key code. Only single,
// printable characters produced without Option or a dead key are usable.
enum { Shifted = 128 };
typedef NSDictionary<NSString *, NSNumber *> SIPhysicalKeys;

static SIPhysicalKeys *physicalKeys(void) {
    NSMutableDictionary *keys = [NSMutableDictionary dictionary];
    withLayout(false, ^(const UCKeyboardLayout *layout, UInt32 type) {
        UniChar units[LayoutUnits];
        for (unsigned stroke = 0; stroke < 2 * Shifted; stroke++) {
            UniCharCount count = translateKey(layout, type, stroke % Shifted,
                                               stroke >= Shifted ? shiftKey : 0, units);
            if (!count) continue;
            NSString *s = [NSString stringWithCharacters:units length:count];
            if ([s rangeOfComposedCharacterSequenceAtIndex:0].length != count ||
                [s rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) continue;
            if (count > 1) s = s.precomposedStringWithCanonicalMapping;
            if (!keys[s]) keys[s] = @(stroke); // prefer unshifted keys
        }
    });
    if (!keys.count) return nil;
    keys[@"\n"] = @(kVK_Return);
    keys[@"\t"] = @(kVK_Tab);
    return keys;
}

static NSString *nextCharacter(NSString *text, NSUInteger *index) {
    NSRange range = [text rangeOfComposedCharacterSequenceAtIndex:*index];
    *index = NSMaxRange(range);
    NSString *s = [text substringWithRange:range];
    return range.length > 1 ? s.precomposedStringWithCanonicalMapping : s;
}

static bool postPhysical(Sender *sender, NSNumber *key) {
    unsigned stroke = key.unsignedIntValue;
    return postStroke(sender, stroke % Shifted, stroke >= Shifted ? kCGEventFlagMaskShift : 0, NULL, 0);
}

static int32_t typePhysical(Sender *sender, NSString *text) {
    SIPhysicalKeys *keys = physicalKeys();
    if (!keys) return 0;
    NSDictionary *substitutions = @{
        @"’": @"'", @"‘": @"'", @"ʼ": @"'", @"“": @"\"", @"”": @"\"", @"„": @"\"",
        @"—": @"-", @"–": @"-", @"−": @"-", @"‑": @"-", @"…": @"...",
        @"\u00a0": @" ", @"\u202f": @" ", @"\u2009": @" ",
        @"ß": @"ss", @"ẞ": @"SS", @"æ": @"ae", @"Æ": @"AE", @"œ": @"oe", @"Œ": @"OE",
        @"ø": @"o", @"Ø": @"O", @"ł": @"l", @"Ł": @"L",
    };
    NSLocale *locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    NSMutableArray<NSNumber *> *replacement = [NSMutableArray array];
    bool lossy = false;
    for (NSUInteger i = 0; i < text.length;) @autoreleasepool {
        NSString *s = nextCharacter(text, &i);
        NSNumber *key = keys[s];
        if (key) {
            if (!postPhysical(sender, key)) return 0;
            continue;
        }
        lossy = true;
        NSString *folded = substitutions[s] ?: [s stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:locale];
        if ([folded isEqualToString:s]) continue;
        // Never emit only part of an approximation if a key is missing.
        [replacement removeAllObjects];
        for (NSUInteger j = 0; j < folded.length;) {
            NSNumber *part = keys[nextCharacter(folded, &j)];
            if (!part) {
                [replacement removeAllObjects];
                break;
            }
            [replacement addObject:part];
        }
        for (NSNumber *part in replacement) {
            if (!postPhysical(sender, part)) return 0;
        }
    }
    if (!sender->posted) return 0;
    return lossy ? 2 : 1;
}

int32_t si_send(int32_t method, const char *utf8, size_t size, const void *gate, const void *active) {
    @autoreleasepool {
        if (method == SI_APPLE_SCRIPT) return pasteWithScript(gate);
        NSString *text = nil;
        if (method == SI_TYPE_TEXT || method == SI_TYPE_KEYS) {
            text = [[NSString alloc] initWithBytes:utf8 length:size encoding:NSUTF8StringEncoding];
            if (!text.length) return 0;
            if ([text containsString:@"\r"]) {
                text = [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
                text = [text stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
            }
        }
        Sender sender = {CGEventSourceCreate(kCGEventSourceStatePrivate), gate, active, false};
        if (!sender.source) return 0;
        int32_t result = 0;
        switch (method) {
            case SI_PASTE: result = postStroke(&sender, commandV(), kCGEventFlagMaskCommand, NULL, 0); break;
            case SI_TYPE_TEXT: result = typeUnicode(&sender, text); break;
            case SI_TYPE_KEYS: result = typePhysical(&sender, text); break;
        }
        CFRelease(sender.source);
        return result;
    }
}
