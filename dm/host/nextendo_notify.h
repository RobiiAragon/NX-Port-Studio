// In-game Nextendo notifications: a bounded friends poll (hle_nextendo_notify_apple.m) and the toast the
// front end draws over the game picture (hle_nextendo_toast_apple.m). The same for every game, Mac and iOS.
#pragma once
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

typedef enum { DM_TOAST_ONLINE, DM_TOAST_PLAYING, DM_TOAST_REQUEST } dm_toast_kind;
enum { DM_NOTIFY_NAME = 64, DM_NOTIFY_EVENTS = 4 };
typedef struct {
    dm_toast_kind kind;
    uint64_t pid;
    uint64_t title;              // DM_TOAST_PLAYING: the friend's title ID, 0 when the presence names none
    char name[DM_NOTIFY_NAME * 4 + 1];   // UTF-8, at most DM_NOTIFY_NAME characters
} dm_notify_event;

// Starts the poll once per process (dm_nextendo_social_presence_start calls it; Nextendo mode only).
void dm_nextendo_notify_start(void);
// One GET /api/friends document ({friends, requests, sent}) against the previous one of the same account
// generation: writes at most capacity events and returns their count. The first document of a generation
// only records what is already true. A malformed document changes nothing and returns 0.
size_t dm_nextendo_notify_diff(const void *json, size_t size, uint64_t generation, dm_notify_event *events, size_t capacity);
// The two lines of a toast in the person's language (Studio's: en, es, fr, ja, zh-Hans); game may be NULL.
void dm_nextendo_notify_text(const dm_notify_event *event, const char *game, const char *const *languages, size_t language_count,
                             char *detail, size_t detail_size);

// Shows a toast over the game picture: title (the friend's name), detail, an optional JPEG picture. Any thread:
// the front end copies the arguments and draws on its main thread with Core Animation, so the game's frames and
// their pacing are untouched. Toasts queue (at most DM_TOAST_QUEUE waiting); nothing is shown without a window.
enum { DM_TOAST_QUEUE = 6 };
void dm_toast_show(dm_toast_kind kind, const char *title, const char *detail, const void *jpeg, size_t jpeg_size);
