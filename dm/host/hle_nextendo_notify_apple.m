// In-game Nextendo notifications: "<friend> is online", "<friend> is playing <game>", "<friend> sent you a friend request".
// Nextendo has no push channel, so this is a bounded poll of GET /api/friends, the same for every game on Mac and iOS:
// - every POLL_SECONDS while signed in; after a failure the wait doubles up to BACKOFF_MAX; while no passive friends proof
//   exists (the game has not signed in yet, or this account has no friends scope) only the memory snapshot is checked.
// - the request is passive (dm_nextendo_api_request_passive): it is authorized by the credential the game already read,
//   never by a Keychain or provider read of its own. With Studio's agent (Mac) the agent sends it and every port shares
//   the agent's one friends snapshot, the one its hub polls (NextendoAgentServer.swift friendsSnapshot).
// - pictures come from GET /api/avatar (dm_nextendo_avatar), fetched once per friend per process.
// The rules: the first list of an account only records what is true; a friend counts as offline after two offline polls
// in a row (a single offline poll is often a presence switch); a friend who starts another game is announced again.
#import "nextendo_api_apple.h"
#include "nextendo_notify.h"
#include "nextendo_account.h"
#include "game_profile.h"
#include <TargetConditionals.h>
#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <strings.h>
#include <pthread.h>
#include <stdatomic.h>
#include <string.h>
#include <unistd.h>

enum { POLL_SECONDS = 30, SIGNED_OUT_SECONDS = 10, BACKOFF_MAX = 600, FRIENDS_MAX = 1024 * 1024, AVATAR_MAX = 0x20000, ROWS_MAX = 1024 };

static void notify_trace(const char *format, ...) __attribute__((format(printf, 1, 2)));
// Counts and results only (DM_ACCOUNT_TRACE=1, at most 32 lines): never an ID, a name or a body.
static void notify_trace(const char *format, ...) {
    static _Atomic unsigned lines; const char *flag = getenv("DM_ACCOUNT_TRACE");
    if (!flag || strcmp(flag, "1") || atomic_fetch_add(&lines, 1) >= 32) return;
    int saved = errno; va_list arguments; va_start(arguments, format);
    fputs("[account-trace] ", stderr); vfprintf(stderr, format, arguments); fputc('\n', stderr);
    va_end(arguments); errno = saved;
}

