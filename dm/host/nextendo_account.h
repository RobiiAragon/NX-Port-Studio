// Native account bridge. Credentials stay in the local user's Keychain / authorized device document.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum { DM_ACCOUNT_OK = 0, DM_ACCOUNT_FAIL = 0x2a2 };
// Test / embedding provider, installed before guest startup. It copies schema-1 JSON
// into the bounded caller buffer. No token is accepted through the environment.
typedef bool (*dm_nextendo_credential_provider)(uint8_t *buffer, size_t capacity, size_t *size);
void dm_nextendo_set_credential_provider(dm_nextendo_credential_provider provider);
// Embedding host's account API transport (the Mac Nextendo agent, docs/nextendo-agent.md):
// one canonical me/friends/presence request made with the embedder's own authorization,
// so this process holds no OAuth grant. *status is the HTTP status; false means nothing
// reached the provider. Install it with a memory-only credential provider (never a
// storage read): passive presence then reads that provider, as an explicit read would.
typedef bool (*dm_nextendo_api_provider)(const char *resource, const uint8_t *body, size_t body_size,
    uint8_t *output, size_t capacity, size_t *size, unsigned *status);
void dm_nextendo_set_api_provider(dm_nextendo_api_provider provider);
// A host that signs out/replaces stored credentials in this process must invalidate
// passive social authorization. This does not read storage or revoke a server token.
void dm_nextendo_account_invalidate_social(void);
// Local presentation only, from the already validated in-memory snapshot.
// Never reads storage or a provider; valid cached names remain usable offline.
bool dm_nextendo_account_cached_nickname(char nickname[33]);
// Bundle metadata is read from the original game's CFBundleShortVersionString.
// An embedding host may provide its actual version before guest startup (not an update substitute).
void dm_nextendo_set_game_version(const char *version);
uint32_t dm_nextendo_account_available(uint8_t *out);
uint32_t dm_nextendo_account_id(uint64_t *out);
// The provider PID of the signed-in account (the credential's), whatever ID namespace the game uses.
uint32_t dm_nextendo_account_pid(uint64_t *out);
// A player's profile picture (a JPEG) by provider PID: *size is the picture's size whenever there is one; the copy needs capacity for it.
uint32_t dm_nextendo_avatar(uint64_t pid, uint8_t *output, size_t capacity, size_t *size);
uint32_t dm_nextendo_account_ensure(void);
// Explicit host UI action only. Validate local access without enabling network
// services; unlike availability, this read may ask the OS for authorization.
uint32_t dm_nextendo_account_authorize_local(void);
uint32_t dm_nextendo_account_load_token(uint64_t *size, char *buffer, uint64_t capacity);
// Public PKCS#1 RSA key for verifying this process's local envelope signature.
// This does not claim registration with Nintendo or a Nextendo JWKS service.
uint32_t dm_nextendo_copy_public_signing_key(void *buffer, uint64_t capacity, uint64_t *size);
void dm_nextendo_async_construct(void *object);
void dm_nextendo_async_destroy(void *object);
void *dm_nextendo_async_move(void *object, void *source);
void dm_nextendo_async_swap(void *object, void *other);
uint32_t dm_nextendo_async_ensure(void *object);
// Execute an actual service operation with the same cancellation, move and
// completion-event lifetimes as account requests. The callback may block.
typedef uint32_t (*dm_nextendo_async_operation)(const void *context);
uint32_t dm_nextendo_async_execute(void *object, dm_nextendo_async_operation operation, const void *context);
uint32_t dm_nextendo_async_cancel(void *object);
uint32_t dm_nextendo_async_done(void *object, uint8_t *out);
uint32_t dm_nextendo_async_result(void *object);
bool dm_nextendo_async_valid(void *object);
uint64_t dm_nextendo_async_lifetime(void *object);
uint32_t dm_nextendo_async_attach(void *object, uint64_t lifetime, uint64_t event_binding);
