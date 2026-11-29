// 0.9: выбранные картинки рисуются в SpringBoard поверх системных обоев.
// Подход (окно обоев, копии на экране блокировки, захват для дока) взят из LockScreenRestore
// (MIT License, Copyright (c) 2026 aronsz26), см. LICENSE-LockScreenRestore.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "OW.h"
#import <AVFoundation/AVFoundation.h>

static NSString *const kOWDir = @"/var/mobile/Library/OldWallpaper15";
static NSString *const kOWUpdate = @"OW15Update";

static BOOL sOWLockShown = YES;
static UIImage *sOWLock = nil;
static UIImage *sOWHome = nil;
static NSInteger sOWWindowLayouts = 0, sOWCovers = 0, sOWCaptures = 0, sOWAppear = 0, sOWDisappear = 0;

static BOOL sOWDim = NO;
static UIImage *sOWLockDark = nil, *sOWHomeDark = nil;
static NSString *sOWLockLive = nil, *sOWHomeLive = nil;
static NSString *const kOWPlay = @"OW15Play";
static char kOWPressKey;
static NSDictionary *sOWLockBokeh = nil, *sOWHomeBokeh = nil;
static BOOL sOWNight = NO;

static BOOL OWSystemDark(void) { return UIScreen.mainScreen.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark; }

static char kOWWindowKey, kOWCoverKey, kOWCaptureKey;

// role 0: окно обоев, 1: всегда экран блокировки, 2: копия для дока (без роликов)
@interface OWWallView : UIImageView
@property (nonatomic) NSInteger role;
@property (nonatomic, strong) OWBubblesView *bubbles;
@property (nonatomic, copy) NSDictionary *spec;
@property (nonatomic, strong) UIView *dim;
@property (nonatomic, strong) OWMovieView *movie;
- (void)reload;
@end

@implementation OWWallView
- (instancetype)initWithFrame:(CGRect)frame role:(NSInteger)role {
    if ((self = [super initWithFrame:frame])) {
        _role = role;
        self.contentMode = UIViewContentModeScaleAspectFill;
        self.clipsToBounds = YES;
        self.userInteractionEnabled = NO;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        // Порядок соседних видов не меняем: два твика, поднимающие свой вид наверх, зациклят разметку.
        self.layer.zPosition = 1000;
        _dim = [[UIView alloc] initWithFrame:self.bounds];
        _dim.autoresizingMask = self.autoresizingMask;
        _dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
        _dim.layer.zPosition = 10;
        [self addSubview:_dim];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reload) name:kOWUpdate object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(play:) name:kOWPlay object:nil];
        [self reload];
    }
    return self;
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
// Live-обои: вперёд, пока палец удерживается, и обратной перемоткой после отпускания
- (void)play:(NSNotification *)note {
    if (!self.movie) return;
    if (![note.object boolValue]) [self.movie rewind];
    else if (!self.movie.hidden && self.window) [self.movie start];
}
- (void)reload {
    BOOL lock = self.role == 1 || sOWLockShown;
    BOOL night = OWSystemDark();
    UIImage *image = lock ? sOWLock : sOWHome;
    UIImage *darkImage = lock ? sOWLockDark : sOWHomeDark;
    if (image && night && darkImage) image = darkImage;
    self.image = image;
    BOOL dimmed = sOWDim && night;
    self.dim.hidden = !dimmed;
    // Системные обои тоже затемняются: в окне обоев остаётся один полупрозрачный слой
    self.hidden = image == nil && !(dimmed && self.role == 0);

    NSDictionary *wanted = image ? (lock ? sOWLockBokeh : sOWHomeBokeh) : nil;
    if (wanted != self.spec && ![wanted isEqual:self.spec]) {
        [self.bubbles removeFromSuperview];
        self.bubbles = nil;
        self.spec = wanted;
        if (wanted) {
            self.bubbles = [[OWBubblesView alloc] initWithFrame:self.bounds spec:wanted];
            self.bubbles.autoresizingMask = self.autoresizingMask;
            [self addSubview:self.bubbles];
        }
    }
    // Ролик нужен только экрану блокировки; на «Домой» он прячется, но не пересоздаётся
    NSString *clip = (self.role != 2 && sOWLock) ? sOWLockLive : nil;
    if (self.movie && !(clip && [self.movie.path isEqualToString:(NSString *)clip])) {
        [self.movie removeFromSuperview];
        self.movie = nil;
    }
    if (clip && !self.movie) {
        self.movie = [[OWMovieView alloc] initWithFrame:self.bounds path:(NSString *)clip];
        self.movie.autoresizingMask = self.autoresizingMask;
        [self addSubview:self.movie];
    }
    self.movie.hidden = !lock;
}
@end

