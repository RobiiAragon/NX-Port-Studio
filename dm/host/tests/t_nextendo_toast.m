// The in-game notification card: drawn over the layer the game presents to, one card at a time, gone after its time.
#import <QuartzCore/QuartzCore.h>
#include "../nextendo_notify.h"
#include <stdio.h>
static int checks, failures;
#define CHECK(x) do { checks++; if (!(x)) { failures++; fprintf(stderr, "toast check failed at %d\n", __LINE__); } } while (0)

static CALayer *game;   // stands in for the game's CAMetalLayer
void *front_metal_layer(void) { return (__bridge void *)game; }

static void spin(double seconds) { CFRunLoopRunInMode(kCFRunLoopDefaultMode, seconds, false); }
static NSArray<NSString *> *strings(CALayer *layer) {
    NSMutableArray *found = [NSMutableArray new];
    for (CALayer *child in layer.sublayers) {
        if ([child isKindOfClass:CATextLayer.class] && [((CATextLayer *)child).string isKindOfClass:NSString.class]) [found addObject:((CATextLayer *)child).string];
        [found addObjectsFromArray:strings(child)];
    }
    return found;
}

int main(void) { @autoreleasepool {
    // No window: nothing is drawn and nothing waits.
    dm_toast_show(DM_TOAST_ONLINE, "Ana", "Is online", NULL, 0); spin(0.2);
    game = [CALayer layer]; game.bounds = CGRectMake(0, 0, 2560, 1080); game.contentsScale = 2;   // an ultrawide window: the picture is 1920x1080 in the middle
    CHECK(game.sublayers.count == 0);
    // A card at the top right of the 16:9 picture, 1.5 times its 720p size, with the name, the detail and the initial.
    dm_toast_show(DM_TOAST_REQUEST, "\xC3\xA9lodie", "Sent you a friend request", NULL, 0);
    dm_toast_show(DM_TOAST_PLAYING, "Ben", "Is playing a game", NULL, 0);
    dm_toast_show(DM_TOAST_ONLINE, "", "empty names are not shown", NULL, 0);
    spin(0.5);
    CHECK(game.sublayers.count == 1);
    CALayer *card = game.sublayers.firstObject;
    CHECK(fabs(card.frame.size.width - 510) < 0.5 && fabs(card.frame.size.height - 114) < 0.5);
    CHECK(fabs(CGRectGetMaxX(card.frame) - (320 + 1920 - 27)) < 0.5);
#if TARGET_OS_OSX
    CHECK(fabs(CGRectGetMaxY(card.frame) - (1080 - 27)) < 0.5 && card.geometryFlipped);
#endif
    NSArray *text = strings(card);
    CHECK([text containsObject:@"\u00e9lodie"] && [text containsObject:@"Sent you a friend request"] && [text containsObject:@"\u00c9"]);
    CHECK(fabs(card.opacity - 1) < 0.01);
    // After its time the card leaves and the next one shows; the empty name never does.
    spin(7.2);
    CHECK(game.sublayers.count == 1 && game.sublayers.firstObject != card && [strings(game.sublayers.firstObject) containsObject:@"Ben"]);
    spin(7.2);
    CHECK(game.sublayers.count == 0);
    // A burst (with a picture that does not decode: the initial is drawn) shows one card at a time.
    for (int i = 0; i < 12; i++) dm_toast_show(DM_TOAST_ONLINE, "X", "Is online", "\xFF\xD8\x00\x00", 4);
    spin(0.3); CHECK(game.sublayers.count == 1);
    printf("nextendo toast: %d checks, %d failed\n", checks, failures);
    return failures != 0;
} }
