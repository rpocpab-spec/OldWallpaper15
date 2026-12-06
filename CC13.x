#import <UIKit/UIKit.h>
#import "OWFeatures.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <AVFoundation/AVFoundation.h>
#include <dlfcn.h>

// ---------------------------------------------------------------- Interfaces

typedef struct { unsigned long long x; unsigned long long y; } CCPoint;
typedef struct { unsigned long long width; unsigned long long height; } CCSize;
typedef struct { CCPoint origin; CCSize size; } CCRect;

@interface MRUNowPlayingInfo : NSObject
- (NSString *)title;
- (bool)showPlaceholder;
@end
@interface MRUMetadataController : NSObject
- (MRUNowPlayingInfo *)nowPlayingInfo;
@end
@interface MRUNowPlayingController : NSObject
- (MRUMetadataController *)metadataController;
@end
@interface MRUNowPlayingViewController : UIViewController
- (MRUNowPlayingController *)controller;
- (void)didSelectRoutingButton:(id)button;
@end
@interface MRUNowPlayingHeaderView : UIView
- (UIView *)labelView;
- (UIView *)routingButton;
@end
@interface MRUNowPlayingTimeControlsView : UIView
- (UIView *)slider;
@end
@interface MRUNowPlayingVolumeControlsView : UIView
- (UISlider *)slider;
- (void)sliderValueChanged:(id)slider;
@end
@interface MRUNowPlayingTransportControlsView : UIView
- (UIView *)leftButton;
- (UIView *)centerButton;
- (UIView *)rightButton;
- (UIView *)leadingButton;
- (UIView *)routingButton;
@end
@interface MRUNowPlayingView : UIView
- (UIView *)artworkView;
- (MRUNowPlayingHeaderView *)headerView;
- (MRUNowPlayingTimeControlsView *)timeControlsView;
- (MRUNowPlayingTransportControlsView *)transportControlsView;
- (MRUNowPlayingVolumeControlsView *)volumeControlsView;
@end
@interface MRUControlCenterView : UIView
- (UIView *)routingButton;
- (UIView *)moreButton;
@end
@interface MRUControlCenterViewController : UIViewController
@end
@interface MRUControlCenterRouteButton : UIControl
@end
@interface MRUTransportButton : UIButton
- (UIView *)backgroundView;
@end
@interface CCUIButtonModuleViewController : UIViewController
- (UIView *)buttonView;
- (bool)isExpanded;
- (UIImage *)glyphImage;
- (void)setGlyphImage:(UIImage *)image;
- (void)setSelectedGlyphImage:(UIImage *)image;
- (void)setGlyphPackageDescription:(id)description;
- (id)glyphPackageDescription;
@end
@interface CCUIButtonModuleView : UIControl
@end
@interface CCUIRoundButton : UIControl
@end
@interface FCUIActivityControl : UIControl
- (id)defaultAction;
@end
@interface CCUIContentModuleContainerViewController : UIViewController
- (NSString *)moduleIdentifier;
- (UIViewController *)contentViewController;
- (UIView *)moduleContentView;
- (bool)isExpanded;
- (UIGestureRecognizer *)tapRecognizer;
- (UIGestureRecognizer *)expandModuleOnTouchTapRecognizer;
@end
@interface UIImage (CC12Private)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)identifier format:(int)format scale:(CGFloat)scale;
@end

// ---------------------------------------------------------------- No stretching

%group CC13Fluid
%hook _UIFluidSliderInteraction

- (long long)_elasticity {
    return 0;
}

- (void)_setElasticity:(long long)value {
    %orig(0);
}

- (double)_driftFactor {
    return 0.0;
}

- (bool)_shouldScaleOnIndirectInput {
    return false;
}

- (void)_setShouldScaleOnIndirectInput:(bool)value {
    %orig(false);
}

- (void)_targetNewScale:(double)scale {
    %orig(1.0);
}

%end
%end

// iOS 17 draws the speaker on the volume slider larger than iOS 12 did. Shrinks it
// about its own centre, 34 pt above the bottom of the closed slider.
static void CCVolumeGlyph(UIView *slider) {
    CGSize s = slider.bounds.size;
    if (s.width < 40 || s.width > 90 || s.height < s.width * 1.5) return;
    // Only the Control Center module: the pop-up shown for the volume buttons grows
    // while it appears, and adjusting its glyph made it jump.
    bool volume = false, module = false;
    for (UIResponder *r = slider; r; r = r.nextResponder) {
        NSString *name = NSStringFromClass([r class]);
        if ([name containsString:@"Volume"] || [name containsString:@"Audio"]) volume = true;
        if ([r isKindOfClass:NSClassFromString(@"CCUIContentModuleContainerViewController")]) module = true;
    }
    if (!volume || !module) return;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithArray:slider.subviews];
    for (NSUInteger i = 0; i < queue.count; i++) {
        UIView *view = queue[i];
        bool glyph = [NSStringFromClass([view class]) containsString:@"PackageView"] ||
            ([view isKindOfClass:[UIImageView class]] && ((UIImageView *)view).image && view.bounds.size.width < s.width);
        if (!glyph) {
            [queue addObjectsFromArray:view.subviews];
            continue;
        }
        CGPoint centre = [view convertPoint:CGPointMake(s.width / 2, s.height - 34) fromView:slider];
        CGFloat k = 0.855;
        CATransform3D t = CATransform3DMakeTranslation((centre.x - CGRectGetMidX(view.bounds)) * (1 - k),
                                                       (centre.y - CGRectGetMidY(view.bounds)) * (1 - k), 0);
        t = CATransform3DScale(t, k, k, 1.0);
        if (!CATransform3DEqualToTransform(view.layer.sublayerTransform, t)) view.layer.sublayerTransform = t;
    }
}

%group CC13Sliders
%hook CCUIBaseSliderView

- (double)_effectiveStretchAmount {
    return 0.0;
}

- (double)elasticContentStretchAmount {
    return 0.0;
}

- (void)setElasticContentStretchAmount:(double)amount {
    %orig(0.0);
}

- (bool)shouldScaleWithButtonInput {
    return false;
}

- (void)setShouldScaleWithButtonInput:(bool)value {
    %orig(false);
}

- (bool)shouldAlwaysEnableButtonElasticity {
    return false;
}

- (void)layoutSubviews {
    %orig;
    CCVolumeGlyph((UIView *)self);
    // The glyph may be placed after this returns.
    __weak UIView *slider = (UIView *)self;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *strongSlider = slider;
        if (strongSlider) CCVolumeGlyph(strongSlider);
    });
}

%end
%end

// ---------------------------------------------------------------- Helpers

static void CCWalk(UIView *view, void (^block)(UIView *)) {
    block(view);
    for (UIView *child in view.subviews) CCWalk(child, block);
}

static id CCIvar(id object, const char *name) {
    Ivar ivar = class_getInstanceVariable([object class], name);
    return ivar ? object_getIvar(object, ivar) : nil;
}

static UIView *CCAncestor(UIView *view, NSString *name) {
    Class cls = NSClassFromString(name);
    while (view && ![view isKindOfClass:cls]) view = view.superview;
    return view;
}

static bool CCRussian(void) {
    return [[NSLocale preferredLanguages].firstObject hasPrefix:@"ru"];
}

// An empty mask survives iOS resetting alpha and hidden.
static void CCMask(UIView *view, bool hide) {
    static char key;
    if (!view) return;
    bool masked = objc_getAssociatedObject(view, &key) != nil;
    if (hide == masked) return;
    if (hide) {
        objc_setAssociatedObject(view, &key, @(view.userInteractionEnabled), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.layer.mask = [CALayer layer];
        view.userInteractionEnabled = NO;
    } else {
        view.userInteractionEnabled = [objc_getAssociatedObject(view, &key) boolValue];
        view.layer.mask = nil;
        objc_setAssociatedObject(view, &key, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

// Places a view at a rectangle given in the coordinates of root.
static void CCPlace(UIView *view, CGRect target, UIView *root) {
    if (!view.superview) return;
    CGRect r = [view.superview convertRect:target fromView:root];
    CGRect f = view.frame;
    if (fabs(r.origin.x - f.origin.x) > 0.5 || fabs(r.origin.y - f.origin.y) > 0.5 ||
        fabs(r.size.width - f.size.width) > 0.5 || fabs(r.size.height - f.size.height) > 0.5) {
        view.frame = r;
    }
}

static void CCSetCenterY(UIView *view, UIView *root, CGFloat y) {
    if (!view.superview) return;
    CGPoint p = [view.superview convertPoint:CGPointMake(0, y) fromView:root];
    if (fabs(p.y - view.center.y) > 0.5) view.center = CGPointMake(view.center.x, p.y);
}

// ---------------------------------------------------------------- Diagnostics

static void CCDumpView(UIView *view, int depth, NSMutableString *out) {
    CGRect f = view.frame;
    [out appendFormat:@"%*s%@ {%.0f,%.0f,%.0f,%.0f}%@", depth * 2, "", NSStringFromClass([view class]),
        f.origin.x, f.origin.y, f.size.width, f.size.height, view.hidden ? @" hidden" : @""];
    if (view.alpha < 0.99) [out appendFormat:@" a=%.2f", view.alpha];
    if ([view isKindOfClass:[UILabel class]]) [out appendFormat:@" '%@'", ((UILabel *)view).text];
    [out appendString:@"\n"];
    for (UIView *child in view.subviews) CCDumpView(child, depth + 1, out);
}

static void CCDump(UIView *view, NSString *name) {
    static NSMutableSet *done;
    if (!done) done = [NSMutableSet set];
    if ([done containsObject:name]) return;
    [done addObject:name];
    __weak UIView *weakView = view;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *top = weakView.window ?: weakView;
        if (!top) return;
        NSMutableString *out = [NSMutableString string];
        CCDumpView(top, 0, out);
        NSString *path = [NSString stringWithFormat:@"/var/mobile/Documents/CC12-%@.txt", name];
        [out writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    });
}

// ---------------------------------------------------------------- Player overlay (expanded, iOS 12)

// Expanded player of iOS 12 on a 375x667 screen, in points, measured from an
// iPhone 8 screenshot. The card is CCCardWidth x CCCardHeight.
static const CGFloat CCCardWidth = 313.0;
static const CGFloat CCCardHeight = 333.0;
static const CGRect CCCover = {{22.0, 22.0}, {54.0, 54.0}};

static CGRect CCCardRect(CGSize card, CGFloat x, CGFloat y, CGFloat width, CGFloat height) {
    CGFloat sx = card.width / CCCardWidth, sy = card.height / CCCardHeight;
    return CGRectMake(x * sx, y * sy, width * sx, height * sy);
}

// ---------------------------------------------------------------- iOS 12 player icons
// Shapes and sizes are traced from the iOS 12 screenshot, in points.

static UIImage *CCIcon(CGFloat width, CGFloat height, void (^draw)(CGContextRef context)) {
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(width, height)];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIColor whiteColor] set];
        draw(context.CGContext);
    }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static void CCTriangle(CGContextRef c, CGPoint a, CGPoint tip, CGPoint b, CGFloat radius) {
    CGContextMoveToPoint(c, (a.x + b.x) / 2, (a.y + b.y) / 2);
    CGContextAddArcToPoint(c, a.x, a.y, tip.x, tip.y, radius);
    CGContextAddArcToPoint(c, tip.x, tip.y, b.x, b.y, radius);
    CGContextAddArcToPoint(c, b.x, b.y, a.x, a.y, radius);
    CGContextClosePath(c);
    CGContextFillPath(c);
}

// The player symbols of iOS 13 itself, taken from its firmware by OldWallpaper15.
// Without that package the drawings below are used.
static UIImage *CC13Glyph(NSString *name, CGFloat width, CGFloat height) {
    NSString *path = [NSString stringWithFormat:@"/var/jb/Library/OldWallpaper15/Player/%@.png", name];
    CGImageRef file = [UIImage imageWithContentsOfFile:path].CGImage;
    if (!file) return nil;
    CGFloat pixels = width > 0 ? CGImageGetWidth(file) / width : CGImageGetHeight(file) / height;
    return [[UIImage imageWithCGImage:file scale:pixels orientation:UIImageOrientationUp]
        imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

// Centred on the button: the triangle sits 0.9 pt to the right, as in iOS 12.
static UIImage *CCPlayImage(void) {
    UIImage *system = CC13Glyph(@"play.fill", 0, 34);
    if (system) return system;
    return CCIcon(34, 35, ^(CGContextRef c) {
        CCTriangle(c, CGPointMake(3.45, 0.2), CGPointMake(33.85, 17.5), CGPointMake(3.45, 34.8), 1.5);
    });
}

// Proportions from an iOS 11 screenshot of the same player with music playing.
static UIImage *CCPauseImage(void) {
    UIImage *system = CC13Glyph(@"pause.fill", 0, 33);
    if (system) return system;
    return CCIcon(25.7, 33, ^(CGContextRef c) {
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 11, 33) cornerRadius:1.8] fill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(14.7, 0, 11, 33) cornerRadius:1.8] fill];
    });
}

static UIImage *CCSkipImage(bool forward) {
    UIImage *system = CC13Glyph(forward ? @"forward.fill" : @"backward.fill", 34, 0);
    if (system) return system;
    return CCIcon(29.9, 18.9, ^(CGContextRef c) {
        if (forward) {
            CGContextTranslateCTM(c, 29.9, 0);
            CGContextScaleCTM(c, -1, 1);
        }
        // One path, so the overlapping tip does not show.
        CGContextMoveToPoint(c, 0, 9.45);
        CGContextAddLineToPoint(c, 15.0, 0.15);
        CGContextAddArcToPoint(c, 15.35, 0, 15.35, 9, 0.4);
        CGContextAddLineToPoint(c, 15.35, 9.22);
        CGContextAddLineToPoint(c, 29.5, 0.15);
        CGContextAddArcToPoint(c, 29.9, 0, 29.9, 9, 0.4);
        CGContextAddArcToPoint(c, 29.9, 18.9, 15, 9.45, 0.4);
        CGContextAddLineToPoint(c, 15.35, 9.68);
        CGContextAddArcToPoint(c, 15.35, 18.9, 0, 9.45, 0.4);
        CGContextClosePath(c);
        CGContextFillPath(c);
    });
}

// Three rings and a triangle; the image centre is the centre of the round button.
static UIImage *CCAirPlayImage(void) {
    UIImage *system = CC13Glyph(@"airplayaudio", 21, 0);
    if (system) return system;
    return CCIcon(20, 20, ^(CGContextRef c) {
        CGFloat radii[3] = {2.84, 5.58, 8.27};
        CGFloat ends[3] = {38, 45, 47};
        for (int i = 0; i < 3; i++) {
            CGFloat angle = ends[i] * M_PI / 180;
            UIBezierPath *ring = [UIBezierPath bezierPathWithArcCenter:CGPointMake(9.7, 9.3) radius:radii[i]
                                                           startAngle:M_PI - angle endAngle:angle clockwise:YES];
            ring.lineWidth = 1.5;
            [ring stroke];
        }
        CCTriangle(c, CGPointMake(2.85, 19.35), CGPointMake(10, 11.2), CGPointMake(17.15, 19.35), 0.4);
    });
}

static UIImage *CCSpeakerImage(bool waves) {
    UIImage *system = waves ? CC13Glyph(@"speaker.2.fill", 0, 14.5) : CC13Glyph(@"speaker.1.fill", 0, 13);
    if (system) return system;
    return CCIcon(waves ? 14.5 : 6.3, 13, ^(CGContextRef c) {
        UIBezierPath *body = [UIBezierPath bezierPath];
        [body moveToPoint:CGPointMake(0, 4.85)];
        [body addLineToPoint:CGPointMake(1.75, 4.85)];
        [body addLineToPoint:CGPointMake(6.2, 1.8)];
        [body addLineToPoint:CGPointMake(6.2, 11.2)];
        [body addLineToPoint:CGPointMake(1.75, 8.15)];
        [body addLineToPoint:CGPointMake(0, 8.15)];
        [body closePath];
        body.lineWidth = 0.3;
        body.lineJoinStyle = kCGLineJoinRound;
        [body fill];
        [body stroke];
        if (!waves) return;
        CGFloat radii[3] = {3.4, 6.35, 9.1};
        CGFloat ends[3] = {44, 40, 38};
        for (int i = 0; i < 3; i++) {
            CGFloat angle = ends[i] * M_PI / 180;
            UIBezierPath *wave = [UIBezierPath bezierPathWithArcCenter:CGPointMake(4.85, 6.5) radius:radii[i]
                                                            startAngle:-angle endAngle:angle clockwise:YES];
            wave.lineWidth = 0.95;
            wave.lineCapStyle = kCGLineCapRound;
            [wave stroke];
        }
    });
}