static void OWPlace(UIView *host, const void *key, NSInteger role) {
    OWWallView *view = objc_getAssociatedObject(host, key);
    if (!view) {
        view = [[OWWallView alloc] initWithFrame:host.bounds role:role];
        objc_setAssociatedObject(host, key, view, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (view.superview != host) [host addSubview:view];
    if (!CGRectEqualToRect(view.frame, host.bounds)) view.frame = host.bounds;
}

static BOOL OWIsCapture(UIView *view) {
    if (![view.layer isKindOfClass:NSClassFromString(@"CABackdropLayer")]) return NO;
    @try {
        return [[view.layer valueForKey:@"groupName"] isEqual:@"WallpaperCaptureGroup"]
            && [[view.layer valueForKey:@"captureOnly"] boolValue];
    } @catch (NSException *e) {
        return NO;
    }
}

// iPhone с кнопкой «Домой»: док размывает то, что видит «захват» внутри обоев
static void OWCoverCaptures(UIView *view, NSInteger depth) {
    if ([view isKindOfClass:OWWallView.class]) return;
    if (OWIsCapture(view)) {
        UIView *parent = view.superview;
        if (!parent) return;
        UIView *copy = objc_getAssociatedObject(view, &kOWCaptureKey);
        if (!copy) {
            copy = [[OWWallView alloc] initWithFrame:parent.bounds role:2];
            copy.layer.zPosition = 0;
            objc_setAssociatedObject(view, &kOWCaptureKey, copy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            sOWCaptures++;
        }
        // Если там уже есть копия LockScreenRestore, кладём свою внутрь неё
        UIView *host = parent;
        for (UIView *sibling in parent.subviews) {
            if ([NSStringFromClass([sibling class]) isEqualToString:@"LSRLiveWallpaperView"]) host = sibling;
        }
        if (copy.superview != host) {
            copy.layer.zPosition = host == parent ? 0 : 1000;
            if (host == parent) [parent insertSubview:copy belowSubview:view];
            else [host addSubview:copy];
        }
        if (!CGRectEqualToRect(copy.frame, host.bounds)) copy.frame = host.bounds;
        return;
    }
    if (depth <= 0) return;
    for (UIView *sub in [view.subviews copy]) OWCoverCaptures(sub, depth - 1);
}

// Копии обоев, которые экран блокировки сдвигает при разблокировке
static void OWCoverEffect(UIView *effect) {
    if (![effect.window isKindOfClass:NSClassFromString(@"SBCoverSheetWindow")]) return;
    CGSize screen = UIScreen.mainScreen.bounds.size;
    CGSize have = effect.bounds.size;
    if (fabs(have.width - screen.width) > 1 || fabs(have.height - screen.height) > 1) return;
    if (!objc_getAssociatedObject(effect, &kOWCoverKey)) sOWCovers++;
    UIView *host = effect;
    for (UIView *sub in effect.subviews) {
        if ([NSStringFromClass([sub class]) isEqualToString:@"LSRStillCoverView"]) host = sub;
    }
    OWWallView *view = objc_getAssociatedObject(effect, &kOWCoverKey);
    if (!view) {
        view = [[OWWallView alloc] initWithFrame:host.bounds role:1];
        objc_setAssociatedObject(effect, &kOWCoverKey, view, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (view.superview != host) [host addSubview:view];
    if (!CGRectEqualToRect(view.frame, host.bounds)) view.frame = host.bounds;
}

// Копия раскладки значков для миниатюры в «Настройках»
static void OWCopyIcons(void) {
    NSData *data = [NSData dataWithContentsOfFile:@"/var/mobile/Library/SpringBoard/IconState.plist"];
    if (!data) return;
    [NSFileManager.defaultManager createDirectoryAtPath:kOWDir withIntermediateDirectories:YES attributes:nil error:nil];
    [data writeToFile:[kOWDir stringByAppendingPathComponent:@"IconState.plist"] atomically:YES];
}

// ---------- Отчёт: что на самом деле есть в SpringBoard ----------
static void OWDumpView(UIView *view, NSInteger depth, NSMutableString *out) {
    if (out.length > 14000 || depth > 6) return;
    [out appendFormat:@"%*s%@ %.0fx%.0f%@\n", (int)depth * 1, "", NSStringFromClass([view class]),
        view.bounds.size.width, view.bounds.size.height, view.hidden ? @" hidden" : @""];
    for (UIView *sub in view.subviews) OWDumpView(sub, depth + 1, out);
}

static void OWWriteReport(void) {
    OWCopyIcons();
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"OW15 1.1 SB, iOS %@\n", UIDevice.currentDevice.systemVersion];
    [out appendFormat:@"lockImg=%d homeImg=%d lockShown=%d\n", sOWLock != nil, sOWHome != nil, sOWLockShown];
    [out appendFormat:@"dim=%d night=%d bubblesLock=%d bubblesHome=%d\n", sOWDim, OWSystemDark(), sOWLockBokeh != nil, sOWHomeBokeh != nil];
    [out appendFormat:@"darkLock=%d darkHome=%d liveLock=%@ liveHome=%@\n", sOWLockDark != nil, sOWHomeDark != nil, sOWLockLive.lastPathComponent, sOWHomeLive.lastPathComponent];
    [out appendFormat:@"winLayouts=%ld covers=%ld captures=%ld appear=%ld disappear=%ld\n",
        (long)sOWWindowLayouts, (long)sOWCovers, (long)sOWCaptures, (long)sOWAppear, (long)sOWDisappear];
    for (NSString *name in @[@"_SBWallpaperSecureWindow", @"_SBWallpaperWindow", @"SBCoverSheetWindow",
                             @"CSCoverSheetViewController", @"SBWallpaperEffectView", @"PBUIPosterViewController"]) {
        [out appendFormat:@"%@=%d\n", name, NSClassFromString(name) != nil];
    }
    SEL all = NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:");
    if ([UIWindow respondsToSelector:all]) {
        NSArray *windows = ((NSArray *(*)(id, SEL, BOOL, BOOL))objc_msgSend)(UIWindow.class, all, YES, NO);
        for (UIWindow *w in windows) {
            [out appendFormat:@"W %@ level=%.0f%@\n", NSStringFromClass([w class]), w.windowLevel, w.hidden ? @" hidden" : @""];
        }
        for (UIWindow *w in windows) {
            NSString *c = NSStringFromClass([w class]);
            if ([c containsString:@"Wallpaper"] || [c containsString:@"CoverSheet"]) OWDumpView(w, 0, out);
        }
    }
    [out writeToFile:[kOWDir stringByAppendingPathComponent:@"status.txt"] atomically:YES
            encoding:NSUTF8StringEncoding error:nil];
}

static NSString *OWReadText(NSString *name) {
    return [NSString stringWithContentsOfFile:[kOWDir stringByAppendingPathComponent:name] encoding:NSUTF8StringEncoding error:nil];
}

static void OWReload(void) {
    OWCopyIcons();
    sOWDim = [NSFileManager.defaultManager fileExistsAtPath:[kOWDir stringByAppendingPathComponent:@"Dim"]];
    sOWLockDark = [UIImage imageWithContentsOfFile:[kOWDir stringByAppendingPathComponent:@"LockDark.jpg"]];
    sOWHomeDark = [UIImage imageWithContentsOfFile:[kOWDir stringByAppendingPathComponent:@"HomeDark.jpg"]];
    sOWLockLive = OWReadText(@"Lock.live");
    sOWHomeLive = OWReadText(@"Home.live");
    sOWLockBokeh = [NSDictionary dictionaryWithContentsOfFile:[kOWDir stringByAppendingPathComponent:@"Lock.bokeh"]];
    sOWHomeBokeh = [NSDictionary dictionaryWithContentsOfFile:[kOWDir stringByAppendingPathComponent:@"Home.bokeh"]];
    sOWNight = OWSystemDark();
    sOWLock = [UIImage imageWithContentsOfFile:[kOWDir stringByAppendingPathComponent:@"Lock.jpg"]];
    sOWHome = [UIImage imageWithContentsOfFile:[kOWDir stringByAppendingPathComponent:@"Home.jpg"]];
    [NSNotificationCenter.defaultCenter postNotificationName:kOWUpdate object:nil];
}

static void OWChanged(CFNotificationCenterRef center, void *observer, CFStringRef name,
                      const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        OWReload();
        SEL all = NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:");
        if ([UIWindow respondsToSelector:all]) {
            for (UIWindow *w in ((NSArray *(*)(id, SEL, BOOL, BOOL))objc_msgSend)(UIWindow.class, all, YES, NO)) {
                if ([NSStringFromClass([w class]) containsString:@"Wallpaper"]) [w setNeedsLayout];
            }
        }
    });
}

static void OWReportRequested(CFNotificationCenterRef center, void *observer, CFStringRef name,
                              const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{ OWWriteReport(); });
}

static void OWWindowLaidOut(UIWindow *window) {
    sOWWindowLayouts++;
    if (!sOWLock && !sOWHome && !sOWDim && !objc_getAssociatedObject(window, &kOWWindowKey)) return;
    OWPlace(window, &kOWWindowKey, 0);
    for (UIView *sub in [window.subviews copy]) OWCoverCaptures(sub, 8);
}

static void OWShow(BOOL lock) {
    if (sOWLockShown == lock) return;
    sOWLockShown = lock;
    if (!lock) OWCopyIcons();
    [NSNotificationCenter.defaultCenter postNotificationName:kOWUpdate object:nil];
}

@interface _SBWallpaperSecureWindow : UIWindow
@end
@interface _SBWallpaperWindow : UIWindow
@end
@interface CSCoverSheetViewController : UIViewController
@end
@interface SBWallpaperEffectView : UIView
@end
@interface SBDashBoardWallpaperEffectView : UIView
@end

// Удержание пальца на экране блокировки
@interface OWPressTarget : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, strong) NSMutableArray *held;
@end
@implementation OWPressTarget
+ (instancetype)shared {
    static OWPressTarget *target;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ target = [OWPressTarget new]; });
    return target;
}
// Пока идёт анимация, прокрутка и свайпы экрана блокировки отключены: часы стоят на месте
- (void)hold:(UIView *)view except:(UIGestureRecognizer *)own {
    for (UIGestureRecognizer *gesture in [view.gestureRecognizers copy]) {
        if (gesture == own || !gesture.enabled || ![gesture isKindOfClass:UIPanGestureRecognizer.class]) continue;
        gesture.enabled = NO;
        [self.held addObject:gesture];
    }
    if ([view isKindOfClass:UIScrollView.class] && ((UIScrollView *)view).scrollEnabled) {
        ((UIScrollView *)view).scrollEnabled = NO;
        [self.held addObject:view];
    }
    for (UIView *sub in view.subviews) [self hold:sub except:own];
}
- (void)letGo {
    for (id item in self.held) {
        if ([item isKindOfClass:UIScrollView.class]) ((UIScrollView *)item).scrollEnabled = YES;
        else ((UIGestureRecognizer *)item).enabled = YES;
    }
    self.held = nil;
}
- (void)press:(UILongPressGestureRecognizer *)press {
    if (press.state == UIGestureRecognizerStateChanged) return;
    BOOL play = press.state == UIGestureRecognizerStateBegan;
    [self letGo];
    if (play) {
        self.held = [NSMutableArray array];
        [self hold:(press.view.window ?: press.view) except:press];
    }
    [NSNotificationCenter.defaultCenter postNotificationName:kOWPlay object:@(play)];
}
// Только на экране блокировки с Live-обоями; иначе всё работает как обычно
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    return sOWLockShown && sOWLockLive != nil;
}
// Уведомления и кнопки сохраняют своё долгое нажатие
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    for (UIView *view = touch.view; view; view = view.superview) {
        if ([view isKindOfClass:UIControl.class]) return NO;
        NSString *name = NSStringFromClass([view class]);
        for (NSString *part in @[@"ShortLook", @"LongLook", @"NotificationListCell", @"MediaControls", @"Activity"])
            if ([name containsString:part]) return NO;
    }
    return YES;
}
@end

