// The in-game notification card (nextendo_notify.h dm_toast_show), Mac and iOS alike: a Core Animation layer tree added
// over the CAMetalLayer the game presents to (front_metal_layer()). The window server composites it; the game's render,
// its drawables and its pacing are not touched, and the layers exist only while a card is up (TOAST_SECONDS, then gone).
// A card sits at the top right of the 16:9 game picture, scaled with the picture's height: the friend's picture (or their
// initial), the name and one line of detail, with an accent bar for its kind (online, playing, friend request).
#import <QuartzCore/QuartzCore.h>
#import <ImageIO/ImageIO.h>
#import <Foundation/Foundation.h>
#include <TargetConditionals.h>
#include "nextendo_notify.h"
#include "front.h"

enum { TOAST_WIDTH = 340, TOAST_HEIGHT = 76, TOAST_MARGIN = 18 };
static const double TOAST_SECONDS = 6.5, TOAST_IN = 0.28, TOAST_OUT = 0.25;

@interface DmToastItem : NSObject
@property(nonatomic) dm_toast_kind kind;
@property(nonatomic, copy) NSString *title, *detail;
@property(nonatomic, copy) NSData *picture;
@end
@implementation DmToastItem
@end

static NSMutableArray<DmToastItem *> *queue;   // main thread only
static CALayer *showing;

static CGColorRef color(double r, double g, double b, double a) {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB(); CGFloat c[] = {r, g, b, a};
    CGColorRef result = CGColorCreate(space, c); CGColorSpaceRelease(space); return (CGColorRef)CFAutorelease(result);
}
static CGColorRef accent(dm_toast_kind kind) {
    switch (kind) {
    case DM_TOAST_ONLINE: return color(0.33, 0.80, 0.47, 1);
    case DM_TOAST_PLAYING: return color(0.20, 0.62, 1.00, 1);
    case DM_TOAST_REQUEST: return color(1.00, 0.36, 0.31, 1);
    }
    return color(1, 1, 1, 1);
}
static CGImageRef jpeg_image(NSData *data) {
    if (!data.length) return NULL;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL); if (!source) return NULL;
    NSDictionary *options = @{(__bridge id)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (__bridge id)kCGImageSourceThumbnailMaxPixelSize: @256,
                              (__bridge id)kCGImageSourceCreateThumbnailWithTransform: @YES};
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source); return image ? (CGImageRef)CFAutorelease(image) : NULL;
}
static CATextLayer *text_layer(NSString *text, NSString *font, CGFloat size, CGColorRef foreground, CGRect frame, CGFloat scale) {
    CATextLayer *layer = [CATextLayer layer];
    layer.string = text ?: @""; layer.font = (__bridge CFTypeRef)font; layer.fontSize = size; layer.foregroundColor = foreground;
    layer.truncationMode = kCATruncationEnd; layer.wrapped = NO; layer.alignmentMode = kCAAlignmentLeft;
    layer.contentsScale = scale; layer.frame = frame; return layer;
}

// The centered 16:9 picture the present fits into the layer (as front_mac.m and front_ios.m place it).
static CGRect picture_rect(CGRect bounds) {
    CGFloat w = bounds.size.width, h = bounds.size.height;
    if (w <= 0 || h <= 0) return CGRectZero;
    if (w / h > 16.0 / 9.0) w = h * 16.0 / 9.0; else h = w * 9.0 / 16.0;
    return CGRectMake(bounds.origin.x + (bounds.size.width - w) / 2, bounds.origin.y + (bounds.size.height - h) / 2, w, h);
}