static UIImage *CCScaled(UIImage *image, CGFloat k) {
    if (fabs(k - 1) < 0.01) return image;
    CGSize size = CGSizeMake(image.size.width * k, image.size.height * k);
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    UIImage *scaled = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [image drawInRect:CGRectMake(0, 0, size.width, size.height)];
    }];
    return [scaled imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static bool CCPlaying;
// Until this moment the icon shows what was just tapped: the player answers late.
static CFTimeInterval CCPlayHold;
static void CCRefresh(UIView *view);

// ---------------------------------------------------------------- iOS 12 scrubber

// A thin track with a small round knob. Dragging starts anywhere on the track
// and moves the knob by the distance the finger travels. Sizes and the spring
// were measured from a screen recording of iOS 12.
@interface CC12Scrubber : UISlider
@property (nonatomic) CGFloat startX;
@property (nonatomic) float startValue;
@property (nonatomic, strong) UIView *knob;
@property (nonatomic, strong) UIViewPropertyAnimator *spring;
@property (nonatomic) bool grown;
// The time labels under the track; the grown knob pushes them down.
@property (nonatomic, weak) UILabel *leftLabel;
@property (nonatomic, weak) UILabel *rightLabel;
@end

@implementation CC12Scrubber
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    // The slider's own thumb is invisible; a view that can be scaled stands in.
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(7, 7)];
    UIImage *clear = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {}];
    [self setThumbImage:clear forState:UIControlStateNormal];
    [self setThumbImage:clear forState:UIControlStateHighlighted];
    _knob = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 29, 29)];
    _knob.backgroundColor = [UIColor whiteColor];
    _knob.layer.cornerRadius = 14.5;
    _knob.userInteractionEnabled = NO;
    _knob.transform = CGAffineTransformMakeScale(7.0 / 29.0, 7.0 / 29.0);
    [self addSubview:_knob];
    return self;
}
- (CGRect)trackRectForBounds:(CGRect)bounds {
    return CGRectMake(0, CGRectGetMidY(bounds) - 1.5, bounds.size.width, 3);
}
- (CGRect)thumbRectForBounds:(CGRect)bounds trackRect:(CGRect)rect value:(float)value {
    float span = self.maximumValue - self.minimumValue;
    CGFloat part = span > 0 ? (value - self.minimumValue) / span : 0;
    return CGRectMake(rect.origin.x + part * (rect.size.width - 7), CGRectGetMidY(rect) - 3.5, 7, 7);
}
- (void)placeKnob {
    if (!self.knob) return;
    CGRect thumb = [self thumbRectForBounds:self.bounds trackRect:[self trackRectForBounds:self.bounds] value:self.value];
    self.knob.center = CGPointMake(CGRectGetMidX(thumb), CGRectGetMidY(thumb));
    [self bringSubviewToFront:self.knob];
    [self dodgeLabels];
}
- (void)dodgeLabels {
    UILabel *first = self.leftLabel, *second = self.rightLabel;
    if (!first || !second) return;
    for (UILabel *label in @[first, second]) {
        bool left = label == first;
        CGFloat x = [self convertPoint:self.knob.center toView:label.superview].x;
        CGFloat text = label.intrinsicContentSize.width;
        CGFloat edge = label.center.x + (left ? -1 : 1) * (label.bounds.size.width / 2 - text);
        bool under = self.grown && (left ? x - 14.5 < edge + 5 : x + 14.5 > edge - 5);
        CGFloat drop = under ? 9 : 0;
        if (label.transform.ty == drop) continue;
        [UIView animateWithDuration:0.15 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
            label.transform = CGAffineTransformMakeTranslation(0, drop);
        } completion:nil];
    }
}
- (void)grow:(bool)big {
    self.grown = big;
    [self.spring stopAnimation:YES];
    UISpringTimingParameters *timing = [[UISpringTimingParameters alloc] initWithMass:1 stiffness:361 damping:27
                                                                     initialVelocity:CGVectorMake(0, 0)];
    self.spring = [[UIViewPropertyAnimator alloc] initWithDuration:0 timingParameters:timing];
    CGFloat k = big ? 1.0 : 7.0 / 29.0;
    __weak UIView *knob = self.knob;
    [self.spring addAnimations:^{
        knob.transform = CGAffineTransformMakeScale(k, k);
    }];
    [self.spring startAnimation];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    [self placeKnob];
}
- (void)setValue:(float)value {
    [super setValue:value];
    [self placeKnob];
}
- (void)setValue:(float)value animated:(BOOL)animated {
    [super setValue:value animated:animated];
    [self placeKnob];
}
- (void)setMaximumValue:(float)value {
    [super setMaximumValue:value];
    [self placeKnob];
}
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    self.startX = [touch locationInView:self].x;
    self.startValue = self.value;
    self.highlighted = YES;
    [self grow:true];
    [self dodgeLabels];
    return YES;
}
- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    CGFloat moved = [touch locationInView:self].x - self.startX;
    self.value = self.startValue + moved / MAX(self.bounds.size.width, 1) * (self.maximumValue - self.minimumValue);
    [self sendActionsForControlEvents:UIControlEventValueChanged];
    // The labels' text has just changed.
    [self dodgeLabels];
    return YES;
}
- (void)letGo {
    self.highlighted = NO;
    [self grow:false];
    [self dodgeLabels];
}
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    [self letGo];
}
- (void)cancelTrackingWithEvent:(UIEvent *)event {
    [self letGo];
}
// Control Center's own swipes must not take the finger away.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    return gesture.view == self;
}
@end

static NSString *CCClock(double seconds) {
    long t = (long)MAX(seconds, 0);
    if (t >= 3600) return [NSString stringWithFormat:@"%ld:%02ld:%02ld", t / 3600, t / 60 % 60, t % 60];
    return [NSString stringWithFormat:@"%ld:%02ld", t / 60, t % 60];
}

// ---------------------------------------------------------------- iOS 13 list of outputs

// The list iOS 13.4.1 shows inside the player card (MPAVRoutingViewController in
// MediaControls): rows of 52 pt, a 28 pt icon 24 pt from the left, text 16 pt after it,
// separators from 69 pt, a 50 % black selection and a checkmark on the output in use.
// iOS 17 presents its own list instead, and that presentation hung SpringBoard under
// the iOS 12 card, so it is never opened here: only the routing controller is asked.

static NSString *CCRouteText(id route, NSString *name) {
    SEL get = NSSelectorFromString(name);
    if (![route respondsToSelector:get]) return nil;
    id value = ((id (*)(id, SEL))objc_msgSend)(route, get);
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

static bool CCRouteFlag(id route, NSString *name) {
    SEL get = NSSelectorFromString(name);
    return [route respondsToSelector:get] && ((BOOL (*)(id, SEL))objc_msgSend)(route, get);
}

static UIImage *CCRouteIcon(id route) {
    NSString *name = [CCRouteText(route, @"routeName") lowercaseString] ?: @"";
    NSString *asset = @"speaker", *symbol = @"hifispeaker.fill";
    if (CCRouteFlag(route, @"isDeviceRoute") || CCRouteFlag(route, @"isDeviceSpeakerRoute")) {
        asset = @"iphone"; symbol = @"iphone";
    } else if ([name containsString:@"airpods"]) {
        asset = @"airpods"; symbol = @"airpods";
    } else if ([name containsString:@"homepod"]) {
        asset = @"homePod"; symbol = @"homepod.fill";
    } else if ([name containsString:@"apple tv"] || [name containsString:@"appletv"]) {
        asset = @"appleTV"; symbol = @"appletv.fill";
    } else if (!CCRouteFlag(route, @"isAirPlayRoute")) {
        asset = @"genericBluetooth"; symbol = @"headphones";
    }
    UIImage *image = [UIImage imageWithContentsOfFile:
        [NSString stringWithFormat:@"/var/jb/Library/OldWallpaper15/Routes/%@@2x.png", asset]];
    if (!image) image = [UIImage systemImageNamed:symbol];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

// The checkmark of iOS 13.4.1 itself, cut from its firmware by OldWallpaper15 (8 pixels to the
// point). iOS 17 draws its own shape for the same name.
static UIImage *CCCheckmark(void) {
    static UIImage *ready;
    if (ready) return ready;
    CGImageRef file = [UIImage imageWithContentsOfFile:@"/var/jb/Library/OldWallpaper15/Player/checkmark.png"].CGImage;
    if (!file) return nil;
    ready = [[UIImage imageWithCGImage:file scale:8 orientation:UIImageOrientationUp]
        imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    return ready;
}

// The AirPlay button of iOS 13.4.1 is an animated package of its firmware (circle included), taken
// by OldWallpaper15. While the list is open its state is "playpause", as set by
// -[MediaControlsRoutingButtonView _updateGlyphState], with the transitions written in the package.
@interface CC13RouteGlyph : UIView
- (bool)showList:(bool)list animated:(bool)animated;
@end

@implementation CC13RouteGlyph {
    id _package, _states;
    CALayer *_root;
    int _shown;
    BOOL _list;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:CGRectMake(0, 0, 36, 36)])) return nil;
    self.userInteractionEnabled = NO;
    NSURL *file = [NSURL fileURLWithPath:@"/var/jb/Library/OldWallpaper15/Player/AudioRoutingControl-Dark.ca"];
    SEL open = NSSelectorFromString(@"packageWithContentsOfURL:type:options:error:");
    Class packages = NSClassFromString(@"CAPackage"), controllers = NSClassFromString(@"CAStateController");
    if (![packages respondsToSelector:open] || ![controllers instancesRespondToSelector:NSSelectorFromString(@"initWithLayer:")])
        return nil;
    _package = ((id (*)(id, SEL, NSURL *, NSString *, id, NSError **))objc_msgSend)(packages, open, file,
        @"com.apple.coreanimation-bundle", nil, NULL);
    _root = [_package valueForKey:@"rootLayer"];
    if (!_root) return nil;
    self.layer.geometryFlipped = [[_package valueForKey:@"geometryFlipped"] boolValue];
    _root.position = CGPointMake(18, 18);
    [self.layer addSublayer:_root];
    _states = ((id (*)(id, SEL, CALayer *))objc_msgSend)([controllers alloc], NSSelectorFromString(@"initWithLayer:"), _root);
    _shown = -1;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(routeChanged) name:AVAudioSessionRouteChangeNotification object:nil];
    return self;
}
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
// Как в 13.4.1: при смене выхода звука значок плавно переходит в состояние «active» (и обратно)
- (void)routeChanged {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self showList:self->_list animated:YES];
    });
}
// -[MediaControlsRoutingButtonView _updateGlyphState] iOS 13.4.1: режим 0 — состояние «null», 1 — «active» (звук идёт не
// на встроенный динамик: наушники, AirPlay), 2 — «playpause» (открыт список устройств)
// Answers whether the state could be set.
- (bool)showList:(bool)list animated:(bool)animated {
    _list = list;
    bool away = false;
    for (AVAudioSessionPortDescription *port in AVAudioSession.sharedInstance.currentRoute.outputs)
        if (![port.portType hasPrefix:@"BuiltIn"] && ![port.portType isEqualToString:AVAudioSessionPortBuiltInSpeaker])
            away = true;
    int mode = list ? 2 : (away ? 1 : 0);
    if (_shown == mode) return true;
    SEL named = NSSelectorFromString(@"stateWithName:");
    SEL plain = NSSelectorFromString(@"setState:ofLayer:");
    SEL moving = NSSelectorFromString(@"setState:ofLayer:transitionSpeed:");
    if (![_root respondsToSelector:named] || ![_states respondsToSelector:plain]) return false;
    id state = mode ? ((id (*)(id, SEL, NSString *))objc_msgSend)(_root, named, mode == 2 ? @"playpause" : @"active") : nil;
    if (mode && !state) return false;
    bool first = _shown < 0;
    _shown = mode;
    if (animated && !first && [_states respondsToSelector:moving]) {
        ((void (*)(id, SEL, id, CALayer *, float))objc_msgSend)(_states, moving, state, _root, 1.0f);
    } else {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        ((void (*)(id, SEL, id, CALayer *))objc_msgSend)(_states, plain, state, _root);
        [CATransaction commit];
    }
    return true;
}
@end

@interface CC13RouteCell : UITableViewCell
@end

@implementation CC13RouteCell
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat h = self.contentView.bounds.size.height, w = self.contentView.bounds.size.width;
    self.imageView.frame = CGRectMake(24, (h - 28) / 2, 28, 28);
    CGFloat x = 68, width = w - x - 8;
    if (self.detailTextLabel.text.length) {
        CGFloat top = ceil(self.textLabel.font.lineHeight), bottom = ceil(self.detailTextLabel.font.lineHeight);
        CGFloat y = (h - top - bottom) / 2;
        self.textLabel.frame = CGRectMake(x, y, width, top);
        self.detailTextLabel.frame = CGRectMake(x, y + top, width, bottom);
    } else {
        self.textLabel.frame = CGRectMake(x, 0, width, h);
    }
    // iOS 13.4.1 moves the checkmark 3 pt from the usual place.
    self.accessoryView.transform = CGAffineTransformMakeTranslation(-3, 0);
}
@end

@interface CC13Routes : UITableView <UITableViewDataSource, UITableViewDelegate>
- (void)start;
- (void)stop;
@end

@implementation CC13Routes {
    id _controller;
    NSArray *_routes;
    NSTimer *_poll;
    NSString *_chosen;
    CFTimeInterval _chosenAt;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame style:UITableViewStylePlain])) return nil;
    self.dataSource = self;
    self.delegate = self;
    self.backgroundColor = [UIColor clearColor];
    self.rowHeight = 52;
    self.separatorInset = UIEdgeInsetsMake(0, 69, 0, 0);
    self.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.18];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.tableFooterView = [UIView new];
    return self;
}

- (void)start {
    if (!_controller) {
        Class cls = NSClassFromString(@"MPAVRoutingController");
        SEL make = NSSelectorFromString(@"initWithName:");
        if (![cls instancesRespondToSelector:make]) return;
        _controller = ((id (*)(id, SEL, NSString *))objc_msgSend)([cls alloc], make, @"CC12");
    }
    SEL mode = NSSelectorFromString(@"setDiscoveryMode:");
    if ([_controller respondsToSelector:mode]) ((void (*)(id, SEL, NSInteger))objc_msgSend)(_controller, mode, 3);
    [_poll invalidate];
    __weak CC13Routes *weakSelf = self;
    _poll = [NSTimer timerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *timer) {
        CC13Routes *list = weakSelf;
        if (!list) [timer invalidate];
        else if (!list.window) [list stop];
        else [list fetch];
    }];
    [[NSRunLoop mainRunLoop] addTimer:_poll forMode:NSRunLoopCommonModes];
    [self fetch];
}

- (void)stop {
    [_poll invalidate];
    _poll = nil;
    SEL mode = NSSelectorFromString(@"setDiscoveryMode:");
    if ([_controller respondsToSelector:mode]) ((void (*)(id, SEL, NSInteger))objc_msgSend)(_controller, mode, 0);
}

- (void)fetch {
    SEL ask = NSSelectorFromString(@"fetchAvailableRoutesWithCompletionQueue:completionHandler:");
    if (![_controller respondsToSelector:ask]) return;
    __weak CC13Routes *weakSelf = self;
    void (^done)(NSArray *) = ^(NSArray *routes) {
        CC13Routes *list = weakSelf;
        if (list && [routes isKindOfClass:[NSArray class]]) [list show:routes];
    };
    ((void (*)(id, SEL, dispatch_queue_t, id))objc_msgSend)(_controller, ask, dispatch_get_main_queue(), done);
}

- (void)show:(NSArray *)routes {
    if (self.tracking || self.decelerating) return;
    _routes = routes;
    [self reloadData];
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return _routes.count;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"route"];
    if (!cell) {
        cell = [[CC13RouteCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"route"];
        cell.backgroundColor = [UIColor clearColor];
        cell.textLabel.textColor = [UIColor whiteColor];
        cell.textLabel.font = [UIFont systemFontOfSize:17];
        cell.detailTextLabel.textColor = [UIColor lightGrayColor];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12];
        cell.imageView.contentMode = UIViewContentModeCenter;
        cell.imageView.tintColor = [UIColor whiteColor];
        cell.tintColor = [UIColor whiteColor];
        UIView *selected = [UIView new];
        selected.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
        cell.selectedBackgroundView = selected;
    }
    id route = _routes[path.row];
    cell.textLabel.text = CCRouteText(route, @"routeName");
    cell.imageView.image = CCRouteIcon(route);
    // The tapped row is marked at once; the controller confirms it a little later.
    bool picked = CCRouteFlag(route, @"isPicked");
    if (_chosen && CACurrentMediaTime() - _chosenAt < 4)
        picked = [_chosen isEqualToString:CCRouteText(route, @"routeUID") ?: @""];
    UIImage *mark = CCCheckmark();
    cell.accessoryView = picked && mark ? [[UIImageView alloc] initWithImage:mark] : nil;
    cell.accessoryView.tintColor = [UIColor whiteColor];
    // Without the package that holds the image the system checkmark is better than none.
    cell.accessoryType = picked && !mark ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    if (path.row >= (NSInteger)_routes.count) return;
    id route = _routes[path.row];
    SEL pick = NSSelectorFromString(@"pickRoute:withPassword:completion:");
    if (![_controller respondsToSelector:pick]) return;
    _chosen = CCRouteText(route, @"routeUID");
    _chosenAt = CACurrentMediaTime();
    void (^done)(void) = ^{};
    ((void (*)(id, SEL, id, id, id))objc_msgSend)(_controller, pick, route, nil, done);
    [self reloadData];
}

@end

// Set while the small module is being opened to show the list.
static CFTimeInterval CCWantRoutes;