static void OWAddPress(UIView *view) {
    if (objc_getAssociatedObject(view, &kOWPressKey)) return;
    UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc] initWithTarget:[OWPressTarget shared]
                                                                                        action:@selector(press:)];
    press.minimumPressDuration = 0.22;
    press.cancelsTouchesInView = YES;
    press.delegate = [OWPressTarget shared];
    [view addGestureRecognizer:press];
    objc_setAssociatedObject(view, &kOWPressKey, press, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

%group OWSpringBoard

%hook _SBWallpaperSecureWindow
- (void)layoutSubviews {
    %orig;
    OWWindowLaidOut(self);
}
%end

%hook _SBWallpaperWindow
- (void)layoutSubviews {
    %orig;
    OWWindowLaidOut(self);
}
%end

%hook CSCoverSheetViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    sOWAppear++;
    OWShow(YES);
    OWAddPress(self.view);
}
- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    sOWDisappear++;
    OWShow(NO);
}
%end

%hook SBWallpaperEffectView
- (void)layoutSubviews {
    %orig;
    if (sOWLock) OWCoverEffect(self);
}
- (void)didMoveToWindow {
    %orig;
    if (sOWLock) OWCoverEffect(self);
}
%end

%hook SBDashBoardWallpaperEffectView
- (void)layoutSubviews {
    %orig;
    if (sOWLock) OWCoverEffect(self);
}
- (void)didMoveToWindow {
    %orig;
    if (sOWLock) OWCoverEffect(self);
}
%end

%end

%ctor {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
    %init(OWSpringBoard);
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, OWChanged,
        CFSTR("com.local.oldwallpaper15/wallpaper"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, OWReportRequested,
        CFSTR("com.local.oldwallpaper15/report"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    dispatch_async(dispatch_get_main_queue(), ^{
        OWReload();
        // следим за сменой светлого и тёмного оформления
        [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) {
            if (OWSystemDark() == sOWNight) return;
            sOWNight = OWSystemDark();
            OWChanged(NULL, NULL, NULL, NULL, NULL);
        }];
    });
}
