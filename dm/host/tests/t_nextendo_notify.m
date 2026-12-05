// In-game Nextendo notifications: the friends diff, its text and one passive poll, with a synthetic proof and documents only.
#import "../nextendo_api_apple.h"
#include "../nextendo_notify.h"
#include <stdio.h>
#include <string.h>
static int checks, failures;
#define CHECK(x) do { checks++; if (!(x)) { failures++; fprintf(stderr, "notify check failed at %d\n", __LINE__); } } while (0)
unsigned dm_nextendo_notify_poll_once(void);

// The host's passive transport, stubbed: a friends proof while linked, the document below for GET friends.
static bool linked; static unsigned requests, avatars, toasts; static uint64_t proof_generation = 5;
static const char *document; static bool request_fails;
NSString *dm_nextendo_api_passive_friends_bearer(uint64_t *generation) { *generation = linked ? proof_generation : 0; return linked ? @"synthetic-friends-proof" : nil; }
uint32_t dm_nextendo_api_request_passive(const char *resource, const uint8_t *body, size_t body_size, uint8_t *output, size_t capacity,
                                         size_t *output_size, NSString *proof, uint64_t generation) {
    requests++; *output_size = 0;
    CHECK(!strcmp(resource, "friends") && !body && !body_size && [proof isEqual:@"synthetic-friends-proof"] && generation == proof_generation);
    if (request_fails || !document || strlen(document) > capacity) return 1;
    memcpy(output, document, strlen(document)); *output_size = strlen(document); return 0;
}
uint32_t dm_nextendo_avatar(uint64_t pid, uint8_t *output, size_t capacity, size_t *size) {
    avatars++; *size = 0;
    if (pid != 1800000001ull || capacity < 4) return 1;
    memcpy(output, "\xFF\xD8\xFF\xD9", 4); *size = 4; return 0;
}
static dm_toast_kind last_kind; static char last_title[300], last_detail[300]; static size_t last_picture;
void dm_toast_show(dm_toast_kind kind, const char *title, const char *detail, const void *jpeg, size_t jpeg_size) {
    toasts++; last_kind = kind; snprintf(last_title, sizeof last_title, "%s", title); snprintf(last_detail, sizeof last_detail, "%s", detail);
    last_picture = jpeg ? jpeg_size : 0;
}

static size_t diff(const char *json, uint64_t generation, dm_notify_event *events) {
    return dm_nextendo_notify_diff(json, strlen(json), generation, events, DM_NOTIFY_EVENTS);
}
#define FRIEND(pid, name, status, app) "{\"pid\":" #pid ",\"name\":\"" name "\",\"presence\":{\"status\":" #status ",\"app_id\":\"" app "\"}}"
#define WONDER "010015100b514000"
#define OTHER "0100152000022000"