@interface CC12Overlay : UIView
@property (nonatomic, strong) CC13Routes *routes;
@property (nonatomic, strong) UIView *routesLine;
@property (nonatomic) bool picking;
- (void)setPicking:(bool)picking animated:(bool)animated;
@property (nonatomic, weak) MRUNowPlayingView *player;
@property (nonatomic, strong) UIView *separator;
@property (nonatomic, strong) UIView *progressLine;
@property (nonatomic, strong) UILabel *routeLabel;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIButton *airPlay;
@property (nonatomic, strong) CC13RouteGlyph *airGlyph;
@property (nonatomic, strong) UISlider *volume;
@property (nonatomic, strong) UIImageView *low;
@property (nonatomic, strong) UIImageView *high;
@property (nonatomic, strong) UIView *tile;
@property (nonatomic, strong) UIImageView *appIcon;
@property (nonatomic, strong) CC12Scrubber *seek;
@property (nonatomic, strong) UILabel *elapsedLabel;
@property (nonatomic, strong) UILabel *remainingLabel;
@property (nonatomic, strong) NSTimer *timer;
// Playback position reported by the player: `elapsed` seconds at time `stamp`.
@property (nonatomic) double duration;
@property (nonatomic) double elapsed;
@property (nonatomic) double stamp;
@property (nonatomic) double rate;
@property (nonatomic) double holdUntil;
- (void)updateTime;
@end

static MRUNowPlayingViewController *CCPlayerController(UIView *view) {
    Class cls = NSClassFromString(@"MRUNowPlayingViewController");
    for (UIResponder *r = view; r; r = r.nextResponder) {
        if ([r isKindOfClass:cls]) return (MRUNowPlayingViewController *)r;
    }
    return nil;
}

static bool CCIsIdle(UIView *player) {
    MRUNowPlayingViewController *vc = CCPlayerController(player);
    if (!vc) return false;
    MRUNowPlayingInfo *info = [[[vc controller] metadataController] nowPlayingInfo];
    return !info || [info showPlaceholder] || [info title].length == 0;
}

// -[MediaControlsParentContainerView layoutSubviews] of iOS 13.4.1: the player and the AirPlay
// list stand one above the other and move together by the height of the middle part, for 0.25 s on
// the default curve: the list comes down from under the header, the controls leave under the
// volume. A moving part is cut to that window by a mask that moves the opposite way.
static void CCSlide(UIView *view, UIView *host, CGRect window, CGFloat from, CGFloat to) {
    CALayer *mask = [CALayer layer];
    mask.backgroundColor = [UIColor blackColor].CGColor;
    mask.frame = [view convertRect:window fromView:host];
    mask.frame = CGRectOffset(mask.frame, 0, -to);
    view.layer.mask = mask;
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
        if (view.layer.mask == mask) view.layer.mask = nil;
        [view.layer removeAnimationForKey:@"cc13.slide"];
    }];
    CABasicAnimation *move = [CABasicAnimation animationWithKeyPath:@"position.y"];
    move.additive = YES;
    move.fromValue = @(from);
    move.toValue = @(to);
    move.duration = 0.25;
    move.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    move.fillMode = kCAFillModeForwards;
    move.removedOnCompletion = NO;
    [view.layer addAnimation:move forKey:@"cc13.slide"];
    CABasicAnimation *back = [move copy];
    back.fromValue = @(to - from);
    back.toValue = @0;
    [mask addAnimation:back forKey:@"cc13.slide"];
    [CATransaction commit];
}

@implementation CC12Overlay

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    UIColor *dim = [UIColor colorWithWhite:1.0 alpha:0.18];
    _separator = [UIView new];
    _separator.backgroundColor = dim;
    _progressLine = [UIView new];
    _progressLine.backgroundColor = dim;
    _progressLine.layer.cornerRadius = 1.5;
    _routeLabel = [UILabel new];
    _routeLabel.text = @"iPhone";
    _routeLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.55];
    _titleLabel = [UILabel new];
    _titleLabel.text = CCRussian() ? @"Музыка" : @"Music";
    _titleLabel.textColor = [UIColor whiteColor];
    _airPlay = [UIButton buttonWithType:UIButtonTypeSystem];
    _airPlay.tintColor = [UIColor whiteColor];
    _airPlay.backgroundColor = dim;
    [_airPlay addTarget:self action:@selector(routeTapped:) forControlEvents:UIControlEventTouchUpInside];
    // Without the package the system symbol stays.
    CC13RouteGlyph *glyph = [CC13RouteGlyph new];
    if ([glyph showList:false animated:false]) {
        _airGlyph = glyph;
        _airPlay.backgroundColor = [UIColor clearColor];
        [_airPlay addSubview:glyph];
    }
    _volume = [UISlider new];
    _volume.minimumTrackTintColor = [UIColor colorWithWhite:1.0 alpha:0.85];
    _volume.maximumTrackTintColor = [UIColor colorWithWhite:1.0 alpha:0.22];
    [_volume addTarget:self action:@selector(volumeChanged:) forControlEvents:UIControlEventValueChanged];
    _low = [UIImageView new];
    _high = [UIImageView new];
    for (UIImageView *icon in @[_low, _high]) {
        icon.tintColor = [UIColor colorWithWhite:1.0 alpha:0.85];
        icon.contentMode = UIViewContentModeCenter;
    }
    // Idle cover: the Music icon installed on the device on a light tile.
    _tile = [UIView new];
    _tile.backgroundColor = dim;
    _tile.userInteractionEnabled = NO;
    _tile.layer.cornerRadius = 14;
    _tile.layer.cornerCurve = kCACornerCurveContinuous;
    _appIcon = [UIImageView new];
    if ([UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)]) {
        _appIcon.image = [UIImage _applicationIconImageForBundleIdentifier:@"com.apple.Music" format:2
                                                                     scale:[UIScreen mainScreen].scale];
    }
    [_tile addSubview:_appIcon];
    _seek = [CC12Scrubber new];
    _seek.minimumTrackTintColor = [UIColor colorWithWhite:1.0 alpha:0.95];
    _seek.maximumTrackTintColor = dim;
    [_seek addTarget:self action:@selector(seekMoved:) forControlEvents:UIControlEventValueChanged];
    [_seek addTarget:self action:@selector(seekEnded:)
        forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside];
    _elapsedLabel = [UILabel new];
    _remainingLabel = [UILabel new];
    _remainingLabel.textAlignment = NSTextAlignmentRight;
    _seek.leftLabel = _elapsedLabel;
    _seek.rightLabel = _remainingLabel;
    for (UILabel *label in @[_elapsedLabel, _remainingLabel]) {
        label.textColor = [UIColor colorWithWhite:1.0 alpha:0.55];
        label.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightRegular];
    }
    _seek.hidden = _elapsedLabel.hidden = _remainingLabel.hidden = YES;
    for (UIView *v in @[_separator, _progressLine, _tile, _routeLabel, _titleLabel, _airPlay, _volume, _low, _high,
                        _elapsedLabel, _remainingLabel, _seek]) {
        [self addSubview:v];
    }
    return self;
}

// Only the controls take touches; everything else falls through to the real player.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self ? nil : hit;
}

- (void)routeTapped:(UIButton *)sender {
    [self setPicking:!self.picking animated:true];
}

// The two parts that trade places: the AirPlay list, and everything between header and volume.
- (NSArray<UIView *> *)slidingParts:(bool)list {
    NSMutableArray *parts = [NSMutableArray array];
    if (list) {
        if (self.routes) [parts addObject:self.routes];
    } else {
        [parts addObjectsFromArray:@[self.progressLine, self.seek, self.elapsedLabel, self.remainingLabel]];
        UIView *time = [self.player timeControlsView], *transport = [self.player transportControlsView];
        if (time) [parts addObject:time];
        if (transport) [parts addObject:transport];
    }
    return parts;
}

// -[MRPlatterViewController _setRoutingPickerVisible:animated:] of iOS 13.4.1.
- (void)setPicking:(bool)picking animated:(bool)animated {
    if (_picking == picking) return;
    UIView *host = self;
    CGRect window = CCCardRect(self.bounds.size, 0, 98.5, CCCardWidth, 179);
    CGFloat height = window.size.height;
    // The part that leaves is hidden by the change below, so its picture does the leaving.
    UIView *leaving = nil;
    if (animated && self.window && height > 0) {
        leaving = [[UIView alloc] initWithFrame:window];
        leaving.clipsToBounds = YES;
        leaving.userInteractionEnabled = NO;
        for (UIView *part in [self slidingParts:!picking]) {
            if (part.hidden || part.alpha < 0.01 || !part.window) continue;
            UIView *picture = [part snapshotViewAfterScreenUpdates:NO];
            if (!picture) continue;
            picture.frame = [leaving convertRect:part.bounds fromView:part];
            [leaving addSubview:picture];
        }
    }
    _picking = picking;
    [self.airGlyph showList:picking animated:animated];
    if (picking) {
        if (!self.routes) {
            self.routes = [[CC13Routes alloc] initWithFrame:CGRectZero];
            self.routesLine = [UIView new];
            self.routesLine.backgroundColor = self.separator.backgroundColor;
            [self addSubview:self.routes];
            [self addSubview:self.routesLine];
            [self setNeedsLayout];
            [self layoutIfNeeded];
        }
        [self.routes start];
    } else {
        [self.routes stop];
    }
    self.routes.hidden = self.routesLine.hidden = !picking;
    if (self.player) CCRefresh(self.player);
    if (!leaving) return;
    [self addSubview:leaving];
    // The list lives above the window, the controls below it.
    CGFloat out = picking ? height : -height;
    for (UIView *picture in leaving.subviews) {
        picture.layer.transform = CATransform3DIdentity;
        CABasicAnimation *move = [CABasicAnimation animationWithKeyPath:@"position.y"];
        move.additive = YES;
        move.fromValue = @0;
        move.toValue = @(out);
        move.duration = 0.25;
        move.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        move.fillMode = kCAFillModeForwards;
        move.removedOnCompletion = NO;
        [picture.layer addAnimation:move forKey:@"cc13.slide"];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [leaving removeFromSuperview];
    });
    for (UIView *part in [self slidingParts:picking]) {
        // A part with a mask of its own is one the card keeps invisible.
        if (part.hidden || part.layer.mask || !part.window) continue;
        CCSlide(part, host, window, -out, 0);
    }
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self.timer invalidate];
    self.timer = nil;
    if (!self.window) return;
    __weak CC12Overlay *weakSelf = self;
    self.timer = [NSTimer timerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer) {
        CC12Overlay *overlay = weakSelf;
        if (!overlay) [timer invalidate];
        else if (!overlay.hidden && OWVisible(overlay)) [overlay updateTime];
    }];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
    [self updateTime];
}

- (void)updateTime {
    static void (*query)(dispatch_queue_t, void (^)(NSDictionary *));
    if (!query) {
        void *remote = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        if (remote) query = (void (*)(dispatch_queue_t, void (^)(NSDictionary *)))
            dlsym(remote, "MRMediaRemoteGetNowPlayingInfo");
    }
    if (!query) return;
    __weak CC12Overlay *weakSelf = self;
    query(dispatch_get_main_queue(), ^(NSDictionary *info) {
        CC12Overlay *overlay = weakSelf;
        if (!overlay || overlay.seek.tracking) return;
        bool had = overlay.duration > 0;
        // Right after seeking the player still reports the old position.
        if (CACurrentMediaTime() >= overlay.holdUntil) {
            NSNumber *rate = info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"];
            NSDate *date = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
            overlay.duration = [info[@"kMRMediaRemoteNowPlayingInfoDuration"] doubleValue];
            overlay.elapsed = [info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"] doubleValue];
            overlay.rate = rate ? [rate doubleValue] : (CCPlaying ? 1.0 : 0.0);
            overlay.stamp = date ? date.timeIntervalSinceReferenceDate : [NSDate timeIntervalSinceReferenceDate];
        }
        // Live streams have no length; the player then shows the system controls.
        if (!isfinite(overlay.duration) || overlay.duration > 86400) overlay.duration = 0;
        [overlay showTime];
        if (had != (overlay.duration > 0) && overlay.player) CCRefresh(overlay.player);
    });
}

- (void)showTime {
    if (self.duration <= 0) return;
    double now = [NSDate timeIntervalSinceReferenceDate];
    double position = self.elapsed + self.rate * (now - self.stamp);
    position = MIN(MAX(position, 0), self.duration);
    self.seek.maximumValue = self.duration;
    self.seek.value = position;
    [self showClock:position];
}

- (void)showClock:(double)position {
    self.elapsedLabel.text = CCClock(position);
    // Both numbers are cut to whole seconds, so they always add up to the length.
    self.remainingLabel.text = [@"\u2212" stringByAppendingString:CCClock((long)self.duration - (long)position)];
}

- (void)seekMoved:(UISlider *)sender {
    [self showClock:sender.value];
}

- (void)seekEnded:(UISlider *)sender {
    static void (*seek)(double);
    if (!seek) {
        void *remote = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        if (remote) seek = (void (*)(double))dlsym(remote, "MRMediaRemoteSetElapsedTime");
    }
    if (!seek) return;
    seek(sender.value);
    self.elapsed = sender.value;
    self.stamp = [NSDate timeIntervalSinceReferenceDate];
    self.holdUntil = CACurrentMediaTime() + 1.0;
    [self showClock:sender.value];
}

- (void)volumeChanged:(UISlider *)sender {
    MRUNowPlayingVolumeControlsView *controls = [self.player volumeControlsView];
    UISlider *real = [controls slider];
    if (!real) return;
    real.value = sender.value;
    [controls sliderValueChanged:real];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize card = self.bounds.size;
    CGFloat w = card.width, k = w / CCCardWidth;
    self.separator.frame = CCCardRect(card, 0, 98, CCCardWidth, 0.5);
    // Between the header and the volume slider.
    self.routes.frame = CCCardRect(card, 0, 98.5, CCCardWidth, 179);
    self.routesLine.frame = CCCardRect(card, 0, 277.5, CCCardWidth, 0.5);
    self.progressLine.frame = CCCardRect(card, 25, 121, 267, 3);
    self.seek.frame = CCCardRect(card, 25, 104.5, 267, 36);
    // Placed by centre and size: the scrubber moves these with a transform.
    CGRect elapsed = CCCardRect(card, 25.5, 130, 90, 17), remaining = CCCardRect(card, 199.5, 130, 90, 17);
    self.elapsedLabel.bounds = CGRectMake(0, 0, elapsed.size.width, elapsed.size.height);
    self.elapsedLabel.center = CGPointMake(CGRectGetMidX(elapsed), CGRectGetMidY(elapsed));
    self.remainingLabel.bounds = CGRectMake(0, 0, remaining.size.width, remaining.size.height);
    self.remainingLabel.center = CGPointMake(CGRectGetMidX(remaining), CGRectGetMidY(remaining));
    self.tile.frame = CCCardRect(card, CCCover.origin.x, CCCover.origin.y, CCCover.size.width, CCCover.size.height);
    self.appIcon.frame = CGRectInset(self.tile.bounds, 14 * k, 14 * k);
    self.routeLabel.font = [UIFont systemFontOfSize:10 * k weight:UIFontWeightMedium];
    self.titleLabel.font = [UIFont boldSystemFontOfSize:15.5 * k];
    self.routeLabel.frame = CCCardRect(card, 87.5, 32, 150, 16);
    self.titleLabel.frame = CCCardRect(card, 87.5, 47, 150, 22);

    // кнопка как была: 34 * k; рисунок из прошивки 36 pt, поэтому сжимается вместе с кнопкой
    CGFloat d = 34 * k;
    CGRect circle = CCCardRect(card, 274.5, 48.5, 0, 0);
    self.airPlay.frame = CGRectMake(circle.origin.x - d / 2, circle.origin.y - d / 2, d, d);
    self.airPlay.layer.cornerRadius = d / 2;
    if (self.airGlyph) {
        self.airGlyph.transform = CGAffineTransformIdentity;
        self.airGlyph.center = CGPointMake(d / 2, d / 2);
        self.airGlyph.transform = CGAffineTransformMakeScale(d / 36, d / 36);
    }
    else [self.airPlay setImage:CCScaled(CCAirPlayImage(), k) forState:UIControlStateNormal];

    CGFloat knob = round(25 * k);
    static CGFloat thumbSize;
    static UIImage *thumb;
    if (!thumb || thumbSize != knob) {
        thumbSize = knob;
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(knob, knob)];
        thumb = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            [[UIColor whiteColor] setFill];
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, knob, knob)] fill];
        }];
    }
    [self.volume setThumbImage:thumb forState:UIControlStateNormal];
    [self.volume setThumbImage:thumb forState:UIControlStateHighlighted];
    self.volume.frame = CCCardRect(card, 40, 286, 226, 36);

    self.low.image = CCScaled(CCSpeakerImage(false), k);
    self.high.image = CCScaled(CCSpeakerImage(true), k);
    self.low.frame = CCCardRect(card, 5, 289, 40, 30);
    self.high.frame = CCCardRect(card, 264, 289, 40, 30);
}

@end

// ---------------------------------------------------------------- Player

static char CCOverlayKey;
static char CCShiftKey;
static char CCLabelKey;

