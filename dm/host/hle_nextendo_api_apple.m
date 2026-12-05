// Original bounded canonical-provider HTTPS transport for social/account data.
// This uses normal system TLS, with no cookies, redirects or alternate origins.
#import "nextendo_api_apple.h"
#include "nextendo_account.h"
#include "account_trace.h"
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <limits.h>
#include <pthread.h>
#include <fcntl.h>
#include <errno.h>
#include <stdatomic.h>

void dm_guest_host_wait_begin(void);
void dm_guest_host_wait_end(void);
enum { API_MAX = 1024 * 1024 };

bool dm_nextendo_api_baas_namespace(const char *kind) { @autoreleasepool {
    if (!kind || (strcmp(kind,"account") && strcmp(kind,"friends"))) return false;
    const char *routes = getenv("DM_NEXTENDO_ROUTES");
    if (!routes || routes[0]!='/' || strnlen(routes,PATH_MAX)>=PATH_MAX) return false;
    NSString *path = [[[NSString stringWithUTF8String:routes] stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"manifest.json"];
    int fd=open(path.fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK); if(fd<0)return false;
    struct stat info; if (fstat(fd,&info) || !S_ISREG(info.st_mode) ||
        (info.st_uid!=geteuid() && info.st_uid!=0) || (info.st_mode&022) || info.st_size<=0 || info.st_size>65536) { close(fd); return false; }
    NSMutableData *bytes=[NSMutableData dataWithLength:(NSUInteger)info.st_size]; size_t done=0;
    while(done<bytes.length) { ssize_t n=read(fd,(uint8_t*)bytes.mutableBytes+done,bytes.length-done); if(n<0&&errno==EINTR)continue; if(n<=0){close(fd);return false;}done+=(size_t)n; }
    close(fd);
    id object = [NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil];
    if (![object isKindOfClass:NSDictionary.class] || ![object[@"identity"] isKindOfClass:NSDictionary.class]) return false;
    NSString *namespace = [NSString stringWithUTF8String:kind];
    return namespace && [object[@"identity"][namespace] isEqual:@"baas"];
} }

// The account's BAAS user ID: /api/me's "nsa", 16 hex digits, the ID a Switch on this account announces. An account without one (no "nsa",
// or null / empty) answers success with 0, and the caller stands in the provider PID, as ACNHRecomp (MIT) does for servers and accounts without
// the field (runtime/src/nextendo.cpp, network_service_account_id). A malformed field or a failed request is an error. Both answers are kept
// for the credential identity they were read with
static void baas_trace(const char *state) {
    static _Atomic(const char *) last; const char *flag=getenv("DM_ACCOUNT_TRACE");
    if(!flag||strcmp(flag,"1")||atomic_exchange(&last,state)==state)return;
    int saved=errno; fprintf(stderr,"[account-trace] op=api.me.nsa state=%s\n",state); errno=saved;
}
uint32_t dm_nextendo_api_baas_id(uint64_t *output) { @autoreleasepool {
    if (!output) return DM_ACCOUNT_FAIL; *output = 0;
    NSData *identity = dm_nextendo_api_identity("me"); if (!identity) return DM_ACCOUNT_FAIL;
    static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER; static NSData *cached_identity; static uint64_t cached_id;
    pthread_mutex_lock(&mutex); BOOL known = [cached_identity isEqual:identity]; uint64_t existing = cached_id; pthread_mutex_unlock(&mutex);
    if (known) { *output=existing; return 0; }
    uint8_t *buffer=malloc(API_MAX); if (!buffer) return DM_ACCOUNT_FAIL; size_t size=0;
    uint32_t result=dm_nextendo_api_request("me",NULL,0,buffer,API_MAX,&size);
    NSData *bytes=result?nil:[NSData dataWithBytes:buffer length:size]; free(buffer);
    id document=bytes?[NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil]:nil;
    if (![document isKindOfClass:NSDictionary.class] || ![identity isEqual:dm_nextendo_api_identity("me")]) return DM_ACCOUNT_FAIL;
    id field=document[@"nsa"]; uint64_t value=0;
    if (!field || field==NSNull.null || [field isEqual:@""]) baas_trace("absent");
    else {
        if (![field isKindOfClass:NSString.class] || [field length]>16) { baas_trace("invalid"); return DM_ACCOUNT_FAIL; }
        for (NSUInteger i=0;i<[field length];i++) { unichar c=[field characterAtIndex:i]; unsigned digit;
            if (c>='0' && c<='9') digit=c-'0'; else if(c>='a' && c<='f') digit=c-'a'+10; else if(c>='A' && c<='F') digit=c-'A'+10; else { baas_trace("invalid"); return DM_ACCOUNT_FAIL; }
            value=(value<<4)|digit;
        }
        baas_trace(value?"present":"absent");
    }
    pthread_mutex_lock(&mutex); cached_identity=identity; cached_id=value; pthread_mutex_unlock(&mutex);
    *output=value; return 0;
} }
// Friends in the BAAS namespace only while the IDs the players announce are BAAS IDs too: a profile whose own account ID is its BAAS ID
// falls back to PIDs for everyone when the account has none, so this account's ID and its friends' IDs stay one namespace (ACNHRecomp's
// friend_id). A failed lookup keeps the profile's namespace; a profile with a PID account (Splatoon 3) keeps its friends' BAAS IDs
bool dm_nextendo_api_baas_friends(void) {
    if (!dm_nextendo_api_baas_namespace("friends")) return false;
    if (!dm_nextendo_api_baas_namespace("account")) return true;
    uint64_t own=0; return dm_nextendo_api_baas_id(&own) || own;
}

@interface DmNextendoApiTransfer : NSObject <NSURLSessionDataDelegate, NSURLSessionTaskDelegate>
@property(nonatomic) NSLock *lock;
@property(nonatomic) NSMutableData *data;
@property(nonatomic) dispatch_semaphore_t completed;
@property(nonatomic) BOOL failed;
@property(nonatomic) NSInteger status;
@end
@implementation DmNextendoApiTransfer
- (instancetype)init {
    if ((self = [super init])) { _lock = [NSLock new]; _data = [NSMutableData new]; _completed = dispatch_semaphore_create(0); }
    return self;
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completion {
    (void)session; (void)task; (void)response; (void)request;
    [self.lock lock]; self.failed = YES; [self.lock unlock]; completion(nil);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response
        completionHandler:(void (^)(NSURLSessionResponseDisposition))completion {
    (void)session; (void)task;
    [self.lock lock];
    self.failed = self.failed || ![response isKindOfClass:NSHTTPURLResponse.class] || response.expectedContentLength > API_MAX;
    self.status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
    BOOL failed = self.failed; [self.lock unlock]; completion(failed ? NSURLSessionResponseCancel : NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    (void)session; [self.lock lock];
    if (data.length > API_MAX - self.data.length) self.failed = YES;
    else if (!self.failed) [self.data appendData:data];
    BOOL failed = self.failed; [self.lock unlock]; if (failed) [task cancel];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)session; (void)task; [self.lock lock]; self.failed = self.failed || error != nil; [self.lock unlock];
    dispatch_semaphore_signal(self.completed);
}
@end

#ifdef DM_NEXTENDO_API_TEST
static dm_nextendo_api_transport test_transport;
void dm_nextendo_api_test_transport(dm_nextendo_api_transport transport) { test_transport = transport; }
#endif

// A passive request is checked against the proof of its own scope.
static bool passive_valid(bool friends, NSString *proof, uint64_t generation) {
    return friends ? dm_nextendo_api_passive_friends_valid(proof, generation) : dm_nextendo_api_passive_valid(proof, generation);
}
static uint32_t api_request(const char *resource, const uint8_t *body, size_t body_size,
    uint8_t *output, size_t capacity, size_t *output_size, NSString *proof, uint64_t generation, bool passive) { @autoreleasepool {
    if (output_size) *output_size = 0;
    if (!resource || !output || !output_size || !capacity || capacity > API_MAX || body_size > 4096 || (body_size && !body)) return DM_ACCOUNT_FAIL;
    BOOL presence = !strcmp(resource,"presence");
    if (!presence && strcmp(resource,"friends") && strcmp(resource,"me")) return DM_ACCOUNT_FAIL;
    dm_account_trace_api_operation operation=presence?DM_ACCOUNT_API_PRESENCE:!strcmp(resource,"friends")?DM_ACCOUNT_API_FRIENDS:DM_ACCOUNT_API_ME;
    BOOL friends = operation == DM_ACCOUNT_API_FRIENDS;
    if ((!presence && body_size) || (presence && !body_size) || (passive && !presence && !friends)) return DM_ACCOUNT_FAIL;
    dm_nextendo_api_provider provider = dm_nextendo_api_transport_provider();
    if (provider) {
        // The embedder's agent holds the grant and sends the request: no bearer here.
        if (passive ? !passive_valid(friends, proof, generation) : !dm_nextendo_api_identity(resource)) return DM_ACCOUNT_FAIL;
        size_t size = 0; unsigned status = 0;
        dm_guest_host_wait_begin(); bool sent = provider(resource, body, body_size, output, capacity, &size, &status); dm_guest_host_wait_end();
        dm_account_trace_api(operation, sent && status >= 100 && status <= 599 ? status : 0);
        if (!sent || status < 200 || status >= 300 || size > capacity || (passive && !passive_valid(friends, proof, generation))) return DM_ACCOUNT_FAIL;
        *output_size = size; return 0;
    }
    if (!passive) proof = dm_nextendo_api_bearer(resource);
    if (!proof.length || (passive && !passive_valid(friends, proof, generation))) return DM_ACCOUNT_FAIL;
    NSString *authorization = [@"Bearer " stringByAppendingString:proof];
    NSString *resourceName = [NSString stringWithUTF8String:resource]; if (!resourceName) return DM_ACCOUNT_FAIL;
    NSString *url = [@"https://nextendo.network/api/" stringByAppendingString:resourceName];
    // Each friend record otherwise carries its base64 profile image (a profile is
    // up to 1 MiB), so a few pictures exceed API_MAX and fail the whole list.
    // The host reads no image; images=0 is the provider's documented omission.
    if (operation == DM_ACCOUNT_API_FRIENDS) url = [url stringByAppendingString:@"?images=0"];
    NSString *method = presence ? @"POST" : @"GET";
#ifdef DM_NEXTENDO_API_TEST
    if (test_transport) {
        size_t size = 0; unsigned status = 0;
        bool transferred=test_transport(url.UTF8String,method.UTF8String,authorization.UTF8String,body,body_size,output,capacity,&size,&status);
        dm_account_trace_api(operation,status);
        if (!transferred ||
            status < 200 || status >= 300 || size > capacity || (passive && !passive_valid(friends, proof, generation))) return DM_ACCOUNT_FAIL;
        *output_size = size; return 0;
    }
#endif
    NSURL *endpoint = [NSURL URLWithString:url]; if (!endpoint) return DM_ACCOUNT_FAIL;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:endpoint];
    request.HTTPMethod = method; request.timeoutInterval = 12;
    [request setValue:authorization forHTTPHeaderField:@"Authorization"];
    [request setValue:@"NX-Port-Studio" forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    if (presence) { request.HTTPBody = [NSData dataWithBytes:body length:body_size]; [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"]; }
    NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    configuration.HTTPCookieStorage = nil; configuration.HTTPShouldSetCookies = NO; configuration.URLCredentialStorage = nil;
    configuration.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData; configuration.timeoutIntervalForResource = 15;
    DmNextendoApiTransfer *transfer = [DmNextendoApiTransfer new];
    NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration delegate:transfer delegateQueue:nil];
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request]; [task resume];
    dm_guest_host_wait_begin(); long timed_out = dispatch_semaphore_wait(transfer.completed,dispatch_time(DISPATCH_TIME_NOW,15 * NSEC_PER_SEC)); dm_guest_host_wait_end();
    if (timed_out) { [task cancel]; [session invalidateAndCancel]; dm_account_trace_api(operation,0);return DM_ACCOUNT_FAIL; }
    [transfer.lock lock];
    BOOL valid = !transfer.failed && transfer.status >= 200 && transfer.status < 300 && transfer.data.length <= capacity;
    unsigned status=transfer.status>=100&&transfer.status<=599?(unsigned)transfer.status:0;
    valid = valid && (!passive || passive_valid(friends, proof, generation));
    if (valid) { memcpy(output,transfer.data.bytes,transfer.data.length); *output_size = transfer.data.length; }
    [transfer.lock unlock]; [session finishTasksAndInvalidate];
    dm_account_trace_api(operation,status);
    return valid ? 0 : DM_ACCOUNT_FAIL;
} }

// A player's profile picture: GET /api/avatar?pid=<decimal PID> answers the account's picture as a JPEG. It is public by PID, so the request
// carries no Authorization, only the app's public client ID (Info.plist DMNextendoClientID, pack_app.py), which the provider asks of every
// application. The provider keeps the picture a Switch, the website or an emulator set (its profile "image"); the reference client fills
// account LoadProfileImage and friends GetFriendProfileImage from the same place. Each PID is fetched once per process: a picture, or none
// (404, a failed request or a body that is not a JPEG) until the next start. The answer is at most AVATAR_MAX, the largest picture a guest
// asks for (nn::account's 128 KiB profile image).
enum { AVATAR_MAX = 0x20000 };
uint32_t dm_nextendo_avatar(uint64_t pid, uint8_t *output, size_t capacity, size_t *output_size) { @autoreleasepool {
    if (output_size) *output_size = 0;
    if (!pid || !output_size) return DM_ACCOUNT_FAIL;
    static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER; static NSMutableDictionary<NSNumber *, NSData *> *cache;
    pthread_mutex_lock(&mutex); if (!cache) cache = [NSMutableDictionary new]; NSData *known = cache[@(pid)]; pthread_mutex_unlock(&mutex);
    if (!known) {
        NSURL *endpoint = [NSURL URLWithString:[NSString stringWithFormat:@"https://nextendo.network/api/avatar?pid=%llu", (unsigned long long)pid]];
        if (!endpoint) return DM_ACCOUNT_FAIL;
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:endpoint];
        request.HTTPMethod = @"GET"; request.timeoutInterval = 8;
        [request setValue:@"NX-Port-Studio" forHTTPHeaderField:@"User-Agent"];
        [request setValue:@"image/jpeg" forHTTPHeaderField:@"Accept"];
        id client = NSBundle.mainBundle.infoDictionary[@"DMNextendoClientID"];
        if ([client isKindOfClass:NSString.class] && [client length]) [request setValue:client forHTTPHeaderField:@"X-Nextendo-Client-Id"];
        NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        configuration.HTTPCookieStorage = nil; configuration.HTTPShouldSetCookies = NO; configuration.URLCredentialStorage = nil;
        configuration.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData; configuration.timeoutIntervalForResource = 10;
        DmNextendoApiTransfer *transfer = [DmNextendoApiTransfer new];
        NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration delegate:transfer delegateQueue:nil];
        NSURLSessionDataTask *task = [session dataTaskWithRequest:request]; [task resume];
        dm_guest_host_wait_begin(); long timed_out = dispatch_semaphore_wait(transfer.completed, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC)); dm_guest_host_wait_end();
        if (timed_out) [task cancel];
        [transfer.lock lock];
        unsigned status = !timed_out && transfer.status >= 100 && transfer.status <= 599 ? (unsigned)transfer.status : 0;
        const uint8_t *bytes = transfer.data.bytes; NSUInteger length = transfer.data.length;
        BOOL jpeg = !timed_out && !transfer.failed && status == 200 && length >= 4 && length <= AVATAR_MAX && bytes[0] == 0xFF && bytes[1] == 0xD8;
        known = jpeg ? [transfer.data copy] : [NSData data];
        [transfer.lock unlock]; [session finishTasksAndInvalidate];
        dm_account_trace_api(DM_ACCOUNT_API_AVATAR, status);
        pthread_mutex_lock(&mutex); cache[@(pid)] = known; pthread_mutex_unlock(&mutex);
    }
    if (!known.length) return DM_ACCOUNT_FAIL;
    *output_size = known.length;
    if (!output || known.length > capacity) return DM_ACCOUNT_FAIL;
    memcpy(output, known.bytes, known.length); return 0;
} }

uint32_t dm_nextendo_api_request(const char *resource, const uint8_t *body, size_t body_size,
    uint8_t *output, size_t capacity, size_t *output_size) {
    return api_request(resource,body,body_size,output,capacity,output_size,nil,0,false);
}
uint32_t dm_nextendo_api_request_passive(const char *resource, const uint8_t *body, size_t body_size,
    uint8_t *output, size_t capacity, size_t *output_size, NSString *proof, uint64_t generation) {
    return api_request(resource,body,body_size,output,capacity,output_size,proof,generation,true);
}
