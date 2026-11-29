// 0.9: выбранные картинки рисуются в SpringBoard поверх системных обоев.
// Подход (окно обоев, копии на экране блокировки, захват для дока) взят из LockScreenRestore
// (MIT License, Copyright (c) 2026 aronsz26), см. LICENSE-LockScreenRestore.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

static NSString *const kOWDir = @"/var/mobile/Library/OldWallpaper15";
static NSString *const kOWUpdate = @"OW15Update";

static BOOL sOWLockShown = YES;
static UIImage *sOWLock = nil;
static UIImage *sOWHome = nil;
static NSInteger sOWWindowLayouts = 0, sOWCovers = 0, sOWCaptures = 0, sOWAppear = 0, sOWDisappear = 0;

static char kOWWindowKey, kOWCoverKey, kOWCaptureKey;

// role 0: окно обоев (картинка зависит от экрана), role 1: всегда экран блокировки
@interface OWWallView : UIImageView
@property (nonatomic) NSInteger role;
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
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reload) name:kOWUpdate object:nil];
        [self reload];
    }
    return self;
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (void)reload {
    UIImage *image = (self.role == 1 || sOWLockShown) ? sOWLock : sOWHome;
    self.image = image;
    self.hidden = image == nil;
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
            copy = [[OWWallView alloc] initWithFrame:parent.bounds role:0];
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

// ---------- Отчёт: что на самом деле есть в SpringBoard ----------
static void OWDumpView(UIView *view, NSInteger depth, NSMutableString *out) {
    if (out.length > 14000 || depth > 6) return;
    [out appendFormat:@"%*s%@ %.0fx%.0f%@\n", (int)depth * 1, "", NSStringFromClass([view class]),
        view.bounds.size.width, view.bounds.size.height, view.hidden ? @" hidden" : @""];
    for (UIView *sub in view.subviews) OWDumpView(sub, depth + 1, out);
}

static void OWWriteReport(void) {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"OW15 0.9 SB, iOS %@\n", UIDevice.currentDevice.systemVersion];
    [out appendFormat:@"lockImg=%d homeImg=%d lockShown=%d\n", sOWLock != nil, sOWHome != nil, sOWLockShown];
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

static void OWReload(void) {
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
    if (!sOWLock && !sOWHome && !objc_getAssociatedObject(window, &kOWWindowKey)) return;
    OWPlace(window, &kOWWindowKey, 0);
    for (UIView *sub in [window.subviews copy]) OWCoverCaptures(sub, 8);
}

static void OWShow(BOOL lock) {
    if (sOWLockShown == lock) return;
    sOWLockShown = lock;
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
    dispatch_async(dispatch_get_main_queue(), ^{ OWReload(); });
}