static void diffs(void) {
    dm_notify_event e[DM_NOTIFY_EVENTS];
    // The first list of an account only records what is true: nobody is announced.
    CHECK(diff("{\"friends\":[" FRIEND(1800000001, "Ana", 2, WONDER) "," FRIEND(1800000002, "Ben", 0, "") "],\"requests\":[{\"pid\":1800000009,\"name\":\"Zoe\"}]}", 1, e) == 0);
    // Ben comes online in the menus; a new request arrives; the old one is not announced again.
    CHECK(diff("{\"friends\":[" FRIEND(1800000001, "Ana", 2, WONDER) "," FRIEND(1800000002, "Ben", 1, "") "],"
               "\"requests\":[{\"pid\":1800000009,\"name\":\"Zoe\"},{\"pid\":1800000010,\"username\":\"yuki\"}],\"sent\":[]}", 1, e) == 2);
    CHECK(e[0].kind == DM_TOAST_ONLINE && e[0].pid == 1800000002ull && !strcmp(e[0].name, "Ben") && !e[0].title);
    CHECK(e[1].kind == DM_TOAST_REQUEST && e[1].pid == 1800000010ull && !strcmp(e[1].name, "yuki"));
    // Ben starts a game: announced as playing it, once.
    const char *playing = "{\"friends\":[" FRIEND(1800000001, "Ana", 2, WONDER) "," FRIEND(1800000002, "Ben", 2, OTHER) "]}";
    CHECK(diff(playing, 1, e) == 1 && e[0].kind == DM_TOAST_PLAYING && e[0].title == 0x0100152000022000ull);
    CHECK(diff(playing, 1, e) == 0);
    // One offline poll is a presence switch, not a departure: back online, nothing is announced.
    CHECK(diff("{\"friends\":[" FRIEND(1800000001, "Ana", 0, "") "," FRIEND(1800000002, "Ben", 2, OTHER) "]}", 1, e) == 0);
    CHECK(diff(playing, 1, e) == 0);
    // Two offline polls are: Ana's return is announced, playing the game she plays.
    const char *gone = "{\"friends\":[" FRIEND(1800000001, "Ana", 0, "") "," FRIEND(1800000002, "Ben", 2, OTHER) "]}";
    CHECK(diff(gone, 1, e) == 0 && diff(gone, 1, e) == 0);
    CHECK(diff(playing, 1, e) == 1 && e[0].kind == DM_TOAST_PLAYING && e[0].pid == 1800000001ull && e[0].title == 0x010015100B514000ull);
    // Status 2 with no title still reads as playing; a friend new to the list who is online is announced.
    CHECK(diff("{\"friends\":[" FRIEND(1800000001, "Ana", 2, WONDER) "," FRIEND(1800000002, "Ben", 2, OTHER) "," FRIEND(1800000003, "Cy", 2, "") "]}", 1, e) == 1);
    CHECK(e[0].kind == DM_TOAST_PLAYING && !e[0].title && !strcmp(e[0].name, "Cy"));
    // Another account generation starts over with a baseline.
    CHECK(diff("{\"friends\":[" FRIEND(1800000004, "Dee", 2, WONDER) "],\"requests\":[{\"pid\":1800000011,\"name\":\"Eve\"}]}", 2, e) == 0);
    // Malformed documents change nothing: a missing list, a wrong type, not JSON, no generation.
    CHECK(diff("{\"requests\":[]}", 2, e) == 0 && diff("{\"friends\":{}}", 2, e) == 0 && diff("[", 2, e) == 0);
    CHECK(diff("{\"friends\":[],\"requests\":7}", 2, e) == 0 && dm_nextendo_notify_diff("{}", 2, 0, e, DM_NOTIFY_EVENTS) == 0);
    CHECK(dm_nextendo_notify_diff(NULL, 4, 2, e, DM_NOTIFY_EVENTS) == 0);
    CHECK(diff("{\"friends\":[" FRIEND(1800000004, "Dee", 2, WONDER) "," FRIEND(1800000005, "Fay", 1, "") "]}", 2, e) == 1 && e[0].pid == 1800000005ull);
    // Bad rows are skipped: a boolean, zero or string PID, a duplicate, no name, a name of controls only.
    CHECK(diff("{\"friends\":[{\"pid\":true,\"name\":\"X\",\"presence\":{\"status\":1}},{\"pid\":0,\"name\":\"X\",\"presence\":{\"status\":1}},"
               "{\"pid\":\"1800000020\",\"name\":\"X\",\"presence\":{\"status\":1}}," FRIEND(1800000004, "Dee", 2, WONDER) "," FRIEND(1800000004, "Dee", 0, "") ","
               "{\"pid\":1800000021,\"presence\":{\"status\":1}},{\"pid\":1800000022,\"name\":\"\\u0007\",\"presence\":{\"status\":1}}," FRIEND(1800000005, "Fay", 1, "") "]}", 2, e) == 0);
    // A burst keeps its first DM_NOTIFY_EVENTS; long names stop at DM_NOTIFY_NAME characters.
    CHECK(diff("{\"friends\":[],\"requests\":[{\"pid\":1,\"name\":\"a\"},{\"pid\":2,\"name\":\"b\"},{\"pid\":3,\"name\":\"c\"},{\"pid\":4,\"name\":\"d\"},"
               "{\"pid\":5,\"name\":\"\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9"
               "\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9"
               "\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\"}]}", 2, e) == 4);
    CHECK(diff("{\"friends\":[],\"requests\":[{\"pid\":6,\"name\":\"\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9"
               "\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9"
               "\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9"
               "\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\\u00e9\"}]}", 2, e) == 1 && strlen(e[0].name) == 2 * DM_NOTIFY_NAME);
}