static void CCSetButton(UIView *button, CGFloat dx, CGFloat scale) {
    if (!button) return;
    CATransform3D t = CATransform3DScale(CATransform3DMakeTranslation(dx, 0, 0), scale, scale, 1.0);
    if (!CATransform3DEqualToTransform(button.layer.sublayerTransform, t)) button.layer.sublayerTransform = t;
    objc_setAssociatedObject(button, &CCShiftKey, fabs(dx) > 0.5 ? @(dx) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void CCHideGlyphs(UIView *view, UIView *keep);
static __weak UIView *CCPlayButton;
static char CCIconKey;
static char CCPauseKey;

static void CCQueryPlaying(void) {
    static void (*query)(dispatch_queue_t, void (^)(unsigned char));
    if (!query) {
        void *remote = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        if (remote) query = (void (*)(dispatch_queue_t, void (^)(unsigned char)))
            dlsym(remote, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    }
    if (!query) return;
    query(dispatch_get_main_queue(), ^(unsigned char playing) {
        if (CACurrentMediaTime() < CCPlayHold) return;
        if (CCPlaying == (playing != 0)) return;
        CCPlaying = playing != 0;
        if (CCPlayButton) CCRefresh(CCPlayButton);
    });
}

// Draws the old icon over a transport button. Returns false for buttons that
// show something else (skip 15 seconds, stop), which keep the system icon.
static bool CCGlyph(UIView *button, NSUInteger position) {
    UIImageView *icon = objc_getAssociatedObject(button, &CCIconKey);
    __block NSString *name = @"";
    CCWalk(button, ^(UIView *view) {
        if (view == icon || view.hidden || view.alpha < 0.01 || ![view isKindOfClass:[UIImageView class]]) return;
        UIImage *image = ((UIImageView *)view).image;
        if (image) name = [image.description lowercaseString];
    });
    if ([name containsString:@"gobackward"] || [name containsString:@"goforward"] || [name containsString:@"stop.fill"]) {
        if (icon) {
            icon.hidden = YES;
            CCWalk(button, ^(UIView *view) { if (view != button) CCMask(view, false); });
        }
        return false;
    }
    UIImage *image;
    if (position == 1) {
        static char observed;
        CCPlayButton = button;
        if (!objc_getAssociatedObject(button, &observed)) {
            objc_setAssociatedObject(button, &observed, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            CCQueryPlaying();
            __weak UIView *weakButton = button;
            [(UIControl *)button addAction:[UIAction actionWithHandler:^(UIAction *action) {
                UIView *tapped = weakButton;
                if (!tapped || tapped != CCPlayButton) return;
                CCPlaying = ![objc_getAssociatedObject(tapped, &CCPauseKey) boolValue];
                CCPlayHold = CACurrentMediaTime() + 1.5;
                CCRefresh(tapped);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    CCQueryPlaying();
                    if (weakButton) CCRefresh(weakButton);
                });
            }] forControlEvents:UIControlEventTouchUpInside];
        }
        bool pause = [name containsString:@"pause"] || (![name containsString:@"play"] && CCPlaying);
        if (CACurrentMediaTime() < CCPlayHold) pause = CCPlaying;
        objc_setAssociatedObject(button, &CCPauseKey, @(pause), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        static UIImage *playImage, *pauseImage;
        if (!playImage) playImage = CCPlayImage();
        if (!pauseImage) pauseImage = CCPauseImage();
        image = pause ? pauseImage : playImage;
    } else {
        static UIImage *back, *forward;
        if (!back) back = CCSkipImage(false);
        if (!forward) forward = CCSkipImage(true);
        image = position == 0 ? back : forward;
    }
    if (!icon) {
        icon = [UIImageView new];
        icon.tintColor = [UIColor whiteColor];
        icon.userInteractionEnabled = NO;
        objc_setAssociatedObject(button, &CCIconKey, icon, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (icon.superview != button) [button addSubview:icon];
    CCHideGlyphs(button, icon);
    icon.hidden = NO;
    if (icon.image != image) icon.image = image;
    UIControl *control = (UIControl *)button;
    icon.alpha = control.enabled && control.userInteractionEnabled ? 1.0 : 0.28;
    icon.bounds = CGRectMake(0, 0, image.size.width, image.size.height);
    icon.center = CGPointMake(CGRectGetMidX(button.bounds), CGRectGetMidY(button.bounds));
    return true;
}

// Moves the drawing rather than the frame: iOS keeps resetting button frames.
static void CCTransport(MRUNowPlayingTransportControlsView *controls, UIView *root, CGFloat leftX, CGFloat rightX,
                        CGFloat centerScale, CGFloat sideScale, CGFloat iconScale) {
    if (!controls) return;
    CGFloat width = root.bounds.size.width;
    NSArray *fractions = @[@(leftX), @0.5, @(rightX)];
    NSArray *buttons = @[[controls leftButton] ?: (id)[NSNull null], [controls centerButton] ?: (id)[NSNull null],
                         [controls rightButton] ?: (id)[NSNull null]];
    for (NSUInteger i = 0; i < 3; i++) {
        UIView *button = buttons[i];
        if ((id)button == [NSNull null] || !button.superview) continue;
        CGFloat column = [root convertPoint:button.center fromView:button.superview].x;
        CGFloat dx = leftX > 0 ? width * [fractions[i] doubleValue] - column : 0;
        CGFloat scale = i == 1 ? centerScale : sideScale;
        // Our icons have their own size; the others keep the system one.
        if (CCGlyph(button, i)) scale = iconScale;
        CCSetButton(button, dx, scale);
    }
}

static UILabel *CCMiniTitle(UIView *root) {
    UILabel *label = objc_getAssociatedObject(root, &CCLabelKey);
    if (!label) {
        label = [UILabel new];
        label.text = CCRussian() ? @"Музыка" : @"Music";
        label.textColor = [UIColor whiteColor];
        label.textAlignment = NSTextAlignmentCenter;
        label.userInteractionEnabled = NO;
        objc_setAssociatedObject(root, &CCLabelKey, label, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (label.superview != root) [root addSubview:label];
    return label;
}

static char CCRouteKey;
static CCUIContentModuleContainerViewController *CCModuleOf(UIView *view);

// Opens the expanded card with the list of outputs showing, as iOS 13 does.
static void CCOpenRoutes(UIView *root) {
    UIViewController *module = (UIViewController *)CCModuleOf(root);
    SEL expand = NSSelectorFromString(@"expandModule");
    if (![module respondsToSelector:expand]) return;
    CCWantRoutes = CACurrentMediaTime();
    ((void (*)(id, SEL))objc_msgSend)(module, expand);
}

// The AirPlay glyph of the small module is the Core Animation package iOS 13 shows there
// (MediaControls.framework, AudioRoutingCorner.ca, brought by OldWallpaper15): 28 x 28 pt,
// white shapes added to the background at 40 %, blue while another output is in use.
@interface CC13RouteButton : UIButton
@end

@implementation CC13RouteButton {
    CALayer *_package;
    id _states;
    NSString *_state;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    NSURL *url = [NSURL fileURLWithPath:@"/var/jb/Library/OldWallpaper15/Control/AudioRoutingCorner.ca"];
    Class packages = NSClassFromString(@"CAPackage"), controllers = NSClassFromString(@"CAStateController");
    SEL open = NSSelectorFromString(@"packageWithContentsOfURL:type:options:error:");
    if ([packages respondsToSelector:open] && [url checkResourceIsReachableAndReturnError:nil]) {
        id package = ((id (*)(Class, SEL, NSURL *, NSString *, NSDictionary *, NSError **))objc_msgSend)
            (packages, open, url, @"com.apple.coreanimation-bundle", nil, NULL);
        CALayer *content = [package valueForKey:@"rootLayer"];
        if (content) {
            _package = [CALayer layer];
            _package.bounds = CGRectMake(0, 0, 28, 28);
            _package.geometryFlipped = [[package valueForKey:@"geometryFlipped"] boolValue];
            content.position = CGPointMake(14, 14);
            [_package addSublayer:content];
            [self.layer addSublayer:_package];
            SEL start = NSSelectorFromString(@"initWithLayer:");
            if ([controllers instancesRespondToSelector:start])
                _states = ((id (*)(id, SEL, CALayer *))objc_msgSend)([controllers alloc], start, content);
        }
    }
    if (!_package) {
        UIImage *icon = CCAirPlayImage();
        [self setImage:CCScaled(icon, 18 / icon.size.width) forState:UIControlStateNormal];
        self.tintColor = [UIColor whiteColor];
        self.imageView.alpha = 0.4;
        self.imageView.layer.compositingFilter = @"plusL";
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _package.position = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(self.bounds, -8, -8), point);
}

- (void)update {
    bool away = false;
    for (AVAudioSessionPortDescription *port in AVAudioSession.sharedInstance.currentRoute.outputs)
        if (![port.portType hasPrefix:@"BuiltIn"] && ![port.portType isEqualToString:AVAudioSessionPortBuiltInSpeaker])
            away = true;
    NSString *state = away ? @"connected" : @"available";
    if (!_states || [state isEqualToString:_state]) return;
    CALayer *content = _package.sublayers.firstObject;
    SEL named = NSSelectorFromString(@"stateWithName:"), change = NSSelectorFromString(@"setState:ofLayer:transitionSpeed:");
    if (![content respondsToSelector:named] || ![_states respondsToSelector:change]) return;
    id value = ((id (*)(id, SEL, NSString *))objc_msgSend)(content, named, state);
    if (!value) return;
    ((void (*)(id, SEL, id, CALayer *, float))objc_msgSend)(_states, change, value, content, 1.0f);
    _state = state;
}
@end

// Placed as MRPlatterViewController of iOS 13 places it: 6 pt from the top right corner.
static void CCMiniRoute(UIView *root) {
    CC13RouteButton *button = objc_getAssociatedObject(root, &CCRouteKey);
    if (!button) {
        button = [[CC13RouteButton alloc] initWithFrame:CGRectMake(0, 0, 28, 28)];
        __weak UIView *weakRoot = root;
        [button addAction:[UIAction actionWithHandler:^(UIAction *action) {
            UIView *strongRoot = weakRoot;
            if (strongRoot) CCOpenRoutes(strongRoot);
        }] forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(root, &CCRouteKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (button.superview != root) [root addSubview:button];
    else if (root.subviews.lastObject != button) [root bringSubviewToFront:button];
    button.hidden = NO;
    bool reversed = root.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    CGFloat x = reversed ? 6 : root.bounds.size.width - 34;
    CCPlace(button, CGRectMake(x, 6, 28, 28), root);
    [button update];
}

// The iOS 17 button left of the transport controls (the favourite star).
static void CCHideLeading(MRUNowPlayingTransportControlsView *controls) {
    if ([controls respondsToSelector:@selector(leadingButton)]) CCMask([controls leadingButton], true);
}

static void CCCompact(MRUNowPlayingView *player, UIView *root) {
    CGSize s = root.bounds.size;
    CC12Overlay *overlay = objc_getAssociatedObject(player, &CCOverlayKey);
    [overlay setPicking:false animated:false];
    overlay.hidden = YES;
    MRUNowPlayingHeaderView *header = [player headerView];
    CCMask([header routingButton], true);
    CCMask([[player transportControlsView] routingButton], true);
    CCHideLeading([player transportControlsView]);
    CCMask([player artworkView], true);
    CCMask([player timeControlsView], true);
    CCMiniRoute(root);
    CCMask([player volumeControlsView], true);

    bool idle = CCIsIdle(player);
    UILabel *title = CCMiniTitle(root);
    title.hidden = !idle;
    title.font = [UIFont systemFontOfSize:s.width * 0.105 weight:UIFontWeightSemibold];
    CCPlace(title, CGRectMake(8, s.height * 0.275 - s.height * 0.07, s.width - 16, s.height * 0.14), root);
    UIView *labels = [header labelView];
    CCMask(labels, idle);
    if (labels && !idle) CCSetCenterY(labels, root, s.height * 0.275);

    MRUNowPlayingTransportControlsView *transport = [player transportControlsView];
    CCSetCenterY(transport, root, s.height * 0.72);
    // The card hides the buttons while it lists outputs; closing it from the list must bring them back.
    CCMask(transport, false);
    // Sizes from the iOS 12 compact module: the play triangle is 24 x 27 pt.
    CCTransport(transport, root, 0.17, 0.83, 1.0, 1.0, 0.79);
}

static void CCRound(UIView *artwork, CGFloat radius) {
    if (!artwork) return;
    NSMutableArray *views = [NSMutableArray arrayWithObject:artwork];
    for (NSString *name in @[@"_artworkImageView", @"_placeholderBackground"]) {
        id view = CCIvar(artwork, name.UTF8String);
        if ([view isKindOfClass:[UIView class]]) [views addObject:view];
    }
    for (UIView *view in views) {
        if (view.layer.cornerRadius == radius) continue;
        view.layer.cornerRadius = radius;
        view.layer.cornerCurve = kCACornerCurveContinuous;
        if (view != artwork) view.layer.masksToBounds = YES;
    }
}

// iOS 17 opens the card about 319 x 302, which squeezes the layout. Whatever views
// draw it, resize every one that covers the same area to the iOS 12 card.
static void CCFitCard(UIView *player) {
    UIWindow *window = player.window;
    CGRect card = [player convertRect:player.bounds toView:window];
    CGFloat w = card.size.width, h = card.size.height;
    if (w < 290 || w > 340 || h < 250 || h > 345) return;
    if (fabs(w - CCCardWidth) < 1 && fabs(h - CCCardHeight) < 1) return;
    NSMutableArray *views = [NSMutableArray array];
    NSMutableArray *sizes = [NSMutableArray array];
    CCWalk(window, ^(UIView *view) {
        if (view == window) return;
        CGRect r = [view convertRect:view.bounds toView:window];
        if (fabs(CGRectGetMinX(r) - CGRectGetMinX(card)) > 8 || fabs(CGRectGetMaxX(r) - CGRectGetMaxX(card)) > 8 ||
            fabs(CGRectGetMinY(r) - CGRectGetMinY(card)) > 8 || fabs(CGRectGetMaxY(r) - CGRectGetMaxY(card)) > 8) return;
        [views addObject:view];
        [sizes addObject:[NSValue valueWithCGSize:CGSizeMake(view.bounds.size.width * CCCardWidth / w,
                                                             view.bounds.size.height * CCCardHeight / h)]];
    });
    CGPoint middle = CGPointMake(CGRectGetMidX(card), CGRectGetMidY(card));
    // Parents come first, so autoresized children are corrected afterwards.
    for (NSUInteger i = 0; i < views.count; i++) {
        UIView *view = views[i];
        CGRect b = view.bounds;
        b.size = [sizes[i] CGSizeValue];
        view.bounds = b;
        view.center = [view.superview convertPoint:middle fromView:window];
    }
}

static void CCExpanded(MRUNowPlayingView *player, UIView *root) {
    CCFitCard(player);
    CGFloat w = player.bounds.size.width, h = player.bounds.size.height;
    UILabel *mini = objc_getAssociatedObject(root, &CCLabelKey);
    mini.hidden = YES;

    CC12Overlay *overlay = objc_getAssociatedObject(player, &CCOverlayKey);
    if (!overlay) {
        overlay = [[CC12Overlay alloc] initWithFrame:player.bounds];
        overlay.player = player;
        objc_setAssociatedObject(player, &CCOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (overlay.superview != player) [player addSubview:overlay];
    else if (player.subviews.lastObject != overlay) [player bringSubviewToFront:overlay];
    overlay.hidden = NO;
    if (!CGRectEqualToRect(overlay.frame, player.bounds)) overlay.frame = player.bounds;

    bool idle = CCIsIdle(player);
    overlay.routeLabel.hidden = !idle;
    overlay.titleLabel.hidden = !idle;

    CGSize card = CGSizeMake(w, h);
    overlay.tile.hidden = !idle;
    UIView *artwork = [player artworkView];
    CCMask(artwork, idle);
    CCPlace(artwork, CCCardRect(card, CCCover.origin.x, CCCover.origin.y, CCCover.size.width, CCCover.size.height), player);
    CCRound(artwork, 4);

    MRUNowPlayingHeaderView *header = [player headerView];
    CCMask([header routingButton], true);
    CCMask([[player transportControlsView] routingButton], true);
    CCHideLeading([player transportControlsView]);
    if ([root respondsToSelector:@selector(routingButton)]) CCMask([(MRUControlCenterView *)root routingButton], true);
    UIView *labels = [header labelView];
    CCMask(labels, idle);
    CGRect text = CCCardRect(card, 87.5, 22, 155, 54);
    CCPlace(header, text, player);
    CCPlace(labels, text, player);

    MRUNowPlayingTimeControlsView *time = [player timeControlsView];
    bool noTime = !time || time.hidden || time.alpha < 0.01 || time.bounds.size.height < 1;
    // Our iOS 12 scrubber replaces the system one once the track length is known.
    bool own = !idle && overlay.duration > 0;
    CCMask(time, idle || own);
    overlay.seek.hidden = overlay.elapsedLabel.hidden = overlay.remainingLabel.hidden = !own;
    overlay.progressLine.hidden = own || !(idle || noTime);
    if (time && !idle && !own) {
        CCPlace(time, CCCardRect(card, 25, 111, 267, 44), player);
        [time layoutIfNeeded];
        UIView *slider = [time slider];
        if (slider.superview) {
            CGFloat y = [player convertPoint:slider.center fromView:slider.superview].y;
            CGFloat now = [player convertPoint:time.center fromView:time.superview].y;
            CCSetCenterY(time, player, now + CCCardRect(card, 0, 122.5, 0, 0).origin.y - y);
        }
    }

    MRUNowPlayingTransportControlsView *transport = [player transportControlsView];
    CCMask(transport, false);
    CCPlace(transport, CCCardRect(card, 0, 187, CCCardWidth, 54), player);
    [transport layoutIfNeeded];
    CCTransport(transport, player, 0.197, 0.804, 1.07, 0.94, 1.0);

    MRUNowPlayingVolumeControlsView *volume = [player volumeControlsView];
    CCMask(volume, true);
    UISlider *real = [volume slider];
    if (real && !overlay.volume.tracking) overlay.volume.value = real.value;

    if (CCWantRoutes > 0 && CACurrentMediaTime() - CCWantRoutes < 2) {
        CCWantRoutes = 0;
        [overlay setPicking:true animated:false];
    }
    if (overlay.picking) {
        CCMask(time, true);
        CCMask(transport, true);
        overlay.seek.hidden = overlay.elapsedLabel.hidden = overlay.remainingLabel.hidden = YES;
        overlay.progressLine.hidden = YES;
    }
}

// iOS 12 has no "add to favourites" star: hides whatever button draws one.
static void CCHideStar(UIImageView *view) {
    UIImage *image = view.image;
    if (!image || ![[image.description lowercaseString] containsString:@": star"]) return;
    UIView *target = view;
    for (UIView *v = view; v; v = v.superview) {
        if ([v isKindOfClass:[UIControl class]]) {
            target = v;
            break;
        }
    }
    CCMask(target, true);
}

static void CCApply(UIView *root) {
    // Laying out a moved view calls back into this function.
    static bool applying;
    if (applying || !root || !root.window) return;
    applying = true;
    CGSize s = root.bounds.size;
    bool compact = s.width > 100 && s.width < 210 && fabs(s.width - s.height) < 30;
    bool expanded = s.width >= 250 && s.height >= 250;
    Class playing = NSClassFromString(@"MRUNowPlayingView");
    UIView *route = objc_getAssociatedObject(root, &CCRouteKey);
    if (!compact) route.hidden = YES;
    __block bool found = false;
    CCWalk(root, ^(UIView *view) {
        if ([view isKindOfClass:playing] && view.bounds.size.width > 0) {
            if (compact) CCCompact((MRUNowPlayingView *)view, root);
            else if (expanded && view.bounds.size.height >= 250) CCExpanded((MRUNowPlayingView *)view, root);
            else {
                CC12Overlay *overlay = objc_getAssociatedObject(view, &CCOverlayKey);
                overlay.hidden = YES;
            }
            found = true;
        } else if ([view isKindOfClass:NSClassFromString(@"MRUControlCenterRouteButton")]) {
            CCMask(view, compact || expanded);
        } else if ([view isKindOfClass:[UIImageView class]]) {
            CCHideStar((UIImageView *)view);
        }
    });
    if (found && compact) CCDump(root, @"compact");
    if (found && expanded) CCDump(root, @"expanded");
    applying = false;
}

static void CCRefresh(UIView *view) {
    static char pendingKey;
    UIView *root = CCAncestor(view, @"MRUControlCenterView");
    if (!root) return;
    CCApply(root);
    if (objc_getAssociatedObject(root, &pendingKey)) return;
    objc_setAssociatedObject(root, &pendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakRoot = root;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *strongRoot = weakRoot;
        if (!strongRoot) return;
        CCApply(strongRoot);
        objc_setAssociatedObject(strongRoot, &pendingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    });
}

// The same press as on the lock screen player of OldWallpaper13, after
// -[MediaControlsTransportButton setHighlighted:] of iOS 13.4.1: the glyph shrinks to 0.8 in 0.2 s
// and comes back in 0.47 s, both with "allow user interaction"; it darkens under the finger.
static NSArray<UIView *> *CCGlyphs(UIView *button) {
    NSMutableArray *glyphs = [NSMutableArray array];
    UIView *own = objc_getAssociatedObject(button, &CCIconKey);
    if (own && !own.hidden) [glyphs addObject:own];
    else {
        if (((UIButton *)button).imageView) [glyphs addObject:((UIButton *)button).imageView];
        id package = CCIvar(button, "_packageView");
        if ([package isKindOfClass:[UIView class]]) [glyphs addObject:package];
    }
    return glyphs;
}

static void CCPress(UIView *button, bool down) {
    NSArray<UIView *> *glyphs = CCGlyphs(button);
    button.alpha = down ? 0.5 : 1.0;
    [UIView animateWithDuration:down ? 0.2 : 0.47 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        for (UIView *glyph in glyphs) glyph.transform = down ? CGAffineTransformMakeScale(0.8, 0.8) : CGAffineTransformIdentity;
    } completion:nil];
}

// With nothing to play, a tap on the iOS 17 transport buttons leads to a screen that cannot be
// seen under the old card and takes every touch. This control takes the tap instead: Play is sent
// straight to the media server, as the remote of iOS 13 does, the skip buttons do nothing.
@interface CC13IdleButton : UIControl
@property (nonatomic, weak) UIView *target;
@property (nonatomic) bool plays;
@end

@implementation CC13IdleButton
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    [self addTarget:self action:@selector(down) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [self addTarget:self action:@selector(up) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside |
        UIControlEventTouchDragExit | UIControlEventTouchCancel];
    [self addTarget:self action:@selector(fire) forControlEvents:UIControlEventTouchUpInside];
    return self;
}
// Never found by the ordinary search: the transport view hands it out itself.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event { return nil; }
- (void)down { if (self.plays && self.target) CCPress(self.target, true); }
- (void)up { if (self.plays && self.target) CCPress(self.target, false); }
- (void)fire {
    if (!self.plays) return;
    static unsigned char (*send)(int, CFDictionaryRef);
    if (!send) {
        void *remote = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        if (remote) send = (unsigned char (*)(int, CFDictionaryRef))dlsym(remote, "MRMediaRemoteSendCommand");
    }
    if (send) send(0, NULL);   // kMRPlay
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        CCQueryPlaying();
    });
}
@end

static char CCIdleKey;

%group CC13Player
%hook MRUControlCenterViewController
// The iOS 12 card is much shorter than the iOS 17 one.
- (double)preferredExpandedContentHeight {
    return CCCardHeight;
}
- (double)preferredExpandedContentWidth {
    return CCCardWidth;
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    CCRefresh(self.view);
}
- (void)didTransitionToExpandedContentMode:(bool)expanded {
    %orig;
    if (!expanded) {
        CCWalk(self.view, ^(UIView *view) {
            if ([view isKindOfClass:[CC12Overlay class]]) [(CC12Overlay *)view setPicking:false animated:false];
        });
    }
    CCRefresh(self.view);
}
%end

%hook MRUControlCenterView
- (void)layoutSubviews {
    %orig;
    CCRefresh(self);
}
%end

%hook MRUNowPlayingView
- (void)layoutSubviews {
    %orig;
    CCRefresh(self);
}
%end

%hook MRUNowPlayingHeaderView
- (void)layoutSubviews {
    %orig;
    CCRefresh(self);
}
%end

%hook MRUNowPlayingLabelView
- (void)updateVisibility {
    %orig;
    CCRefresh((UIView *)self);
}
%end

%hook MRUNowPlayingVolumeControlsView
- (void)updateVolumeAnimated:(bool)animated {
    %orig;
    CCRefresh(self);
}
%end

%hook MRUNowPlayingTransportControlsView
- (void)layoutSubviews {
    %orig;
    CCRefresh(self);
}
// Moved buttons must be tappable where they are drawn.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.userInteractionEnabled && !self.hidden && CCAncestor(self, @"MRUControlCenterView") && CCIsIdle(self)) {
        NSArray *buttons = @[[self leftButton] ?: self, [self centerButton] ?: self, [self rightButton] ?: self];
        for (NSUInteger i = 0; i < 3; i++) {
            UIView *button = buttons[i];
            if (button == self || button.hidden || button.superview == nil) continue;
            NSNumber *dx = objc_getAssociatedObject(button, &CCShiftKey);
            CGRect area = [self convertRect:button.frame fromView:button.superview];
            area = CGRectOffset(area, dx.doubleValue, 0);
            if (!CGRectContainsPoint(area, point)) continue;
            // One control per button, so a second finger cannot take over a tap in progress.
            NSMutableDictionary *idle = objc_getAssociatedObject(self, &CCIdleKey);
            if (!idle) {
                idle = [NSMutableDictionary dictionary];
                objc_setAssociatedObject(self, &CCIdleKey, idle, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            CC13IdleButton *cover = idle[@(i)];
            if (!cover) {
                cover = [[CC13IdleButton alloc] initWithFrame:area];
                idle[@(i)] = cover;
            }
            cover.frame = area;
            cover.target = button;
            cover.plays = i == 1;
            if (cover.superview != self) [self addSubview:cover];
            return cover;
        }
    }
    if (self.userInteractionEnabled && !self.hidden) {
        for (UIView *button in @[[self leftButton] ?: self, [self centerButton] ?: self, [self rightButton] ?: self]) {
            NSNumber *dx = objc_getAssociatedObject(button, &CCShiftKey);
            if (dx && !button.hidden && button.userInteractionEnabled &&
                CGRectContainsPoint(CGRectOffset(button.frame, dx.doubleValue, 0), point)) return button;
        }
    }
    return %orig;
}
%end

%hook MRUTransportButton
- (void)layoutSubviews {
    // A glyph placed through its frame while shrunk would swell to 1.25, so the shrink is
    // lifted for the time of the layout.
    NSMutableArray<UIView *> *shrunk = [NSMutableArray array];
    NSMutableArray<NSValue *> *kept = [NSMutableArray array];
    if (CCAncestor(self, @"MRUControlCenterView")) {
        for (UIView *glyph in CCGlyphs(self)) {
            if (CGAffineTransformIsIdentity(glyph.transform)) continue;
            [shrunk addObject:glyph];
            [kept addObject:[NSValue valueWithCGAffineTransform:glyph.transform]];
            [UIView performWithoutAnimation:^{ glyph.transform = CGAffineTransformIdentity; }];
        }
    }
    %orig;
    [UIView performWithoutAnimation:^{
        for (NSUInteger i = 0; i < shrunk.count; i++) shrunk[i].transform = kept[i].CGAffineTransformValue;
    }];
    if (CCAncestor(self, @"MRUControlCenterView")) CCMask([self backgroundView], true);
    CCRefresh(self);
    if (self == CCPlayButton) CCQueryPlaying();
}
- (void)setShowHighlightCircle:(bool)show {
    %orig(CCAncestor(self, @"MRUControlCenterView") ? false : show);
}
// The iOS 17 reaction to a finger (a circle, a smaller button) is not run in Control Center.
- (void)updateHighlighted {
    if (!CCAncestor(self, @"MRUControlCenterView")) %orig;
}
- (void)setHighlighted:(BOOL)highlighted {
    BOOL was = self.highlighted;
    %orig;
    if (was != highlighted && CCAncestor(self, @"MRUControlCenterView")) CCPress(self, highlighted);
}
%end

%hook MRUControlCenterRouteButton
- (void)layoutSubviews {
    %orig;
    CCRefresh(self);
}
%end
%end

// ---------------------------------------------------------------- Focus <-> Screen Mirroring

static NSString *const CCFocusID = @"com.apple.FocusUIModule";
static NSString *const CCMirrorID = @"com.apple.mediaremote.controlcenter.airplaymirroring";

static bool CCIsModule(id controller, NSString *identifier, UIView *view) {
    NSDictionary *containers = CCIvar(controller, "_moduleContainerViewByIdentifier");
    NSDictionary *controllers = CCIvar(controller, "_moduleViewControllerByIdentifier");
    if (containers[identifier] == view) return true;
    UIViewController *module = controllers[identifier];
    return module.isViewLoaded && module.view == view;
}

static UIView *CCModuleView(id controller, NSString *identifier) {
    NSDictionary *containers = CCIvar(controller, "_moduleContainerViewByIdentifier");
    id view = containers[identifier];
    if ([view isKindOfClass:[UIView class]]) return view;
    NSDictionary *controllers = CCIvar(controller, "_moduleViewControllerByIdentifier");
    UIViewController *module = controllers[identifier];
    return module.isViewLoaded ? module.view : nil;
}

static void CCDismissMenu(void);

%group CC13Grid
%hook CCUIModuleCollectionViewController
- (CCRect)layoutView:(id)layoutView layoutRectForSubview:(UIView *)subview {
    UIView *focus = CCModuleView(self, CCFocusID);
    UIView *mirror = CCModuleView(self, CCMirrorID);
    if (focus && mirror) {
        if (CCIsModule(self, CCFocusID, subview)) return %orig(layoutView, mirror);
        if (CCIsModule(self, CCMirrorID, subview)) return %orig(layoutView, focus);
    }
    return %orig;
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    CCDismissMenu();
}
- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    CCDismissMenu();
}
%end
%end

// ---------------------------------------------------------------- Focus and Screen Mirroring tiles

static CCUIContentModuleContainerViewController *CCModuleOf(UIView *view) {
    Class cls = NSClassFromString(@"CCUIContentModuleContainerViewController");
    for (UIResponder *r = view; r; r = r.nextResponder) {
        if ([r isKindOfClass:cls]) return (CCUIContentModuleContainerViewController *)r;
    }
    return nil;
}

static void CCModuleRefresh(CCUIContentModuleContainerViewController *module);

// The crescent measured from an iOS 12 screenshot: a disc with a second disc cut
// out of it. On a toggle the cut slides over the disc until nothing is left, then
// slides back while the moon takes its new colour.
@interface CC12Moon : UIView
@property (nonatomic, strong) CAShapeLayer *disc;
@property (nonatomic, strong) CAShapeLayer *cut;
- (void)setColour:(UIColor *)colour animated:(bool)animated;
@end

@implementation CC12Moon

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    _disc = [CAShapeLayer layer];
    _disc.fillColor = [UIColor whiteColor].CGColor;
    _cut = [CAShapeLayer layer];
    _cut.fillRule = kCAFillRuleEvenOdd;
    _disc.mask = _cut;
    [self.layer addSublayer:_disc];
    return self;
}

// Everything outside a circle; both ends of the animation share this structure.
- (UIBezierPath *)pathCuttingX:(CGFloat)dx y:(CGFloat)dy radius:(CGFloat)r {
    CGFloat R = self.bounds.size.width / 2;
    UIBezierPath *path = [UIBezierPath bezierPathWithRect:CGRectInset(self.bounds, -R * 3, -R * 3)];
    [path appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(R + dx * R - r * R, R + dy * R - r * R,
                                                                       2 * r * R, 2 * r * R)]];
    return path;
}

- (UIBezierPath *)crescent {
    return [self pathCuttingX:0.46 y:-0.455 radius:0.92];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.disc.frame = self.bounds;
    self.cut.frame = self.bounds;
    self.disc.path = [UIBezierPath bezierPathWithOvalInRect:self.bounds].CGPath;
    self.cut.path = [self crescent].CGPath;
    [CATransaction commit];
}

- (void)setColour:(UIColor *)colour animated:(bool)animated {
    CGColorRef old = self.disc.fillColor;
    if (animated) {
        // How far the cut has covered the disc, every 1/30 s, matched to the visible
        // area of the moon in a screen recording of iOS 12.
        static const CGFloat covered[] = {0, 0.12, 0.32, 0.49, 0.62, 0.72, 0.81, 0.92, 1, 0.71, 0.56, 0.40,
                                          0.28, 0.20, 0.135, 0.09, 0.063, 0.045, 0.032, 0.021, 0.012, 0.005, 0};
        const int count = (int)(sizeof(covered) / sizeof(covered[0]));
        CFTimeInterval duration = (count - 1) / 30.0;

        CAKeyframeAnimation *fill = [CAKeyframeAnimation animationWithKeyPath:@"fillColor"];
        fill.values = @[(__bridge id)old, (__bridge id)colour.CGColor];
        // The colour changes while nothing of the moon is left.
        fill.keyTimes = @[@0.0, @(8.0 / (count - 1)), @1.0];
        fill.calculationMode = kCAAnimationDiscrete;
        fill.duration = duration;
        [self.disc addAnimation:fill forKey:@"colour"];

        NSMutableArray *paths = [NSMutableArray array];
        for (int i = 0; i < count; i++) {
            CGFloat c = covered[i];
            [paths addObject:(__bridge id)[self pathCuttingX:0.46 * (1 - c) y:-0.455 * (1 - c)
                                                      radius:0.92 + 0.18 * c].CGPath];
        }
        CAKeyframeAnimation *wipe = [CAKeyframeAnimation animationWithKeyPath:@"path"];
        wipe.values = paths;
        wipe.duration = duration;
        [self.cut addAnimation:wipe forKey:@"wipe"];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.disc.fillColor = colour.CGColor;
    [CATransaction commit];
}

@end

// ---------------------------------------------------------------- iOS 13 Do Not Disturb menu
// Metrics of CCUIMenuModuleViewController in iOS 13.4.1: a 97 pt header (58 pt for the
// glyph, 18 + 21 around the title), 52 pt rows and a 52 pt footer, Body text.

@interface DNDModeAssertionLifetime : NSObject
+ (id)lifetimeForUserRequest;
+ (id)lifetimeWithDateInterval:(NSDateInterval *)interval;
+ (id)lifetimeWithCurrentLocation;
@end
@interface DNDModeAssertionDetails : NSObject
+ (id)userRequestedAssertionDetailsWithIdentifier:(NSString *)identifier modeIdentifier:(NSString *)mode lifetime:(id)lifetime;
@end
@interface DNDModeAssertionService : NSObject
+ (id)serviceForClientIdentifier:(NSString *)identifier;
- (id)takeModeAssertionWithDetails:(id)details error:(NSError **)error;
- (BOOL)invalidateAllActiveModeAssertionsWithError:(NSError **)error;
- (id)activeModeAssertionWithError:(NSError **)error;
@end

static const CGFloat CCMenuHeader = 97.0;
static const CGFloat CCMenuRow = 52.0;
static const CGFloat CCMenuInset = 45.0;

// What was picked here, so the row keeps its checkmark while Do Not Disturb stays on.
static NSInteger CCDNDChoice = -1;

static id CCDNDService(void) {
    static id service;
    if (!service) {
        Class cls = NSClassFromString(@"DNDModeAssertionService");
        service = [cls serviceForClientIdentifier:@"com.apple.donotdisturb.control-center.module"];
    }
    return service;
}

// Returns false when the system refused, so the menu can stay as it was.
static bool CCDNDTake(id lifetime) {
    Class cls = NSClassFromString(@"DNDModeAssertionDetails");
    if (!lifetime || !cls) return false;
    id details = [cls userRequestedAssertionDetailsWithIdentifier:@"com.apple.control-center.manual-toggle"
                                                   modeIdentifier:@"com.apple.donotdisturb.mode.default"
                                                         lifetime:lifetime];
    NSError *error = nil;
    id assertion = [CCDNDService() takeModeAssertionWithDetails:details error:&error];
    if (!assertion) NSLog(@"[CC13] Do Not Disturb: %@", error);
    return assertion != nil;
}

static bool CCDNDOn(void) {
    NSError *error = nil;
    return [CCDNDService() activeModeAssertionWithError:&error] != nil;
}

static bool CCDNDSwitch(bool on) {
    if (!CCDNDService()) return false;
    if (on) return CCDNDTake([NSClassFromString(@"DNDModeAssertionLifetime") lifetimeForUserRequest]);
    NSError *error = nil;
    CCDNDChoice = -1;
    return [CCDNDService() invalidateAllActiveModeAssertionsWithError:&error] && !error;
}

static NSDate *CCNextHour(NSInteger hour) {
    NSDateComponents *match = [NSDateComponents new];
    match.hour = hour;
    match.minute = 0;
    return [[NSCalendar currentCalendar] nextDateAfterDate:[NSDate date] matchingComponents:match
                                                   options:NSCalendarMatchNextTime];
}

// The background of the iOS 13.4.1 menu is the dark material of the Control Center
// buttons (CCUIControlCenterMaterialView _darkMaterialView), not a general blur.
static UIView *CCDarkMaterial(void) {
    Class maker = NSClassFromString(@"CCUIControlCenterMaterialView");
    for (NSString *name in @[@"_darkMaterialView", @"controlCenterDarkMaterial"]) {
        SEL get = NSSelectorFromString(name);
        if (![maker respondsToSelector:get]) continue;
        id view = ((id (*)(id, SEL))objc_msgSend)(maker, get);
        if ([view isKindOfClass:[UIView class]]) return view;
    }
    UIView *plain = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark]];
    plain.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    return plain;
}

@interface CC13MenuRow : UIControl
@property (nonatomic, strong) UILabel *label;
@property (nonatomic, strong) UIImageView *check;
@property (nonatomic, strong) UIView *line;
@property (nonatomic) bool centred;
@end

@implementation CC13MenuRow
- (instancetype)initWithTitle:(NSString *)title centred:(bool)centred {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _centred = centred;
    _label = [UILabel new];
    _label.text = title;
    _label.font = [UIFont systemFontOfSize:17];
    _label.textColor = [UIColor whiteColor];
    _label.textAlignment = centred ? NSTextAlignmentCenter : NSTextAlignmentNatural;
    _label.adjustsFontSizeToFitWidth = YES;
    _label.minimumScaleFactor = 0.8;
    UIImageSymbolConfiguration *size = [UIImageSymbolConfiguration configurationWithPointSize:15
                                                                                      weight:UIImageSymbolWeightSemibold];
    _check = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark" withConfiguration:size]];
    _check.tintColor = [UIColor whiteColor];
    _check.contentMode = UIViewContentModeCenter;
    _check.hidden = YES;
    _line = [UIView new];
    _line.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.28];
    _line.userInteractionEnabled = NO;
    for (UIView *view in @[_label, _check, _line]) [self addSubview:view];
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height, px = 1.0 / [UIScreen mainScreen].scale;
    CGFloat x = self.centred ? 16 : CCMenuInset;
    self.label.frame = CGRectMake(x, 0, w - x - (self.centred ? 16 : CCMenuInset), h);
    self.check.frame = CGRectMake(0, 0, CCMenuInset, h);
    self.line.frame = CGRectMake(CCMenuInset, h - px, w - CCMenuInset, px);
}
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.backgroundColor = highlighted ? [UIColor colorWithWhite:1.0 alpha:0.18] : [UIColor clearColor];
}
@end

@interface CC13Menu : UIView
@property (nonatomic, weak) UIView *source;
@property (nonatomic, weak) UIView *modules;
@property (nonatomic, weak) UIView *header;
@property (nonatomic, weak) FCUIActivityControl *activity;
@property (nonatomic, strong) UIView *card;
@property (nonatomic, strong) CC12Moon *moon;
+ (void)showFrom:(UIView *)source activity:(FCUIActivityControl *)activity;
+ (void)dismissAnimated:(bool)animated;
@end

static __weak CC13Menu *CCMenuShown;

@implementation CC13Menu

+ (void)showFrom:(UIView *)source activity:(FCUIActivityControl *)activity {
    // The finger that opened the menu is still down. Left to themselves, the recognisers above
    // the tile would take its early lift for a tap beside the modules and close Control Center;
    // the system's own list cancels them, so they are cancelled here too.
    __weak UIView *pressed = source;
    dispatch_async(dispatch_get_main_queue(), ^{
        for (UIView *view = pressed; view; view = view.superview) {
            for (UIGestureRecognizer *recognizer in [view.gestureRecognizers copy]) {
                if (!recognizer.enabled) continue;
                // The system's own press is left alone: it is ended the system's way by the caller.
                NSString *owner = NSStringFromClass([recognizer.delegate class]);
                NSString *kind = NSStringFromClass([recognizer class]);
                if ([owner containsString:@"Click"] || [kind containsString:@"Click"]) continue;
                recognizer.enabled = NO;
                recognizer.enabled = YES;
            }
        }
    });
    UIWindow *window = source.window;
    if (!window || CCMenuShown) return;
    UIView *host = window.rootViewController.view ?: window;
    CC13Menu *menu = [[CC13Menu alloc] initWithFrame:host.bounds];
    menu.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    menu.source = source;
    menu.activity = activity;
    Class collection = NSClassFromString(@"CCUIModuleCollectionViewController");
    for (UIResponder *r = source; r; r = r.nextResponder) {
        if ([r isKindOfClass:collection]) menu.modules = ((UIViewController *)r).view;
        // The status bar and the chevron leave with the modules, as when a module is expanded.
        SEL pocket = NSSelectorFromString(@"overlayHeaderView");
        if ([r respondsToSelector:pocket]) menu.header = ((UIView *(*)(id, SEL))objc_msgSend)(r, pocket);
    }
    [menu build];
    [host addSubview:menu];
    CCMenuShown = menu;
    [menu present];
}

+ (void)dismissAnimated:(bool)animated {
    [CCMenuShown dismiss:animated];
}

- (void)build {
    bool ru = CCRussian();
    NSError *error = nil;
    bool on = self.activity.selected || [CCDNDService() activeModeAssertionWithError:&error] != nil;
    if (!on) CCDNDChoice = -1;

    NSInteger hour = [[NSCalendar currentCalendar] component:NSCalendarUnitHour fromDate:[NSDate date]];
    NSString *later = hour >= 5 && hour < 18 ? (ru ? @"До вечера" : @"Until this evening")
                                             : (ru ? @"До завтрашнего утра" : @"Until tomorrow morning");
    NSMutableArray *titles = [NSMutableArray arrayWithObjects:ru ? @"На 1 час" : @"For 1 hour", later, nil];
    Class location = NSClassFromString(@"CLLocationManager");
    if ([location respondsToSelector:@selector(locationServicesEnabled)] &&
        ((BOOL (*)(id, SEL))objc_msgSend)(location, @selector(locationServicesEnabled))) {
        [titles addObject:ru ? @"Пока я не уйду отсюда" : @"Until I leave this location"];
    }

    CGFloat width = MIN(CCCardWidth, self.bounds.size.width - 32);
    CGFloat height = CCMenuHeader + CCMenuRow * (titles.count + 1);
    CGFloat px = 1.0 / [UIScreen mainScreen].scale;
    _card = [UIView new];
    _card.bounds = CGRectMake(0, 0, width, height);
    _card.center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    _card.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                             UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    _card.layer.cornerRadius = 28;
    _card.layer.cornerCurve = kCACornerCurveContinuous;
    _card.clipsToBounds = YES;
    [self addSubview:_card];
    UIView *platter = CCDarkMaterial();
    platter.frame = _card.bounds;
    platter.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    platter.userInteractionEnabled = NO;
    [_card addSubview:platter];
    UIView *content = _card;

    UIControl *header = [[UIControl alloc] initWithFrame:CGRectMake(0, 0, width, CCMenuHeader)];
    [header addTarget:self action:@selector(headerTapped) forControlEvents:UIControlEventTouchUpInside];
    [content addSubview:header];
    _moon = [[CC12Moon alloc] initWithFrame:CGRectMake(round(width / 2 - 12.5), 22, 25, 25)];
    [header addSubview:_moon];
    // Inside the menu the moon stays white and still, whatever the state.
    [_moon setColour:[UIColor whiteColor] animated:false];
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(16, 60, width - 32, 22)];
    title.text = ru ? @"Не беспокоить" : @"Do Not Disturb";
    title.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    title.textColor = [UIColor whiteColor];
    title.textAlignment = NSTextAlignmentCenter;
    [header addSubview:title];

    UIView *darker = [[UIView alloc] initWithFrame:CGRectMake(0, CCMenuHeader, width, CCMenuRow * titles.count)];
    darker.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.12];
    darker.userInteractionEnabled = NO;
    [content addSubview:darker];

    for (NSUInteger i = 0; i < titles.count; i++) {
        CC13MenuRow *row = [[CC13MenuRow alloc] initWithTitle:titles[i] centred:false];
        row.frame = CGRectMake(0, CCMenuHeader + CCMenuRow * i, width, CCMenuRow);
        row.tag = i;
        row.line.hidden = i + 1 == titles.count;
        row.check.hidden = CCDNDChoice != (NSInteger)i;
        [row addTarget:self action:@selector(rowTapped:) forControlEvents:UIControlEventTouchUpInside];
        [content addSubview:row];
    }
    CC13MenuRow *footer = [[CC13MenuRow alloc] initWithTitle:ru ? @"Расписание" : @"Schedule" centred:true];
    footer.frame = CGRectMake(0, height - CCMenuRow, width, CCMenuRow);
    footer.line.hidden = YES;
    [footer addTarget:self action:@selector(scheduleTapped) forControlEvents:UIControlEventTouchUpInside];
    [content addSubview:footer];

    for (NSNumber *y in @[@(CCMenuHeader - px), @(height - CCMenuRow)]) {
        UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, y.doubleValue, width, px)];
        line.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.28];
        line.userInteractionEnabled = NO;
        [content addSubview:line];
    }
}

