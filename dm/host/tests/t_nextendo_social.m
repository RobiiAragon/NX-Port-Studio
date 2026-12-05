// Actual HTTP/schema/cache and SDK adapters with synthetic users/instructions.
#import <Foundation/Foundation.h>
#include "../nextendo_api_apple.h"
#include "../nextendo_social.h"
#include "../net_socket.h"
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
static int checks,failures,requests,credential_ensures,credential_reads; static unsigned generation=1,response_status=200;
static BOOL linked=YES,local_present=YES; static NSString *reply,*me_reply=@"{\"nsa\":\"abcdef0000001234\"}";
static dm_net_mode_t mode=DM_NET_AUTO;
static uint8_t uid[16]={1};
static uint32_t constructor[]={0x52804002,0x2a1f03e1,0x14000000};
static uint32_t presence_constructor[]={0x52801c02,0x2a1f03e1,0x14000000};
static uint32_t nick[]={0x91006000,0xd65f03c0},presence[]={0x91010000,0xd65f03c0},account[]={0xf9400800,0xd65f03c0},valid[]={0x3944a000,0xd65f03c0},favorite[]={0x39448000,0xd65f03c0};
#define CHECK(x) do{checks++;if(!(x)){failures++;fprintf(stderr,"social check failed line %d\n",__LINE__);}}while(0)
NSString *dm_nextendo_api_bearer(const char *resource){(void)resource;credential_reads++;return linked?@"synthetic-social-proof":nil;}
NSData *dm_nextendo_api_identity(const char *resource){(void)resource;credential_reads++;return linked?[NSData dataWithBytes:&generation length:sizeof generation]:nil;}
NSString *dm_nextendo_api_passive_bearer(uint64_t *value){if(value)*value=linked?generation:0;return linked?@"synthetic-social-proof":nil;}
bool dm_nextendo_api_passive_valid(NSString *proof,uint64_t value){return linked&&value==generation&&[proof isEqual:@"synthetic-social-proof"];}
bool dm_nextendo_api_passive_friends_valid(NSString *proof,uint64_t value){(void)proof;(void)value;return false;}
dm_nextendo_api_provider dm_nextendo_api_transport_provider(void){return NULL;}
void dm_guest_host_wait_begin(void){} void dm_guest_host_wait_end(void){}
void dm_nextendo_notify_start(void){} // the friends notifications have their own test (t_nextendo_notify.m)
dm_net_mode_t dm_net_mode(void){return mode;}
int dm_account_uid_exists(const void *value){return local_present&&value&&!memcmp(value,uid,16);}
int dm_account_copy_uid(void *value){if(!value||!local_present)return 0;memcpy(value,uid,16);return 1;}
uint32_t dm_nextendo_account_ensure(void){credential_ensures++;return linked?0:0x2a2;}
void *guest_sym(const char *name){
    if(strstr(name,"UserPresenceC1"))return presence_constructor;
    if(strstr(name,"FriendC1"))return constructor;
    if(strstr(name,"GetNickname"))return nick;
    if(strstr(name,"GetPresence"))return presence;
    if(strstr(name,"GetAccountId"))return account;
    if(strstr(name,"IsValid"))return valid;
    if(strstr(name,"IsFavorite"))return favorite;
    return NULL;
}
// Presence Initialize selects an existing local UID; it must not authorize a
// network account or publish anything, even when AUTO has a service profile.
static void local_presence_initialization(void) {
    const char *profile_value=getenv("DM_NEXTENDO_ROUTES");
    NSString *profile=profile_value?[NSString stringWithUTF8String:profile_value]:nil;
    dm_net_mode_t previous_mode=mode;BOOL previous_linked=linked;
    const dm_net_mode_t modes[]={DM_NET_OFFLINE,DM_NET_LAN,DM_NET_LDN,DM_NET_AUTO,DM_NET_NEXTENDO};
    for(unsigned m=0;m<sizeof modes/sizeof modes[0];m++) for(int configured=0;configured<2;configured++) for(int account=0;account<2;account++) {
        mode=modes[m];linked=account;
        if(configured)setenv("DM_NEXTENDO_ROUTES","/nonexistent/synthetic-social-profile",1);else unsetenv("DM_NEXTENDO_ROUTES");
        uint8_t object[0xe0+16],expected[sizeof object];memset(object,0xa5,sizeof object);memcpy(expected,object,sizeof object);memcpy(expected,uid,16);
        int reads=credential_ensures,proof_reads=credential_reads,http=requests;
        CHECK(!dm_nextendo_presence_initialize(object,uid));CHECK(!memcmp(object,expected,sizeof object));
        CHECK(credential_ensures==reads&&credential_reads==proof_reads&&requests==http);
        memset(object,0xa5,sizeof object);CHECK(!dm_nextendo_presence_initialize(object,NULL)&&!memcmp(object,expected,sizeof object));
        CHECK(credential_ensures==reads&&credential_reads==proof_reads&&requests==http);
    }
    uint8_t object[0xe0+16],expected[sizeof object],bad[16]={2};memset(object,0xa5,sizeof object);memcpy(expected,object,sizeof object);
    int reads=credential_ensures,proof_reads=credential_reads,http=requests;
    CHECK(dm_nextendo_presence_initialize(NULL,uid)!=0);
    CHECK(dm_nextendo_presence_initialize(object,bad)!=0&&!memcmp(object,expected,sizeof object));
    local_present=NO;CHECK(dm_nextendo_presence_initialize(object,NULL)!=0&&!memcmp(object,expected,sizeof object));local_present=YES;
    presence_constructor[0]=0;CHECK(dm_nextendo_presence_initialize(object,uid)!=0&&!memcmp(object,expected,sizeof object));presence_constructor[0]=0x52801c02;
    CHECK(credential_ensures==reads&&credential_reads==proof_reads&&requests==http);
    mode=previous_mode;linked=previous_linked;
    if(profile){const char *value=profile.UTF8String;if(!value){CHECK(false);return;}setenv("DM_NEXTENDO_ROUTES",value,1);}else unsetenv("DM_NEXTENDO_ROUTES");
}
// The constructors zero their object with memset(this, 0, size); compilers load
// that size into w2 with MOVZ or, in the older SDKs of Mario Kart 8 Deluxe 4.0.1,
// Smash 13.0.5, Splatoon 2 5.5.2 and Odyssey 1.4.1, with ORR from WZR.
static void constructor_encodings(void) {
    uint8_t filter[16]={0},object[0x200+16];int count=-1;
    uint32_t original[3];memcpy(original,constructor,sizeof original);
    const uint32_t accepted[][3]={{0x52804002,0x2a1f03e1,0x14000000},{0x2a1f03e1,0x52804002,0x14000000},
        {0x321703e2,0x2a1f03e1,0x14000000},{0x2a1f03e1,0x321703e2,0x14000000}};
    // orr #0x100, orr from w1, movz into w3, movz #0x200 LSL 16, size after the first two words
    const uint32_t rejected[][3]={{0x321803e2,0x2a1f03e1,0x14000000},{0x32170022,0x2a1f03e1,0x14000000},
        {0x52804003,0x2a1f03e1,0x14000000},{0x52a04002,0x2a1f03e1,0x14000000},{0x2a1f03e1,0x14000000,0x52804002}};
    for(unsigned i=0;i<sizeof accepted/sizeof accepted[0];i++) {
        memcpy(constructor,accepted[i],sizeof original);memset(object,0xa5,sizeof object);count=-1;
        CHECK(!dm_nextendo_friends_list(&count,object,uid,0,1,filter,false)&&count==1&&object[0x128]==1&&object[0x200]==0xa5);
    }
    for(unsigned i=0;i<sizeof rejected/sizeof rejected[0];i++) {
        memcpy(constructor,rejected[i],sizeof original);count=-1;
        CHECK(dm_nextendo_friends_list(&count,object,uid,0,1,filter,false)!=0&&!count);
    }
    memcpy(constructor,original,sizeof original);
    uint32_t presence_original=presence_constructor[0];uint8_t own[0xe0+16];
    // movz #0xe0, orr #0xe0; then orr #0x1c0 and orr into w3
    const uint32_t presence_accepted[]={0x52801c02,0x321b0be2},presence_rejected[]={0x321a0be2,0x321b0be3};
    for(unsigned i=0;i<2;i++) {
        presence_constructor[0]=presence_accepted[i];memset(own,0xa5,sizeof own);
        CHECK(!dm_nextendo_presence_initialize(own,uid)&&!memcmp(own,uid,16)&&own[0xe0]==0xa5);
        presence_constructor[0]=presence_rejected[i];CHECK(dm_nextendo_presence_initialize(own,uid)!=0);
    }
    presence_constructor[0]=presence_original;
}
static bool transport(const char *url,const char *method,const char *auth,const uint8_t *body,size_t body_size,uint8_t *output,size_t capacity,size_t *size,unsigned *status){
    requests++;CHECK(!strcmp(auth,"Bearer synthetic-social-proof"));
    if(strstr(url,"/api/presence")){
        CHECK(!strcmp(method,"POST")&&body&&body_size);
        NSDictionary *posted=[NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:body length:body_size] options:0 error:nil];
        CHECK([posted[@"app_id"] isEqual:@"0100152000022000"]&&[posted[@"status"] unsignedIntValue]<=2);
        memcpy(output,"{}",2);*size=2;*status=response_status;return true;
    }
    CHECK(!strcmp(method,"GET"));
    CHECK(!strcmp(url,strstr(url,"/api/me")?"https://nextendo.network/api/me":"https://nextendo.network/api/friends?images=0"));
    NSData *data=[(strstr(url,"/api/me")?me_reply:reply) dataUsingEncoding:NSUTF8StringEncoding];
    if(data.length>capacity)return false;memcpy(output,data.bytes,data.length);*size=data.length;*status=response_status;return true;
}
int main(void){@autoreleasepool{
    setenv("DM_NEXTENDO_ROUTES","/nonexistent/synthetic-social-profile",1);
    reply=@"{\"friends\":[{\"pid\":501,\"nsa\":\"abcdef0000000501\",\"name\":\"Alpha\",\"favorite\":true,\"presence\":{\"status\":2,\"app_id\":\"0100152000022000\",\"app_field\":\"AQID\"}},{\"pid\":502,\"name\":\"Beta\",\"presence\":{\"status\":1,\"app_id\":\"0100000000001000\"}},{\"pid\":503,\"name\":\"Gamma\",\"presence\":null}]}";
    dm_nextendo_api_test_transport(transport);
    uint8_t available=9;
    CHECK(!dm_nextendo_friends_available(&available,uid)&&available);
    mode=DM_NET_LAN;available=9;CHECK(!dm_nextendo_friends_available(&available,uid)&&!available);mode=DM_NET_AUTO;
    linked=NO;available=9;CHECK(dm_nextendo_friends_available(&available,uid)!=0&&!available);linked=YES;
    uint8_t unavailable_uid[16]={9};CHECK(dm_nextendo_friends_ensure(unavailable_uid)!=0);
    uint8_t filter[16]={0},objects[0x600+16];memset(objects,0xa5,sizeof objects);int count=-1;
    CHECK(!dm_nextendo_friends_list(&count,objects,uid,0,3,filter,false)&&count==3);
    uint64_t id=0;memcpy(&id,objects+0x10,8);CHECK(id==501&&!strcmp((char*)objects+0x18,"Alpha"));
    CHECK(objects[0x58]==2&&objects[0x5c]==1&&objects[0x60]==1&&objects[0x61]==2&&objects[0x62]==3&&objects[0x120]==1&&objects[0x128]==1);
    CHECK(!memcmp(objects,uid,16)&&objects[0x600]==0xa5);
    constructor_encodings();
    int before=requests;uint64_t ids[4]={0,0,0,0xface};
    CHECK(!dm_nextendo_friends_list(&count,ids,NULL,1,1,filter,true)&&count==1&&ids[0]==502&&ids[1]==0&&ids[3]==0xface&&requests==before);
    char profile[]="/tmp/nx-social-profile-XXXXXX";char *created=mkdtemp(profile);CHECK(created!=NULL);if(!created)return 1;
    NSString *manifest=[[NSString stringWithUTF8String:profile] stringByAppendingPathComponent:@"manifest.json"];if(!manifest)return 1;
    CHECK([@"{\"identity\":{\"friends\":\"baas\",\"account\":\"baas\"}}" writeToFile:manifest atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    chmod(manifest.fileSystemRepresentation,0600);
    NSString *routes=[[NSString stringWithUTF8String:profile] stringByAppendingPathComponent:@"routes.tsv"];
    setenv("DM_NEXTENDO_ROUTES",routes.fileSystemRepresentation,1);
    CHECK(dm_nextendo_api_baas_namespace("friends")&&dm_nextendo_api_baas_namespace("account"));
    CHECK(!dm_nextendo_friends_list(&count,ids,uid,0,1,filter,true)&&count==1&&ids[0]==0xabcdef0000000501ull);
    // An account whose /api/me has no BAAS ID: its own ID is the PID (the caller's), so its friends are listed by PID too
    for(NSString *none in @[@"{\"account\":{\"pid\":7}}",@"{\"nsa\":null}",@"{\"nsa\":\"\"}"]){
        generation++;me_reply=none;uint64_t own=9;CHECK(!dm_nextendo_api_baas_id(&own)&&own==0);
        int http=requests;CHECK(!dm_nextendo_api_baas_id(&own)&&own==0&&requests==http);
        CHECK(!dm_nextendo_friends_list(&count,ids,uid,0,1,filter,true)&&count==1&&ids[0]==501);
    }
    for(NSString *bad in @[@"{\"nsa\":\"xyz\"}",@"{\"nsa\":12}",@"{\"nsa\":\"abcdef00000012345\"}",@"[]"]){
        generation++;me_reply=bad;uint64_t own=9;CHECK(dm_nextendo_api_baas_id(&own)!=0&&own==0);
        CHECK(!dm_nextendo_friends_list(&count,ids,uid,0,1,filter,true)&&count==1&&ids[0]==0xabcdef0000000501ull);
    }
    generation++;me_reply=@"{\"nsa\":\"abcdef0000001234\"}";
    CHECK([@"{\"identity\":{\"friends\":\"baas\",\"account\":\"pid\"}}" writeToFile:manifest atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    chmod(manifest.fileSystemRepresentation,0600);me_reply=@"{}";generation++;
    CHECK(!dm_nextendo_friends_list(&count,ids,uid,0,1,filter,true)&&count==1&&ids[0]==0xabcdef0000000501ull);
    me_reply=@"{\"nsa\":\"abcdef0000001234\"}";generation++;
    chmod(manifest.fileSystemRepresentation,0666);CHECK(!dm_nextendo_api_baas_namespace("friends"));
    unlink(manifest.fileSystemRepresentation);rmdir(profile);setenv("DM_NEXTENDO_ROUTES","/nonexistent/synthetic-social-profile",1);
    filter[4]=1;CHECK(!dm_nextendo_friends_list(&count,ids,uid,0,3,filter,true)&&count==1&&ids[0]==501);filter[4]=0;
    filter[0]=3;CHECK(!dm_nextendo_friends_list(&count,ids,uid,0,3,filter,true)&&count==2);filter[0]=0;
    filter[5]=1;CHECK(!dm_nextendo_friends_list(&count,ids,uid,0,3,filter,true)&&count==1);filter[5]=0;
    uint64_t selected_ids[]={502,501};before=requests;
    CHECK(!dm_nextendo_friends_update(objects,uid,selected_ids,2)&&requests==before+1&&!strcmp((char*)objects+0x18,"Beta")&&!strcmp((char*)objects+0x218,"Alpha"));
    uint64_t absent=999;memset(objects,0xa5,sizeof objects);CHECK(dm_nextendo_friends_update(objects,uid,&absent,1)!=0&&objects[0]==0xa5);
    filter[6]=1;CHECK(dm_nextendo_friends_list(&count,ids,uid,0,3,filter,true)!=0&&!count);filter[6]=0;
    valid[0]=0;CHECK(dm_nextendo_friends_list(&count,objects,uid,0,1,filter,false)!=0&&!count);valid[0]=0x3944a000;
    uint8_t bad_uid[16]={2};CHECK(dm_nextendo_friends_list(&count,ids,bad_uid,0,3,filter,true)!=0&&!count);
    mode=DM_NET_LAN;CHECK(dm_nextendo_friends_list(&count,ids,uid,0,3,filter,true)!=0&&!count);mode=DM_NET_AUTO;
    linked=NO;CHECK(dm_nextendo_friends_list(&count,ids,uid,0,3,filter,true)!=0&&!count);linked=YES;
    generation++;response_status=503;CHECK(dm_nextendo_friends_list(&count,ids,uid,0,3,filter,true)!=0&&!count);response_status=200;
    generation++;response_status=503;available=9;CHECK(dm_nextendo_friends_available(&available,uid)!=0&&!available);response_status=200;
    for(NSString *bad in @[@"{}",@"{\"friends\":null}",@"{\"friends\":[{\"pid\":true,\"name\":\"wrong\"}]}",@"{\"friends\":[{\"pid\":501,\"name\":\"wrong\",\"presence\":{\"status\":99}}]}"]){
        generation++;reply=bad;CHECK(dm_nextendo_friends_list(&count,ids,uid,0,3,filter,true)!=0&&!count);
    }
    generation++;reply=@"{\"friends\":[]}";CHECK(!dm_nextendo_friends_list(&count,ids,uid,0,3,filter,true)&&!count);
    uint64_t nsa=0;CHECK(!dm_nextendo_api_baas_id(&nsa)&&nsa==0xabcdef0000001234ull);
    local_presence_initialization();
    uint8_t own[0xe0+16];memset(own,0,sizeof own);own[0xe0]=0xa5;
    CHECK(!dm_nextendo_presence_initialize(own,uid)&&!memcmp(own,uid,16)&&own[0xe0]==0xa5);
    own[0x20]=1;own[0x21]=2;CHECK(!dm_nextendo_presence_commit(own));
    response_status=503;CHECK(dm_nextendo_presence_commit(own)!=0);response_status=200;
    presence_constructor[0]=0;CHECK(dm_nextendo_presence_initialize(own,uid)!=0);presence_constructor[0]=0x52801c02;
    mode=DM_NET_OFFLINE;CHECK(dm_nextendo_presence_commit(own)!=0);mode=DM_NET_AUTO;
    linked=NO;CHECK(dm_nextendo_api_baas_id(&nsa)!=0&&!nsa);CHECK(!dm_nextendo_presence_initialize(own,uid));CHECK(dm_nextendo_presence_commit(own)!=0);
    unsetenv("DM_NEXTENDO_ROUTES");available=9;CHECK(!dm_nextendo_friends_available(&available,uid)&&!available);
    printf("Nextendo social: %d checks, %d failed; real parsers and SDK adapters, synthetic HTTP only\n",checks,failures);return failures?1:0;
}}