static void show_next(void);
static void present(DmToastItem *item, CALayer *parent) {
    CGRect picture = picture_rect(parent.bounds);
    if (CGRectIsEmpty(picture)) { show_next(); return; }
    CGFloat s = fmin(fmax(picture.size.height / 720.0, 0.7), 2.0), scale = parent.contentsScale > 0 ? parent.contentsScale : 2;
    CGFloat w = TOAST_WIDTH * s, h = TOAST_HEIGHT * s, margin = TOAST_MARGIN * s;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    CALayer *card = [CALayer layer];
#if TARGET_OS_OSX
    card.geometryFlipped = YES;   // the Mac's layer origin is at the bottom left: lay the card out from its top left as on iOS
    CGFloat y = CGRectGetMaxY(picture) - margin - h;
#else
    CGFloat y = CGRectGetMinY(picture) + margin;
#endif
    CGRect frame = CGRectMake(CGRectGetMaxX(picture) - margin - w, y, w, h);
    card.frame = frame; card.cornerRadius = 12 * s; card.masksToBounds = NO;
    card.backgroundColor = color(0.13, 0.13, 0.15, 0.94);
    card.borderColor = color(1, 1, 1, 0.08); card.borderWidth = 1;
    card.shadowColor = color(0, 0, 0, 1); card.shadowOpacity = 0.35; card.shadowRadius = 10 * s; card.shadowOffset = CGSizeMake(0, 0);
    CGPathRef shadow = CGPathCreateWithRoundedRect(CGRectMake(0, 0, w, h), 12 * s, 12 * s, NULL);
    card.shadowPath = shadow; CGPathRelease(shadow);   // a known shape: no offscreen pass for the shadow
    card.zPosition = 1000;

    CALayer *bar = [CALayer layer];
    bar.frame = CGRectMake(0, 0, 5 * s, h); bar.backgroundColor = accent(item.kind);
    bar.cornerRadius = 12 * s; bar.maskedCorners = kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner;
    [card addSublayer:bar];

    CGFloat side = 50 * s; CGRect circle = CGRectMake(18 * s, (h - side) / 2, side, side);
    CALayer *avatar = [CALayer layer];
    avatar.frame = circle; avatar.cornerRadius = side / 2; avatar.masksToBounds = YES; avatar.contentsScale = scale;
    avatar.borderColor = accent(item.kind); avatar.borderWidth = 2 * s;
    CGImageRef image = jpeg_image(item.picture);
    if (image) { avatar.contents = (__bridge id)image; avatar.contentsGravity = kCAGravityResizeAspectFill; avatar.backgroundColor = color(0.2, 0.2, 0.22, 1); }
    else {
        avatar.backgroundColor = color(0.25, 0.25, 0.28, 1);
        NSString *initial = item.title.length ? [[item.title substringWithRange:[item.title rangeOfComposedCharacterSequenceAtIndex:0]] uppercaseString] : @"?";
        CATextLayer *letter = text_layer(initial, @"HelveticaNeue-Bold", 24 * s, color(1, 1, 1, 0.9), CGRectMake(0, (side - 30 * s) / 2, side, 30 * s), scale);
        letter.alignmentMode = kCAAlignmentCenter; [avatar addSublayer:letter];
    }
    [card addSublayer:avatar];

    CGFloat left = CGRectGetMaxX(circle) + 14 * s, width = w - left - 14 * s;
    [card addSublayer:text_layer(item.title, @"HelveticaNeue-Bold", 18 * s, color(1, 1, 1, 1), CGRectMake(left, h / 2 - 25 * s, width, 24 * s), scale)];
    [card addSublayer:text_layer(item.detail, @"HelveticaNeue", 15 * s, color(0.82, 0.83, 0.86, 1), CGRectMake(left, h / 2 + 2 * s, width, 21 * s), scale)];

    card.opacity = 0;
    [parent addSublayer:card]; showing = card;
    [CATransaction commit];

    // In: slide from the picture's edge and fade in. Out after TOAST_SECONDS, then the next card.
    CGPoint rest = card.position, from = CGPointMake(rest.x + 28 * s, rest.y);
    CABasicAnimation *slide = [CABasicAnimation animationWithKeyPath:@"position"];
    slide.fromValue = [NSValue valueWithBytes:&from objCType:@encode(CGPoint)]; slide.toValue = [NSValue valueWithBytes:&rest objCType:@encode(CGPoint)];
    slide.duration = TOAST_IN; slide.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @0; fade.toValue = @1; fade.duration = TOAST_IN;
    [card addAnimation:slide forKey:@"in-position"]; [card addAnimation:fade forKey:@"in-opacity"]; card.opacity = 1;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(TOAST_SECONDS * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [CATransaction begin];
        [CATransaction setCompletionBlock:^{ [card removeFromSuperlayer]; if (showing == card) showing = nil; show_next(); }];
        CABasicAnimation *out = [CABasicAnimation animationWithKeyPath:@"opacity"];
        out.fromValue = @1; out.toValue = @0; out.duration = TOAST_OUT;
        [card addAnimation:out forKey:@"out-opacity"]; card.opacity = 0;
        [CATransaction commit];
    });
}
static void show_next(void) {
    if (showing || !queue.count) return;
    CALayer *parent = (__bridge CALayer *)front_metal_layer();
    if (!parent) { [queue removeAllObjects]; return; }
    DmToastItem *item = queue.firstObject; [queue removeObjectAtIndex:0];
    present(item, parent);
}

void dm_toast_show(dm_toast_kind kind, const char *title, const char *detail, const void *jpeg, size_t jpeg_size) { @autoreleasepool {
    if (!title || !*title) return;
    DmToastItem *item = [DmToastItem new];
    item.kind = kind; item.title = [NSString stringWithUTF8String:title]; item.detail = detail ? [NSString stringWithUTF8String:detail] : @"";
    item.picture = jpeg && jpeg_size ? [NSData dataWithBytes:jpeg length:jpeg_size] : nil;
    if (!item.title) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!queue) queue = [NSMutableArray new];
        if (queue.count >= DM_TOAST_QUEUE) return;   // a burst keeps its first cards; the rest would arrive long after the fact
        [queue addObject:item]; show_next();
    });
} }