static void texts(void) {
    dm_notify_event online = {.kind = DM_TOAST_ONLINE}, playing = {.kind = DM_TOAST_PLAYING}, request = {.kind = DM_TOAST_REQUEST};
    char detail[128]; const char *en[] = {"en-US"}, *es[] = {"es-MX"}, *unknown[] = {"de-DE", "fr-CA"}, *none[] = {"de"};
    dm_nextendo_notify_text(&online, NULL, en, 1, detail, sizeof detail); CHECK(!strcmp(detail, "Is online"));
    dm_nextendo_notify_text(&playing, "Game", en, 1, detail, sizeof detail); CHECK(!strcmp(detail, "Is playing Game"));
    dm_nextendo_notify_text(&playing, NULL, en, 1, detail, sizeof detail); CHECK(!strcmp(detail, "Is playing a game"));
    dm_nextendo_notify_text(&request, NULL, es, 1, detail, sizeof detail); CHECK(!strcmp(detail, "Te envi\xC3\xB3 una solicitud de amistad"));
    dm_nextendo_notify_text(&playing, "%s%n", unknown, 2, detail, sizeof detail); CHECK(!strcmp(detail, "Joue \xC3\xA0 %s%n"));   // a game name is data, never a format
    dm_nextendo_notify_text(&online, NULL, none, 1, detail, sizeof detail); CHECK(!strcmp(detail, "Is online"));
    dm_nextendo_notify_text(&request, NULL, NULL, 0, detail, 8); CHECK(!strcmp(detail, "Sent yo"));
}

static void polls(void) {
    // Signed out: no request; signed in: one passive GET friends a poll, the first only a baseline.
    linked = false; requests = 0; CHECK(dm_nextendo_notify_poll_once() == 10 && requests == 0);
    linked = true; document = "{\"friends\":[" FRIEND(1800000002, "Ben", 0, "") "],\"requests\":[]}";
    CHECK(dm_nextendo_notify_poll_once() == 30 && requests == 1 && toasts == 0);
    // A friend comes online: one toast with their picture, worded in the person's language (English or another of Studio's).
    document = "{\"friends\":[" FRIEND(1800000002, "Ben", 1, "") "],\"requests\":[{\"pid\":1800000001,\"name\":\"Ana\"}]}";
    CHECK(dm_nextendo_notify_poll_once() == 30 && toasts == 2 && avatars == 2);
    CHECK(last_kind == DM_TOAST_REQUEST && !strcmp(last_title, "Ana") && last_picture == 4 && strlen(last_detail) > 0);
    // Failures back off: 60, 120, 240, 480, then 600 at most; a success returns to 30.
    request_fails = true; unsigned waits[] = {60, 120, 240, 480, 600, 600};
    for (unsigned i = 0; i < 6; i++) CHECK(dm_nextendo_notify_poll_once() == waits[i]);
    request_fails = false; CHECK(dm_nextendo_notify_poll_once() == 30 && toasts == 2);
    // Signing out and back in (a new generation) starts with a baseline again.
    linked = false; CHECK(dm_nextendo_notify_poll_once() == 10);
    linked = true; proof_generation = 6; document = "{\"friends\":[" FRIEND(1800000002, "Ben", 2, WONDER) "],\"requests\":[]}";
    CHECK(dm_nextendo_notify_poll_once() == 30 && toasts == 2);
}

int main(void) { @autoreleasepool {
    diffs(); texts(); polls();
    printf("nextendo notify: %d checks, %d failed\n", checks, failures);
    return failures != 0;
} }