// The transform that puts the card over the button it grows out of.
- (CGAffineTransform)collapsed {
    UIView *source = self.source;
    if (!source.window) return CGAffineTransformMakeScale(0.2, 0.2);
    CGRect from = [source convertRect:source.bounds toView:self];
    CGSize card = self.card.bounds.size;
    CGAffineTransform move = CGAffineTransformMakeTranslation(CGRectGetMidX(from) - self.card.center.x,
                                                              CGRectGetMidY(from) - self.card.center.y);
    return CGAffineTransformScale(move, from.size.width / card.width, from.size.height / card.height);
}

- (void)present {
    self.card.transform = [self collapsed];
    self.card.alpha = 0;
    [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.8 initialSpringVelocity:0
                        options:UIViewAnimationOptionAllowUserInteraction animations:^{
        self.card.transform = CGAffineTransformIdentity;
        self.card.alpha = 1;
        self.modules.alpha = 0;
        self.header.alpha = 0;
    } completion:nil];
}

- (void)dismiss:(bool)animated {
    if (CCMenuShown == self) CCMenuShown = nil;
    self.userInteractionEnabled = NO;
    UIView *modules = self.modules;
    UIView *header = self.header;
    if (!animated) {
        modules.alpha = 1;
        header.alpha = 1;
        [self removeFromSuperview];
        return;
    }
    CGAffineTransform back = [self collapsed];
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:1.0 initialSpringVelocity:0
                        options:0 animations:^{
        self.card.transform = back;
        self.card.alpha = 0;
        modules.alpha = 1;
        header.alpha = 1;
    } completion:^(BOOL finished) {
        [self removeFromSuperview];
    }];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!CGRectContainsPoint(self.card.frame, [touches.anyObject locationInView:self])) [self dismiss:true];
}