static bool pid_value(id value, uint64_t *output) {
    if (![value isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()) return false;
    NSString *text = [value stringValue]; if (!text.length || text.length > 20) return false;
    uint64_t result = 0;
    for (NSUInteger i = 0; i < text.length; i++) { unichar c = [text characterAtIndex:i];
        if (c < '0' || c > '9' || result > (UINT64_MAX - (c - '0')) / 10) return false; result = result * 10 + (c - '0'); }
    *output = result; return result != 0;
}
static uint64_t title_value(id value) {
    if (![value isKindOfClass:NSString.class] || [value length] != 16) return 0;
    uint64_t result = 0;
    for (NSUInteger i = 0; i < 16; i++) { unichar c = [value characterAtIndex:i]; unsigned digit;
        if (c >= '0' && c <= '9') digit = c - '0'; else if (c >= 'a' && c <= 'f') digit = c - 'a' + 10; else if (c >= 'A' && c <= 'F') digit = c - 'A' + 10; else return 0;
        result = (result << 4) | digit; }
    return result;
}
// The provider's display name (the console nickname), else the username: at most DM_NOTIFY_NAME characters, no controls.
static bool display_name(NSDictionary *row, char *output, size_t size) {
    for (NSString *key in @[@"name", @"username"]) {
        id value = row[key]; if (![value isKindOfClass:NSString.class] || ![value length]) continue;
        NSMutableString *clean = [NSMutableString new]; __block NSUInteger characters = 0;
        [value enumerateSubstringsInRange:NSMakeRange(0, [value length]) options:NSStringEnumerationByComposedCharacterSequences
            usingBlock:^(NSString *part, NSRange range, NSRange enclosing, BOOL *stop) {
                (void)range; (void)enclosing;
                if (characters >= DM_NOTIFY_NAME) { *stop = YES; return; }
                if ([part rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) return;
                [clean appendString:part]; characters++;
            }];
        NSString *trimmed = [clean stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        const char *utf8 = trimmed.UTF8String;
        if (utf8 && *utf8 && strlen(utf8) < size) { memcpy(output, utf8, strlen(utf8) + 1); return true; }
    }
    return false;
}

typedef struct { unsigned status, offline_polls; uint64_t announced; } friend_state;
static pthread_mutex_t diff_lock = PTHREAD_MUTEX_INITIALIZER;
static uint64_t known_generation;
static NSMutableDictionary<NSNumber *, NSValue *> *known_friends;
static NSSet<NSNumber *> *known_requests;

size_t dm_nextendo_notify_diff(const void *json, size_t size, uint64_t generation, dm_notify_event *events, size_t capacity) { @autoreleasepool {
    if (!json || !size || size > FRIENDS_MAX || !generation || (capacity && !events)) return 0;
    id root = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytesNoCopy:(void *)json length:size freeWhenDone:NO] options:0 error:nil];
    id rows = [root isKindOfClass:NSDictionary.class] ? root[@"friends"] : nil;
    id incoming = [root isKindOfClass:NSDictionary.class] ? root[@"requests"] : nil;
    if (![rows isKindOfClass:NSArray.class] || [rows count] > ROWS_MAX) return 0;
    if (incoming && incoming != NSNull.null && (![incoming isKindOfClass:NSArray.class] || [incoming count] > ROWS_MAX)) return 0;
    if (![incoming isKindOfClass:NSArray.class]) incoming = @[];
    pthread_mutex_lock(&diff_lock);
    bool baseline = generation != known_generation || !known_friends;
    NSMutableDictionary<NSNumber *, NSValue *> *next = [NSMutableDictionary new];
    size_t count = 0;
    for (id row in rows) {
        uint64_t pid = 0; if (![row isKindOfClass:NSDictionary.class] || !pid_value(row[@"pid"], &pid) || next[@(pid)]) continue;
        id presence = row[@"presence"]; unsigned status = 0; uint64_t title = 0;
        if ([presence isKindOfClass:NSDictionary.class]) {
            id value = presence[@"status"];
            if ([value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID()) status = [value intValue] == 1 ? 1 : [value intValue] == 2 ? 2 : 0;
            if (status == 2) title = title_value(presence[@"app_id"]);
        }
        friend_state state = {0}; NSValue *old = baseline ? nil : known_friends[@(pid)];
        if (old) [old getValue:&state size:sizeof state];
        bool was_online = old && state.status;
        dm_toast_kind kind = DM_TOAST_ONLINE; bool announce = false;
        if (!status) {
            // Offline only after a second offline poll: the first keeps the friend as they were.
            if (was_online && ++state.offline_polls < 2) { next[@(pid)] = [NSValue valueWithBytes:&state objCType:@encode(friend_state)]; continue; }
            state = (friend_state){0};
        } else {
            if (!was_online) { announce = !baseline; kind = status == 2 ? DM_TOAST_PLAYING : DM_TOAST_ONLINE; state.announced = title; }
            else if (status == 2 && title && title != state.announced) { announce = true; kind = DM_TOAST_PLAYING; state.announced = title; }
            state.status = status; state.offline_polls = 0;
        }
        next[@(pid)] = [NSValue valueWithBytes:&state objCType:@encode(friend_state)];
        if (announce && count < capacity) {
            dm_notify_event *event = &events[count]; memset(event, 0, sizeof *event);
            if (!display_name(row, event->name, sizeof event->name)) continue;
            event->kind = kind; event->pid = pid; event->title = kind == DM_TOAST_PLAYING ? title : 0; count++;
        }
    }
    NSMutableSet<NSNumber *> *requests = [NSMutableSet new];
    for (id row in incoming) {
        uint64_t pid = 0; if (![row isKindOfClass:NSDictionary.class] || !pid_value(row[@"pid"], &pid)) continue;
        bool fresh = ![requests containsObject:@(pid)] && !baseline && ![known_requests containsObject:@(pid)];
        [requests addObject:@(pid)];
        if (fresh && count < capacity) {
            dm_notify_event *event = &events[count]; memset(event, 0, sizeof *event);
            if (!display_name(row, event->name, sizeof event->name)) continue;
            event->kind = DM_TOAST_REQUEST; event->pid = pid; count++;
        }
    }
    known_generation = generation; known_friends = next; known_requests = requests;
    pthread_mutex_unlock(&diff_lock);
    return count;
} }

// Studio's languages, as its agent words its notifications (NextendoAgentHub.swift NextendoHubText).
static const char *const texts[][5] = {
    // language, online, playing %s, playing a game, friend request
    {"en", "Is online", "Is playing %s", "Is playing a game", "Sent you a friend request"},
    {"es", "Est\xC3\xA1 en l\xC3\xADnea", "Est\xC3\xA1 jugando a %s", "Est\xC3\xA1 jugando", "Te envi\xC3\xB3 una solicitud de amistad"},
    {"fr", "Est en ligne", "Joue \xC3\xA0 %s", "Est en train de jouer", "T'a envoy\xC3\xA9 une demande d'ami"},
    {"ja", "\xE3\x82\xAA\xE3\x83\xB3\xE3\x83\xA9\xE3\x82\xA4\xE3\x83\xB3\xE3\x81\xA7\xE3\x81\x99", "%s \xE3\x82\x92\xE3\x83\x97\xE3\x83\xAC\xE3\x82\xA4\xE4\xB8\xAD",
     "\xE3\x82\xB2\xE3\x83\xBC\xE3\x83\xA0\xE3\x82\x92\xE3\x83\x97\xE3\x83\xAC\xE3\x82\xA4\xE4\xB8\xAD",
     "\xE3\x83\x95\xE3\x83\xAC\xE3\x83\xB3\xE3\x83\x89\xE7\x94\xB3\xE8\xAB\x8B\xE3\x81\x8C\xE5\xB1\x8A\xE3\x81\x8D\xE3\x81\xBE\xE3\x81\x97\xE3\x81\x9F"},
    {"zh", "\xE5\x9C\xA8\xE7\xBA\xBF", "\xE6\xAD\xA3\xE5\x9C\xA8\xE7\x8E\xA9 %s", "\xE6\xAD\xA3\xE5\x9C\xA8\xE7\x8E\xA9\xE6\xB8\xB8\xE6\x88\x8F",
     "\xE5\x90\x91\xE4\xBD\xA0\xE5\x8F\x91\xE9\x80\x81\xE4\xBA\x86\xE5\xA5\xBD\xE5\x8F\x8B\xE8\xAF\xB7\xE6\xB1\x82"},
};
void dm_nextendo_notify_text(const dm_notify_event *event, const char *game, const char *const *languages, size_t language_count,
                             char *detail, size_t detail_size) {
    if (!detail || !detail_size) return; detail[0] = 0; if (!event) return;
    const char *const *table = texts[0];
    for (size_t i = 0; i < language_count && table == texts[0]; i++) {
        const char *code = languages ? languages[i] : NULL; if (!code) continue;
        size_t found = 0;
        for (size_t j = 0; j < sizeof texts / sizeof *texts; j++) if (!strncasecmp(code, texts[j][0], 2)) { found = j + 1; break; }
        if (found) table = texts[found - 1];
    }
    if (event->kind == DM_TOAST_REQUEST) snprintf(detail, detail_size, "%s", table[4]);
    else if (event->kind == DM_TOAST_ONLINE) snprintf(detail, detail_size, "%s", table[1]);
    else if (game && *game) snprintf(detail, detail_size, table[2], game);
    else snprintf(detail, detail_size, "%s", table[3]);
}

// The name of a game: this port's own, or on the Mac the installed port for that title (a Mac port's Info.plist DMTitleID and
// display name, as Studio's Library reads them). The provider's presence carries only the title ID.
static NSString *bundle_name(NSDictionary *info) {
    for (NSString *key in @[@"CFBundleDisplayName", @"CFBundleName"]) { id value = info[key]; if ([value isKindOfClass:NSString.class] && [value length]) return value; }
    return nil;
}
static NSString *game_name(uint64_t title) {
    if (!title) return nil;
    if (title == strtoull(DM_GAME_ID, NULL, 16)) return bundle_name(NSBundle.mainBundle.infoDictionary);
#if TARGET_OS_OSX
    static NSDictionary<NSNumber *, NSString *> *installed; static NSDate *scanned;
    if (!installed[@(title)] && (!scanned || -scanned.timeIntervalSinceNow > 600)) {
        NSMutableDictionary *names = [NSMutableDictionary new]; NSFileManager *fm = NSFileManager.defaultManager;
        for (NSString *folder in @[@"/Applications", [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"]]) {
            for (NSString *entry in [fm contentsOfDirectoryAtPath:folder error:nil] ?: @[]) {
                if (![entry.pathExtension.lowercaseString isEqual:@"app"] || [entry hasPrefix:@"."]) continue;
                NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[[folder stringByAppendingPathComponent:entry] stringByAppendingPathComponent:@"Contents/Info.plist"]];
                uint64_t id_ = title_value(info[@"DMTitleID"]); NSString *name = bundle_name(info);
                if (id_ && name && (!names[@(id_)] || [info[@"DMPrimaryHost"] isEqual:@YES])) names[@(id_)] = name;
            }
        }
        installed = names; scanned = [NSDate date];
    }
    return installed[@(title)];
#else
    return nil;
#endif
}

static void announce(const dm_notify_event *event) { @autoreleasepool {
    NSString *game = event->kind == DM_TOAST_PLAYING ? game_name(event->title) : nil;
    NSArray<NSString *> *preferred = NSLocale.preferredLanguages; const char *codes[8]; size_t n = 0;
    for (NSString *code in preferred) { if (n == 8) break; if (code.UTF8String) codes[n++] = code.UTF8String; }
    char detail[512]; dm_nextendo_notify_text(event, game.UTF8String, codes, n, detail, sizeof detail);
    static uint8_t picture[AVATAR_MAX]; size_t picture_size = 0;
    bool has_picture = !dm_nextendo_avatar(event->pid, picture, sizeof picture, &picture_size) && picture_size;
    dm_toast_show(event->kind, event->name, detail, has_picture ? picture : NULL, has_picture ? picture_size : 0);
} }

// One poll; returns the seconds to wait before the next.
typedef struct { uint8_t *buffer; unsigned failures; bool signed_in; } poll_state;
static unsigned poll_once(poll_state *state) { @autoreleasepool {
    uint64_t generation = 0; NSString *proof = dm_nextendo_api_passive_friends_bearer(&generation);
    if (!proof) { if (state->signed_in) notify_trace("op=notify.poll state=signed-out"); state->signed_in = false; state->failures = 0; return SIGNED_OUT_SECONDS; }
    if (!state->signed_in) notify_trace("op=notify.poll state=signed-in");
    state->signed_in = true; size_t size = 0;
    if (dm_nextendo_api_request_passive("friends", NULL, 0, state->buffer, FRIENDS_MAX, &size, proof, generation) || !size) {
        if (!(state->failures & (state->failures + 1))) notify_trace("op=notify.poll result=failed failures=%u", state->failures + 1);
        state->failures++;
        unsigned wait = POLL_SECONDS << (state->failures < 5 ? state->failures : 5);
        return wait < BACKOFF_MAX ? wait : BACKOFF_MAX;
    }
    state->failures = 0;
    dm_notify_event events[DM_NOTIFY_EVENTS];
    size_t count = dm_nextendo_notify_diff(state->buffer, size, generation, events, DM_NOTIFY_EVENTS);
    if (count) notify_trace("op=notify.poll events=%zu", count);
    for (size_t i = 0; i < count; i++) announce(&events[i]);
    return POLL_SECONDS;
} }
#ifdef DM_NEXTENDO_NOTIFY_TEST
unsigned dm_nextendo_notify_poll_once(void) {
    static poll_state state; if (!state.buffer) state.buffer = malloc(FRIENDS_MAX);
    return state.buffer ? poll_once(&state) : 0;
}
#endif
static void *notify_poll(void *unused) {
    (void)unused; poll_state state = {.buffer = malloc(FRIENDS_MAX)};
    if (!state.buffer) return NULL;
    // The first poll waits too: the game's own sign-in and first frames come first.
    for (unsigned wait = SIGNED_OUT_SECONDS;; wait = poll_once(&state)) sleep(wait);
    return NULL;
}
static void notify_start(void) {
    const char *disabled = getenv("DM_NEXTENDO_NOTIFY");
    if (disabled && !strcmp(disabled, "0")) return;
    pthread_t thread; pthread_attr_t attributes; pthread_attr_init(&attributes); pthread_attr_setdetachstate(&attributes, PTHREAD_CREATE_DETACHED);
    if (pthread_create(&thread, &attributes, notify_poll, NULL)) notify_trace("op=notify.poll result=no-thread");
    pthread_attr_destroy(&attributes);
}
void dm_nextendo_notify_start(void) { static pthread_once_t once = PTHREAD_ONCE_INIT; pthread_once(&once, notify_start); }
