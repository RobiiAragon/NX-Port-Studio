// Internal native HTTPS boundary. Never exposed to the guest HLE symbol table.
#pragma once
#import <Foundation/Foundation.h>
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include "nextendo_account.h"

// The embedder's account API transport, or NULL: requests then carry this process's
// own OAuth bearer. With a transport, the bearer is nil and the identity binds the
// validated NEX record instead.
dm_nextendo_api_provider dm_nextendo_api_transport_provider(void);
// OAuth only, for the closed me/identity, friends/friends, presence/presence
// resource/scope mapping. A NEX proof is never an account API fallback.
NSString *dm_nextendo_api_bearer(const char *resource);
NSData *dm_nextendo_api_identity(const char *resource);
// Memory-only presence authorization. Never reads storage or calls a provider.
// A nonzero generation identifies this validated proof's current local lifetime.
NSString *dm_nextendo_api_passive_bearer(uint64_t *generation);
bool dm_nextendo_api_passive_valid(NSString *proof, uint64_t generation);
// The same memory-only authorization for the friends scope: the notification poll's GET friends.
NSString *dm_nextendo_api_passive_friends_bearer(uint64_t *generation);
bool dm_nextendo_api_passive_friends_valid(NSString *proof, uint64_t generation);
bool dm_nextendo_api_baas_namespace(const char *kind);
uint32_t dm_nextendo_api_baas_id(uint64_t *output);
// Only the canonical provider's friends, me and presence resources are admitted.
uint32_t dm_nextendo_api_request(const char *resource, const uint8_t *body, size_t body_size,
                               uint8_t *output, size_t capacity, size_t *output_size);
// Passive canonical transport, authorized by a current memory snapshot: presence (with a body,
// the presence proof) or friends (GET, the friends proof). The caller retains the exact
// proof/generation across publication and completion.
uint32_t dm_nextendo_api_request_passive(const char *resource, const uint8_t *body, size_t body_size,
    uint8_t *output, size_t capacity, size_t *output_size, NSString *proof, uint64_t generation);
#ifdef DM_NEXTENDO_API_TEST
typedef bool (*dm_nextendo_api_transport)(const char *url, const char *method, const char *authorization,
    const uint8_t *body, size_t body_size, uint8_t *output, size_t capacity, size_t *size, unsigned *status);
void dm_nextendo_api_test_transport(dm_nextendo_api_transport transport);
#endif