- (void)refreshSource {
    UIView *source = self.source;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [source setNeedsLayout];
        CCModuleRefresh(CCModuleOf(source));
    });
}

- (void)headerTapped {
    NSError *error = nil;
    bool on = self.activity.selected || [CCDNDService() activeModeAssertionWithError:&error] != nil;
    if (on) {
        [CCDNDService() invalidateAllActiveModeAssertionsWithError:&error];
        CCDNDChoice = -1;
    } else if (!CCDNDTake([NSClassFromString(@"DNDModeAssertionLifetime") lifetimeForUserRequest])) {
        return;
    }
    [self refreshSource];
    for (UIView *view in self.card.subviews) {
        if ([view isKindOfClass:[CC13MenuRow class]]) ((CC13MenuRow *)view).check.hidden = YES;
    }
}

- (void)rowTapped:(CC13MenuRow *)row {
    Class lifetimes = NSClassFromString(@"DNDModeAssertionLifetime");
    id lifetime = nil;
    if (row.tag == 2) {
        lifetime = [lifetimes lifetimeWithCurrentLocation];
    } else {
        NSInteger hour = [[NSCalendar currentCalendar] component:NSCalendarUnitHour fromDate:[NSDate date]];
        NSDate *end = row.tag == 0 ? [NSDate dateWithTimeIntervalSinceNow:3600]
                                   : CCNextHour(hour >= 5 && hour < 18 ? 19 : 7);
        lifetime = [lifetimes lifetimeWithDateInterval:[[NSDateInterval alloc] initWithStartDate:[NSDate date]
                                                                                        endDate:end]];
    }
    // The new choice replaces the old one instead of being added to it.
    NSError *error = nil;
    [CCDNDService() invalidateAllActiveModeAssertionsWithError:&error];
    if (!CCDNDTake(lifetime)) return;
    CCDNDChoice = row.tag;
    for (UIView *view in self.card.subviews) {
        if ([view isKindOfClass:[CC13MenuRow class]]) ((CC13MenuRow *)view).check.hidden = view != row;
    }
    [self refreshSource];
    self.userInteractionEnabled = NO;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self dismiss:true];
    });
}

- (void)scheduleTapped {
    [self dismiss:false];
    Class controlCenter = NSClassFromString(@"SBControlCenterController");
    SEL shared = NSSelectorFromString(@"sharedInstance");
    id center = [controlCenter respondsToSelector:shared] ? ((id (*)(id, SEL))objc_msgSend)(controlCenter, shared) : nil;
    SEL close = NSSelectorFromString(@"dismissAnimated:");
    if ([center respondsToSelector:close]) ((void (*)(id, SEL, BOOL))objc_msgSend)(center, close, YES);
    // Off the main thread: opening the page waits for SpringBoard, which would
    // otherwise be waiting for itself and freeze.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        id workspace = [NSClassFromString(@"LSApplicationWorkspace") valueForKey:@"defaultWorkspace"];
        SEL open = NSSelectorFromString(@"openSensitiveURL:withOptions:");
        if ([workspace respondsToSelector:open])
            ((BOOL (*)(id, SEL, id, id))objc_msgSend)(workspace, open,
                [NSURL URLWithString:@"prefs:root=DO_NOT_DISTURB"], nil);
    });
}

@end

static void CCDismissMenu(void) {
    [CC13Menu dismissAnimated:false];
}

// The iOS 12 button: a moon, white tile with a coloured moon when on.
@interface CC12FocusTile : UIControl <UIGestureRecognizerDelegate>
@property (nonatomic, weak) FCUIActivityControl *activity;
@property (nonatomic, strong) CC12Moon *moon;
@property (nonatomic, strong) NSNumber *active;
@property (nonatomic, strong) UIVisualEffectView *platter;
@end

@implementation CC12FocusTile

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.layer.cornerRadius = 19;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.clipsToBounds = YES;
    // Used only when the module's own background cannot be found.
    _platter = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
    _platter.userInteractionEnabled = NO;
    [self addSubview:_platter];
    _moon = [[CC12Moon alloc] initWithFrame:CGRectZero];
    [self addSubview:_moon];
    [self addTarget:self action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];
    // Only a fallback: the system's own press, with its swelling tile and its tap
    // of the Taptic Engine, normally opens the menu first.
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
    hold.minimumPressDuration = 0.8;
    [self addGestureRecognizer:hold];
    return self;
}

- (void)held:(UILongPressGestureRecognizer *)hold {
    if (hold.state != UIGestureRecognizerStateBegan || CCMenuShown) return;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    [CC13Menu showFrom:self activity:self.activity];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.platter.frame = self.bounds;
    // 24 pt across on the iPhone 5s screenshot.
    CGFloat d = round(self.bounds.size.width * 0.348);
    self.moon.bounds = CGRectMake(0, 0, d, d);
    self.moon.center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.15 animations:^{
        self.alpha = highlighted ? 0.7 : 1.0;
    }];
}

- (void)show:(bool)on {
    if (self.active && self.active.boolValue == on) return;
    bool animate = self.active != nil;
    self.active = @(on);
    UIColor *colour = on ? [UIColor colorWithRed:0.40 green:0.37 blue:0.87 alpha:1.0] : [UIColor whiteColor];
    [self layoutIfNeeded];
    [self.moon setColour:colour animated:animate];
    void (^colors)(void) = ^{
        self.platter.alpha = on ? 0.0 : 1.0;
        self.backgroundColor = on ? [UIColor colorWithWhite:1.0 alpha:0.95] : [UIColor clearColor];
    };
    if (animate) {
        [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:colors completion:nil];
    } else {
        colors();
    }
}

- (void)tapped {
    // Lifting the finger that has just opened the menu is not a tap.
    if (CCMenuShown) return;
    // On: every request for silence ends, a timed one included. Off: a plain
    // "until I turn it off", as the iOS 13 button does.
    bool on = self.active.boolValue || CCDNDOn();
    if (!CCDNDSwitch(!on)) {
        FCUIActivityControl *activity = self.activity;
        id action = [activity respondsToSelector:@selector(defaultAction)] ? [activity defaultAction] : nil;
        SEL perform = NSSelectorFromString(@"performWithSender:target:");
        if ([action respondsToSelector:perform]) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(action, perform, activity, nil);
        } else {
            [activity sendActionsForControlEvents:UIControlEventTouchUpInside];
        }
    }
    [self show:!on];
    __weak CC12FocusTile *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        CC12FocusTile *tile = weakSelf;
        if (tile.activity) [tile show:tile.activity.selected];
    });
}

@end

// The square background that the Focus module draws behind its round button.
static UIView *CCFocusBackground(UIView *view, CGSize size) {
    for (UIView *child in view.subviews) {
        if ([NSStringFromClass([child class]) containsString:@"ActivityList"]) continue;
        if ([NSStringFromClass([child class]) containsString:@"MaterialView"] &&
            fabs(child.bounds.size.width - size.width) < 1 && fabs(child.bounds.size.height - size.height) < 1) return child;
        UIView *found = CCFocusBackground(child, size);
        if (found) return found;
    }
    return nil;
}

static void CCFocus(CCUIContentModuleContainerViewController *module) {
    static char key;
    static char maskedKey;
    UIView *host = [module moduleContentView];
    UIView *content = [module contentViewController].view;
    if (!host || !content) return;
    __block FCUIActivityControl *activity = nil;
    Class cls = NSClassFromString(@"FCUIActivityControl");
    CCWalk(content, ^(UIView *view) {
        if (!activity && [view isKindOfClass:cls]) activity = (FCUIActivityControl *)view;
    });
    CGSize s = host.bounds.size;
    bool small = ![module isExpanded] && activity && s.width > 40 && s.width < 100 && s.height < 100;
    CC12FocusTile *tile = objc_getAssociatedObject(module, &key);
    if (small && !tile) {
        tile = [[CC12FocusTile alloc] initWithFrame:host.bounds];
        objc_setAssociatedObject(module, &key, tile, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!tile) return;
    // Keeps the system background, so the tile matches its neighbours, and hides
    // everything drawn beside it, the round button included.
    UIView *background = small ? CCFocusBackground(content, s) : nil;
    NSMutableArray *masked = [NSMutableArray array];
    for (UIView *view = background; view && view != content; view = view.superview) {
        for (UIView *other in view.superview.subviews) {
            if (other != view) [masked addObject:other];
        }
    }
    for (UIView *view in objc_getAssociatedObject(module, &maskedKey)) {
        if (![masked containsObject:view]) CCMask(view, false);
    }
    for (UIView *view in masked) CCMask(view, true);
    objc_setAssociatedObject(module, &maskedKey, masked, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CCMask(content, small && !background);
    // A tap must switch Focus, not open the list; holding still opens it.
    [module tapRecognizer].enabled = !small;
    [module expandModuleOnTouchTapRecognizer].enabled = !small;
    tile.hidden = !small;
    if (!small) return;
    tile.activity = activity;
    tile.platter.hidden = background != nil;
    if (tile.superview != host) [host addSubview:tile];
    else if (host.subviews.lastObject != tile) [host bringSubviewToFront:tile];
    if (!CGRectEqualToRect(tile.frame, host.bounds)) tile.frame = host.bounds;
    [tile show:activity.selected];
    CCDump(host, @"focus");
}

// Hides a view's drawing but leaves it able to receive the tap that opens the list.
static void CCConceal(UIView *view, bool hide) {
    static char key;
    bool hidden = objc_getAssociatedObject(view, &key) != nil;
    if (hide == hidden) return;
    view.layer.mask = hide ? [CALayer layer] : nil;
    objc_setAssociatedObject(view, &key, hide ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Two screens, measured from the iOS 12 screenshot (38 x 26 pt).
static UIImage *CCMirrorImage(void) {
    static UIImage *image;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(38, 26)];
        image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            CGContextRef c = context.CGContext;
            [[UIColor whiteColor] setStroke];
            UIBezierPath *back = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(1, 1, 24, 16) cornerRadius:1.6];
            back.lineWidth = 2;
            [back stroke];
            CGContextSetBlendMode(c, kCGBlendModeClear);
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(10, 6, 30, 22) cornerRadius:4] fill];
            CGContextSetBlendMode(c, kCGBlendModeNormal);
            UIBezierPath *front = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(13, 9, 24, 16) cornerRadius:1.6];
            front.lineWidth = 2;
            [front stroke];
        }];
        image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    });
    return image;
}

// The wide tile: glyph on the left, two-line caption beside it.
@interface CC12MirrorTile : UIView
@property (nonatomic, strong) UIImageView *glyph;
@property (nonatomic, strong) UILabel *caption;
@end

@implementation CC12MirrorTile

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.layer.cornerRadius = 19;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    _glyph = [[UIImageView alloc] initWithImage:CCMirrorImage()];
    _glyph.contentMode = UIViewContentModeCenter;
    _caption = [UILabel new];
    _caption.numberOfLines = 2;
    _caption.font = [UIFont systemFontOfSize:13];
    _caption.adjustsFontSizeToFitWidth = YES;
    _caption.minimumScaleFactor = 0.7;
    _caption.text = CCRussian() ? @"Повтор\nэкрана" : @"Screen\nMirroring";
    [self addSubview:_glyph];
    [self addSubview:_caption];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    self.glyph.frame = CGRectMake(0, 0, w * 0.49, h);
    self.caption.frame = CGRectMake(w * 0.455, 0, w * 0.545 - 6, h);
}

@end

static void CCMirror(CCUIContentModuleContainerViewController *module) {
    static char key;
    UIView *host = [module moduleContentView];
    UIView *content = [module contentViewController].view;
    if (!host || !content) return;
    CGSize s = host.bounds.size;
    bool wide = ![module isExpanded] && s.height > 40 && s.height < 100 && s.width > s.height * 1.6;
    CC12MirrorTile *tile = objc_getAssociatedObject(module, &key);
    if (wide && !tile) {
        tile = [[CC12MirrorTile alloc] initWithFrame:host.bounds];
        objc_setAssociatedObject(module, &key, tile, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!tile) return;
    CCConceal(content, wide);
    tile.hidden = !wide;
    if (!wide) return;

    __block bool selected = false;
    Class buttonClass = NSClassFromString(@"CCUIButtonModuleView");
    CCWalk(content, ^(UIView *view) {
        if ([view isKindOfClass:buttonClass] && ((UIControl *)view).selected) selected = true;
    });
    tile.backgroundColor = selected ? [UIColor colorWithWhite:1.0 alpha:0.95] : [UIColor clearColor];
    tile.glyph.tintColor = selected ? [UIColor systemBlueColor] : [UIColor whiteColor];
    tile.caption.textColor = selected ? [UIColor blackColor] : [UIColor whiteColor];
    if (tile.superview != host) [host addSubview:tile];
    else if (host.subviews.lastObject != tile) [host bringSubviewToFront:tile];
    if (!CGRectEqualToRect(tile.frame, host.bounds)) tile.frame = host.bounds;
    CCDump(host, @"mirroring");
}

static void CCModuleApply(CCUIContentModuleContainerViewController *module) {
    NSString *identifier = [module moduleIdentifier];
    if ([identifier isEqualToString:CCFocusID]) CCFocus(module);
    else if ([identifier isEqualToString:CCMirrorID]) CCMirror(module);
}

static void CCModuleRefresh(CCUIContentModuleContainerViewController *module) {
    static char pendingKey;
    if (!module.isViewLoaded || objc_getAssociatedObject(module, &pendingKey)) return;
    objc_setAssociatedObject(module, &pendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak CCUIContentModuleContainerViewController *weakModule = module;
    dispatch_async(dispatch_get_main_queue(), ^{
        CCUIContentModuleContainerViewController *strongModule = weakModule;
        if (!strongModule) return;
        CCModuleApply(strongModule);
        objc_setAssociatedObject(strongModule, &pendingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    });
}

static CGRect CCTallCard(CCUIContentModuleContainerViewController *module, CGRect r) {
    Class player = NSClassFromString(@"MRUControlCenterViewController");
    if (![[module contentViewController] isKindOfClass:player]) return r;
    if (fabs(r.size.width - CCCardWidth) > 8 || r.size.height < 200 || r.size.height > CCCardHeight - 0.5) return r;
    if (r.origin.x > 10) r.origin.x += (r.size.width - CCCardWidth) / 2;
    if (r.origin.y > 40) r.origin.y -= (CCCardHeight - r.size.height) / 2;
    r.size = CGSizeMake(CCCardWidth, CCCardHeight);
    return r;
}

// The small Focus tile has its own iOS 13 menu, so iOS 17 must not open its list on top of it.
static bool CCFocusIsSmall(CCUIContentModuleContainerViewController *module) {
    if (![[module moduleIdentifier] isEqualToString:CCFocusID] || [module isExpanded] || !module.isViewLoaded) return false;
    CGSize s = [module moduleContentView].bounds.size;
    return s.width > 40 && s.width < 100 && s.height < 100;
}

// How iOS 17 itself ends a press it will not turn into a list (read from the firmware,
// -clickPresentationInteractionShouldPresent:): it tells the collection the interaction is over,
// cancels the interaction on the next turn of the run loop and answers NO. The tile settles back
// and the next press starts with the same timing and the same tap of the Taptic Engine.
static void CCEndPress(CCUIContentModuleContainerViewController *module) {
    SEL finish = NSSelectorFromString(@"contentModuleContainerViewController:didFinishInteractionWithModule:");
    id delegate = nil, content = nil;
    @try {
        delegate = [module valueForKey:@"delegate"];
        content = [module valueForKey:@"contentModule"];
    } @catch (NSException *exception) {}
    if ([delegate respondsToSelector:finish]) ((void (*)(id, SEL, id, id))objc_msgSend)(delegate, finish, module, content);
    __weak CCUIContentModuleContainerViewController *weakModule = module;
    dispatch_async(dispatch_get_main_queue(), ^{
        CCUIContentModuleContainerViewController *strongModule = weakModule;
        SEL get = NSSelectorFromString(@"clickPresentationInteraction");
        if (![strongModule respondsToSelector:get]) return;
        id interaction = ((id (*)(id, SEL))objc_msgSend)(strongModule, get);
        SEL cancel = NSSelectorFromString(@"cancelInteraction");
        if ([interaction respondsToSelector:cancel]) ((void (*)(id, SEL))objc_msgSend)(interaction, cancel);
    });
}

%group CC13Modules
%hook CCUIContentModuleContainerViewController
// The press itself stays the system's; only what it opens is replaced.
- (BOOL)clickPresentationInteractionShouldPresent:(id)interaction {
    if (!CCFocusIsSmall(self)) return %orig;
    for (UIView *view in [self moduleContentView].subviews) {
        if (![view isKindOfClass:[CC12FocusTile class]]) continue;
        [CC13Menu showFrom:view activity:((CC12FocusTile *)view).activity];
        CCEndPress(self);
        return NO;
    }
    return %orig;
}
- (void)expandModule {
    if (CCFocusIsSmall(self)) return;
    %orig;
}
- (CGRect)_containerFrameForExpandedState {
    return CCTallCard(self, %orig);
}
- (CGRect)_contentFrameForExpandedState {
    return CCTallCard(self, %orig);
}
- (CGRect)_contentBoundsForExpandedState {
    return CCTallCard(self, %orig);
}
- (CGRect)_backgroundFrameForExpandedState {
    return CCTallCard(self, %orig);
}
- (CGRect)_presentationFrameForExpandedState {
    return CCTallCard(self, %orig);
}
- (void)viewDidLayoutSubviews {
    %orig;
    CCModuleRefresh(self);
}
- (void)setExpanded:(bool)expanded {
    %orig;
    if (self.isViewLoaded) CCModuleApply(self);
    CCModuleRefresh(self);
}
%end

%hook CCUIButtonModuleView
- (void)layoutSubviews {
    %orig;
    CCModuleRefresh(CCModuleOf(self));
}
- (void)setSelected:(BOOL)selected {
    %orig;
    CCModuleRefresh(CCModuleOf(self));
}
%end

%hook FCUIActivityControl
- (void)layoutSubviews {
    %orig;
    CCModuleRefresh(CCModuleOf(self));
}
- (void)setSelected:(BOOL)selected {
    %orig;
    CCModuleRefresh(CCModuleOf(self));
}
%end
%end

// ---------------------------------------------------------------- Module glyphs

// Aeroplane, camera and flashlight of iOS 13, taken from its Control Center by
// OldWallpaper15. Without that package the drawings below are used.
static UIImage *CC13Module(NSString *name) {
    NSString *path = [NSString stringWithFormat:@"/var/jb/Library/OldWallpaper15/Control/%@@2x.png", name];
    CGImageRef file = [UIImage imageWithContentsOfFile:path].CGImage;
    if (!file) return nil;
    return [[UIImage imageWithCGImage:file scale:2 orientation:UIImageOrientationUp]
        imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static UIImage *CCCameraImage(void) {
    // One instance: the caller compares the pointers.
    static UIImage *system;
    if (!system) system = CC13Module(@"CameraGlyph");
    if (system) return system;
    static UIImage *image;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // Drawn in the units measured from the iOS 12 screenshot (365 x 271).
        CGFloat scale = 32.0 / 365.0;
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(32, 271 * scale)];
        image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            CGContextRef c = context.CGContext;
            CGContextScaleCTM(c, scale, scale);
            [[UIColor whiteColor] setFill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 45, 365, 226) cornerRadius:24] fill];
            UIBezierPath *hump = [UIBezierPath bezierPath];
            [hump moveToPoint:CGPointMake(94, 50)];
            [hump addCurveToPoint:CGPointMake(130, 0) controlPoint1:CGPointMake(112, 40) controlPoint2:CGPointMake(108, 0)];
            [hump addLineToPoint:CGPointMake(244, 0)];
            [hump addCurveToPoint:CGPointMake(280, 50) controlPoint1:CGPointMake(266, 0) controlPoint2:CGPointMake(262, 40)];
            [hump closePath];
            [hump fill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(34, 20, 37, 19) cornerRadius:4] fill];
            CGContextSetBlendMode(c, kCGBlendModeClear);
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(103, 72, 160, 160)] fill];
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(278, 72, 27, 27)] fill];
            CGContextSetBlendMode(c, kCGBlendModeNormal);
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(116, 85, 134, 134)] fill];
        }];
        image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    });
    return image;
}

// Traced pixel by pixel from the iOS 12 screenshot (13 x 34 pt).
static UIImage *CCDrawFlashlight(bool on) {
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(13, 34)];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextRef c = context.CGContext;
        [[UIColor whiteColor] setFill];
        UIBezierPath *cap = [UIBezierPath bezierPath];
        [cap moveToPoint:CGPointMake(0, 1)];
        [cap addCurveToPoint:CGPointMake(1, 0) controlPoint1:CGPointMake(0, 0.45) controlPoint2:CGPointMake(0.45, 0)];
        [cap addLineToPoint:CGPointMake(12, 0)];
        [cap addCurveToPoint:CGPointMake(13, 1) controlPoint1:CGPointMake(12.55, 0) controlPoint2:CGPointMake(13, 0.45)];
        [cap addLineToPoint:CGPointMake(13, 2.1)];
        [cap addLineToPoint:CGPointMake(0, 2.1)];
        [cap closePath];
        [cap fill];
        UIBezierPath *body = [UIBezierPath bezierPath];
        [body moveToPoint:CGPointMake(0, 3.4)];
        [body addLineToPoint:CGPointMake(13, 3.4)];
        [body addLineToPoint:CGPointMake(13, 4.2)];
        [body addCurveToPoint:CGPointMake(10, 11.7) controlPoint1:CGPointMake(13, 7.2) controlPoint2:CGPointMake(10, 9)];
        [body addLineToPoint:CGPointMake(10, 32)];
        [body addCurveToPoint:CGPointMake(8, 34) controlPoint1:CGPointMake(10, 33.1) controlPoint2:CGPointMake(9.1, 34)];
        [body addLineToPoint:CGPointMake(5, 34)];
        [body addCurveToPoint:CGPointMake(3, 32) controlPoint1:CGPointMake(3.9, 34) controlPoint2:CGPointMake(3, 33.1)];
        [body addLineToPoint:CGPointMake(3, 11.7)];
        [body addCurveToPoint:CGPointMake(0, 4.2) controlPoint1:CGPointMake(3, 9) controlPoint2:CGPointMake(0, 7.2)];
        [body closePath];
        [body fill];
        CGContextSetBlendMode(c, kCGBlendModeClear);
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(4.1, 13.1, 4.8, 7.8) cornerRadius:2.4] fill];
        CGContextSetBlendMode(c, kCGBlendModeNormal);
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(5, on ? 13.95 : 17.05, 3, 3)] fill];
    }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static UIImage *CCFlashlightImage(bool on) {
    static UIImage *images[2];
    if (!images[on]) images[on] = CC13Module(on ? @"FlashlightOn" : @"FlashlightOff") ?: CCDrawFlashlight(on);
    return images[on];
}

static bool CCIsModuleNamed(UIViewController *controller, NSString *name) {
    for (UIViewController *c = controller; c; c = c.parentViewController) {
        if ([c respondsToSelector:@selector(moduleIdentifier)]) {
            NSString *identifier = [c valueForKey:@"moduleIdentifier"];
            return [identifier.lowercaseString containsString:name];
        }
    }
    return false;
}

// The iOS 12 aeroplane, traced from the screenshot (23.2 x 21.3 pt in a 52 pt button).
static UIImage *CCPlaneImage(void) {
    static UIImage *system;
    if (!system) system = CC13Module(@"AirplaneGlyph");
    if (system) return system;
    static UIImage *image;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(23.2, 21.3)];
        image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            CGContextScaleCTM(context.CGContext, 0.1, 0.1);
            UIBezierPath *path = [UIBezierPath bezierPath];
            void (^line)(CGFloat, CGFloat) = ^(CGFloat x, CGFloat y) {
                [path addLineToPoint:CGPointMake(x, y)];
            };
            void (^curve)(CGFloat, CGFloat, CGFloat, CGFloat) = ^(CGFloat cx, CGFloat cy, CGFloat x, CGFloat y) {
                [path addQuadCurveToPoint:CGPointMake(x, y) controlPoint:CGPointMake(cx, cy)];
            };
            [path moveToPoint:CGPointMake(212, 127)];
            line(152, 127); line(85, 209); curve(81, 213, 74, 213); line(66, 213); curve(58, 213, 61, 205);
            line(92, 127); line(39, 127); line(7, 159); curve(0, 166, 0, 154);
            line(0, 59); curve(0, 48, 8, 56); line(39, 87); line(92, 87);
            line(63, 10); curve(59, 0, 69, 1); line(75, 1); curve(82, 2, 87, 8);
            line(154, 87); line(212, 87);
            [path addArcWithCenter:CGPointMake(212, 107) radius:20 startAngle:-M_PI_2 endAngle:M_PI_2 clockwise:YES];
            [path closePath];
            [[UIColor whiteColor] setFill];
            [path fill];
        }];
        image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    });
    return image;
}

static void CCHideGlyphs(UIView *view, UIView *keep) {
    for (UIView *child in view.subviews) {
        if (child == keep) continue;
        if ([child isKindOfClass:[UIImageView class]] || [NSStringFromClass([child class]) containsString:@"PackageView"]) {
            CCMask(child, true);
        } else {
            CCHideGlyphs(child, keep);
        }
    }
}

static void CCAirplane(UIView *button) {
    bool airplane = false;
    for (UIResponder *r = button.nextResponder; r && !airplane; r = r.nextResponder) {
        airplane = [NSStringFromClass([r class]) containsString:@"Airplane"];
    }
    if (!airplane) return;
    static char key;
    UIImageView *plane = objc_getAssociatedObject(button, &key);
    if (!plane) {
        plane = [[UIImageView alloc] initWithImage:CCPlaneImage()];
        plane.tintColor = [UIColor whiteColor];
        objc_setAssociatedObject(button, &key, plane, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (plane.superview != button) [button addSubview:plane];
    [button bringSubviewToFront:plane];
    CCHideGlyphs(button, plane);
    CGSize s = button.bounds.size;
    CGFloat scale = MIN(s.width, s.height) / 52.0;
    plane.bounds = CGRectMake(0, 0, plane.image.size.width * scale, plane.image.size.height * scale);
    plane.center = CGPointMake(s.width / 2, s.height / 2);
}

%group CC13Camera
%hook CCUIRoundButton
- (void)layoutSubviews {
    %orig;
    CCAirplane(self);
}
%end

%hook CCUIButtonModuleViewController
- (void)viewWillLayoutSubviews {
    %orig;
    UIImage *normal = nil, *selected = nil;
    if (CCIsModuleNamed(self, @"camera")) {
        normal = selected = CCCameraImage();
    } else if (CCIsModuleNamed(self, @"flashlight")) {
        normal = CCFlashlightImage(false);
        selected = CCFlashlightImage(true);
    }
    if (!normal) return;
    if ([self glyphImage] == normal && ![self glyphPackageDescription]) return;
    [self setGlyphPackageDescription:nil];
    [self setGlyphImage:normal];
    [self setSelectedGlyphImage:selected];
}
%end
%end

// ----------------------------------------------------------------
// The brightness screen of the flashlight draws its own iOS 17 glyph above the slider
// (CCUIFlashlightBackgroundViewController): it is hidden and the iOS 13 one put in its place.

static void CCFindGlyph(UIView *view, NSMutableArray *found, UIView *own) {
    for (UIView *child in view.subviews) {
        if (child == own) continue;
        bool glyph = [child isKindOfClass:[UIImageView class]] ||
            [NSStringFromClass([child class]) containsString:@"PackageView"];
        CGSize size = child.bounds.size;
        if (glyph && size.width < 160 && size.height < 160) [found addObject:child];
        else CCFindGlyph(child, found, own);
    }
}

static void CCTorchGlyph(UIViewController *controller) {
    UIView *root = controller.viewIfLoaded;
    if (!root) return;
    static char key;
    UIImageView *icon = objc_getAssociatedObject(controller, &key);
    NSMutableArray *glyphs = [NSMutableArray array];
    CCFindGlyph(root, glyphs, icon);
    UIView *system = nil;
    for (UIView *glyph in glyphs) {
        CCMask(glyph, true);
        if (!system && glyph.bounds.size.width > 1) system = glyph;
    }
    if (!system) return;
    if (!icon) {
        icon = [UIImageView new];
        icon.tintColor = [UIColor whiteColor];
        icon.userInteractionEnabled = NO;
        objc_setAssociatedObject(controller, &key, icon, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (icon.superview != system.superview) [system.superview addSubview:icon];
    float level = 0;
    Class flash = NSClassFromString(@"SBUIFlashlightController");
    SEL shared = NSSelectorFromString(@"sharedInstance"), read = NSSelectorFromString(@"level");
    if ([flash respondsToSelector:shared]) {
        id light = ((id (*)(Class, SEL))objc_msgSend)(flash, shared);
        if ([light respondsToSelector:read]) level = [[light valueForKey:@"level"] floatValue];
    }
    UIImage *image = CCFlashlightImage(level > 0);
    if (icon.image != image) icon.image = image;
    // The size the module button draws it at, scaled the way the expanded system glyph is.
    CGFloat k = MAX(1.0, system.bounds.size.height / MAX(image.size.height, 1));
    k = MIN(k, 1.6);
    icon.bounds = CGRectMake(0, 0, image.size.width * k, image.size.height * k);
    icon.center = system.center;
}

%group CC13Torch
%hook CCUIFlashlightBackgroundViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    UIViewController *controller = (UIViewController *)self;
    CCTorchGlyph(controller);
    // The knob of the glyph follows the level set with the slider while the screen is open.
    static char timerKey;
    [objc_getAssociatedObject(controller, &timerKey) invalidate];
    __weak UIViewController *weakController = controller;
    __block bool shown = false;
    __block int waited = 0;
    NSTimer *follow = [NSTimer timerWithTimeInterval:0.15 repeats:YES block:^(NSTimer *timer) {
        UIViewController *open = weakController;
        if (open.viewIfLoaded.window) {
            shown = true;
            CCTorchGlyph(open);
        } else if (!open || shown || ++waited > 40) {
            [timer invalidate];
        }
    }];
    objc_setAssociatedObject(controller, &timerKey, follow, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [[NSRunLoop mainRunLoop] addTimer:follow forMode:NSRunLoopCommonModes];
}
- (void)viewDidLayoutSubviews {
    %orig;
    CCTorchGlyph((UIViewController *)self);
}
%end
%end

// ----------------------------------------------------------------
// Charging in the status bar: a bolt to the right of the battery, the battery
// itself keeps its usual colour. iOS 17 draws the status bar with the STUI classes
// of SystemStatusUI, not with the older ones of UIKit. The bolt is the iOS 13 "Black_lightning" image
// that OldWallpaper15 takes from the firmware; without it the system one stays.

@interface STUIStatusBarDisplayItemPlacement : NSObject
+ (id)placementWithIdentifier:(id)identifier priority:(NSInteger)priority;
- (id)identifier;
- (NSInteger)priority;
@end

@interface _UIBatteryView : UIView
- (NSInteger)chargingState;
- (BOOL)saverModeActive;
- (BOOL)isLowBattery;
- (UIColor *)fillColor;
- (void)setShowsInlineChargingIndicator:(BOOL)shows;
- (void)_updateBatteryFillColor;
- (double)chargePercent;
@end

@interface STUIStatusBarBatteryItem : NSObject
+ (id)iconDisplayIdentifier;
+ (id)staticIconDisplayIdentifier;
+ (id)chargingDisplayIdentifier;
+ (id)percentDisplayIdentifier;
- (_UIBatteryView *)batteryView;
- (_UIBatteryView *)staticBatteryView;
- (UIImageView *)chargingView;
@end

static char CCPlainBatteryKey;

static void CCPlainBattery(_UIBatteryView *battery) {
    if (!battery) return;
    objc_setAssociatedObject(battery, &CCPlainBatteryKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [battery setShowsInlineChargingIndicator:NO];
    if ([battery respondsToSelector:@selector(_updateBatteryFillColor)]) [battery _updateBatteryFillColor];
}

// Adds the system's own bolt item next to the battery, on its outer side.
static NSArray *CCWithBolt(NSArray *placements) {
    Class item = NSClassFromString(@"STUIStatusBarBatteryItem");
    Class placement = NSClassFromString(@"STUIStatusBarDisplayItemPlacement");
    if (!item || !placement) return placements;
    id icon = [item iconDisplayIdentifier], fixed = [item staticIconDisplayIdentifier];
    id charging = [item chargingDisplayIdentifier], percent = [item percentDisplayIdentifier];
    NSUInteger battery = NSNotFound, number = NSNotFound;
    for (NSUInteger i = 0; i < placements.count; i++) {
        id name = [(STUIStatusBarDisplayItemPlacement *)placements[i] identifier];
        if ([name isEqual:charging]) return placements;
        if (battery == NSNotFound && ([name isEqual:fixed] || [name isEqual:icon])) battery = i;
        if ([name isEqual:percent]) number = i;
    }
    if (battery == NSNotFound) return placements;
    // The percentage is always on the inner side, so it tells which way the list runs.
    BOOL outerFirst = number == NSNotFound || number > battery;
    NSInteger priority = [(STUIStatusBarDisplayItemPlacement *)placements[battery] priority];
    NSMutableArray *result = [placements mutableCopy];
    [result insertObject:[placement placementWithIdentifier:charging priority:priority]
                 atIndex:outerFirst ? battery : battery + 1];
    return result;
}

static UIImage *CCBoltImage(void) {
    static UIImage *bolt;
    if (!bolt)
        bolt = [[UIImage imageWithContentsOfFile:@"/var/jb/Library/OldWallpaper15/Control/Black_lightning@2x.png"]
            imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    return bolt;
}

%group CC13Battery
%hook STUIStatusBarVisualProvider_LegacyPhone
- (id)orderedDisplayItemPlacementsInRegionWithIdentifier:(id)region {
    return CCWithBolt(%orig);
}
%end

%hook STUIStatusBarBatteryItem
- (id)_create_batteryView {
    id view = %orig;
    CCPlainBattery(view);
    return view;
}
- (id)_create_staticBatteryView {
    id view = %orig;
    CCPlainBattery(view);
    return view;
}
- (id)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    id result = %orig;
    id name = [displayItem valueForKey:@"identifier"];
    Class item = [self class];
    if ([name isEqual:[item chargingDisplayIdentifier]]) {
        NSInteger state = [[update valueForKeyPath:@"data.mainBatteryEntry.state"] integerValue];
        UIImage *bolt = CCBoltImage();
        if (bolt) [self chargingView].image = bolt;
        [displayItem setValue:@(state != 0) forKey:@"enabled"];
        return result;
    }
    _UIBatteryView *battery = nil;
    if ([name isEqual:[item staticIconDisplayIdentifier]]) battery = [self staticBatteryView];
    else if ([name isEqual:[item iconDisplayIdentifier]]) battery = [self batteryView];
    if (battery) CCPlainBattery(battery);
    return result;
}
%end

// Both battery views of the status bar inherit these from UIKit. While charging the
// battery is green, but at 20% and below it stays red; Low Power Mode stays yellow.
// Only the bolt inside goes.
%hook _UIBatteryView
- (UIColor *)_batteryFillColor {
    UIColor *colour = %orig;
    if (!objc_getAssociatedObject(self, &CCPlainBatteryKey)) return colour;
    if (![self chargingState] || [self saverModeActive]) return colour;
    if ([self chargePercent] <= 0.2001) return [UIColor systemRedColor];
    return [UIColor systemGreenColor];
}
- (void)setChargePercent:(double)percent {
    %orig;
    if (objc_getAssociatedObject(self, &CCPlainBatteryKey) && [self respondsToSelector:@selector(_updateBatteryFillColor)])
        [self _updateBatteryFillColor];
}
- (void)setShowsInlineChargingIndicator:(BOOL)shows {
    %orig(objc_getAssociatedObject(self, &CCPlainBatteryKey) ? NO : shows);
}
%end
%end

// ----------------------------------------------------------------

%ctor {
    if (!OWFeatureOn(@"cc13")) return;
    if ([[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
        // Control Center sliders use the fluid interaction too; hooking it there made them jerky.
        dlopen("/System/Library/PrivateFrameworks/ControlCenterUIKit.framework/ControlCenterUIKit", RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/ControlCenterUI.framework/ControlCenterUI", RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/MediaControls.framework/MediaControls", RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/FocusUI.framework/FocusUI", RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/DoNotDisturb.framework/DoNotDisturb", RTLD_NOW);
        %init(CC13Sliders);
        %init(CC13Player);
        %init(CC13Grid);
        %init(CC13Modules);
        %init(CC13Camera);
        dlopen("/System/Library/ControlCenter/Bundles/FlashlightModule.bundle/FlashlightModule", RTLD_NOW);
        if (NSClassFromString(@"CCUIFlashlightBackgroundViewController")) {
            %init(CC13Torch);
        }
        dlopen("/System/Library/PrivateFrameworks/SystemStatusUI.framework/SystemStatusUI", RTLD_NOW);
        %init(CC13Battery);
        [[NSNotificationCenter defaultCenter]
            addObserverForName:@"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification"
                        object:nil queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) { CCQueryPlaying(); }];
    } else {
        // слайдеры без растяжения — только в приложениях, где они были у CC13 (раньше это делал фильтр пакета)
        NSString *bundle = NSBundle.mainBundle.bundleIdentifier ?: @"";
        NSString *proc = NSProcessInfo.processInfo.processName ?: @"";
        if ([@[@"com.apple.Music", @"com.apple.podcasts", @"com.apple.MediaRemoteUI"] containsObject:bundle]
            || [proc hasPrefix:@"MediaRemoteUI"])
            %init(CC13Fluid);
    }
}
