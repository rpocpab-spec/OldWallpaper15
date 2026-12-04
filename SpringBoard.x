// 0.9: выбранные картинки рисуются в SpringBoard поверх системных обоев.
// Подход (окно обоев, копии на экране блокировки, захват для дока) взят из LockScreenRestore
// (MIT License, Copyright (c) 2026 aronsz26), см. LICENSE-LockScreenRestore.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "OW.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreText/CoreText.h>
#include <dlfcn.h>

static NSString *const kOWDir = @"/var/mobile/Library/OldWallpaper15";
static NSString *const kOWUpdate = @"OW15Update";
static NSString *OWPullReport(void);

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
static BOOL sOWLockTilt = NO, sOWHomeTilt = NO;
// картинки с запасом по краям, которые двигает перспектива
static UIImage *sOWLockFull = nil, *sOWHomeFull = nil, *sOWLockDarkFull = nil, *sOWHomeDarkFull = nil;
static NSInteger sOWIcons = 0;
static BOOL sOWReady = NO;   // значки запрашиваются только у полностью запущенного SpringBoard

static BOOL OWSystemDark(void) { return UIScreen.mainScreen.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark; }

static char kOWWindowKey, kOWCoverKey, kOWCaptureKey, kOWPageKey;

// role 0: окно обоев, 1: всегда экран блокировки, 2: копия для дока (без роликов)
@interface OWWallView : UIImageView
@property (nonatomic) NSInteger role;
@property (nonatomic, strong) OWBubblesView *bubbles;
@property (nonatomic, copy) NSDictionary *spec;
@property (nonatomic, strong) UIView *dim;
@property (nonatomic, strong) OWMovieView *movie;
@property (nonatomic, strong) UIImageView *photo;   // картинка с перспективой
@property (nonatomic) CGSize canvas;                // её размер в точках, 0 = от размера экрана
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
- (void)layoutSubviews {
    [super layoutSubviews];
    // без картинки с запасом (обои, поставленные старой версией) приходится немного приблизить
    // в альбомной ориентации картинка увеличивается так, чтобы заполнить повёрнутый экран
    CGSize screen = UIScreen.mainScreen.bounds.size;
    CGFloat k = MAX(1, MAX(self.bounds.size.width / MIN(screen.width, screen.height),
                           self.bounds.size.height / MAX(screen.width, screen.height)));
    self.photo.bounds = self.canvas.width > 0 ? CGRectMake(0, 0, self.canvas.width * k, self.canvas.height * k)
        : CGRectMake(0, 0, self.bounds.size.width * 1.192, self.bounds.size.height * 1.192);
    self.photo.center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
}
// Live-обои: вперёд, пока палец удерживается, и обратной перемоткой после отпускания
- (void)play:(NSNotification *)note {
    if (!self.movie) return;
    if (![note.object boolValue]) [self.movie rewind];
    else if (!self.hidden && !self.movie.hidden && self.window) [self.movie start];
}
- (void)reload {
    BOOL lock = self.role == 1 || sOWLockShown;
    BOOL night = OWSystemDark();
    UIImage *image = lock ? sOWLock : sOWHome;
    UIImage *darkImage = lock ? sOWLockDark : sOWHomeDark;
    UIImage *full = lock ? sOWLockFull : sOWHomeFull;
    if (image && night && darkImage) {
        image = darkImage;
        full = lock ? sOWLockDarkFull : sOWHomeDarkFull;
    }
    BOOL tilt = image != nil && (lock ? sOWLockTilt : sOWHomeTilt) && !NSProcessInfo.processInfo.lowPowerModeEnabled;
    self.image = image;
    if (tilt && !self.photo) {
        self.photo = [[UIImageView alloc] initWithFrame:self.bounds];
        self.photo.contentMode = UIViewContentModeScaleAspectFill;
        self.photo.clipsToBounds = YES;
        [self insertSubview:self.photo atIndex:0];
    }
    self.photo.image = tilt ? (full ?: image) : nil;
    self.photo.hidden = !tilt;
    CGFloat pixels = UIScreen.mainScreen.scale;
    self.canvas = tilt && full ? CGSizeMake(full.size.width * full.scale / pixels, full.size.height * full.scale / pixels) : CGSizeZero;
    [self setNeedsLayout];
    OWSetPerspective(self.photo, tilt, !lock);
    BOOL dimmed = sOWDim && night;
    self.dim.hidden = !dimmed;
    // Системные обои тоже затемняются: в окне обоев остаётся один полупрозрачный слой
    self.hidden = image == nil && !(dimmed && self.role == 0);

    NSDictionary *wanted = image ? (lock ? sOWLockBokeh : sOWHomeBokeh) : nil;
    if (wanted != self.spec && ![wanted isEqual:self.spec]) {
        [self.bubbles removeFromSuperview];
        self.bubbles = nil;
        self.spec = wanted;
        if (wanted && self.role != 2) {
            self.bubbles = [[OWBubblesView alloc] initWithFrame:self.bounds spec:wanted];
            // на экранах пузыри живут непрерывно и не появляются заново
            self.bubbles.settled = YES;
            self.bubbles.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [self addSubview:self.bubbles];
        }
    }
    self.bubbles.home = !lock;
    // Ролик нужен только экрану блокировки; на «Домой» он прячется, но не пересоздаётся
    NSString *clip = (self.role != 2 && sOWLock) ? sOWLockLive : nil;
    if (self.movie && !(clip && [self.movie.path isEqualToString:(NSString *)clip])) {
        [self.movie removeFromSuperview];
        self.movie = nil;
    }
    if (clip && !self.movie) {
        self.movie = [[OWMovieView alloc] initWithFrame:self.bounds path:(NSString *)clip];
        self.movie.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:self.movie];
    }
    self.movie.hidden = !lock;
}
@end

// Как в iOS 13: в альбомной ориентации обои поворачиваются вместе со шторкой
// (SBWallpaperController берёт ориентацию у SBCoverSheetPresentationManager).
static BOOL sOWSideways = NO;     // шторка показана боком
// То же для даты и списка. Не сбрасывается, когда шторку убирают: иначе при следующем открытии
// на секунду мелькала бы полная дата
static BOOL sOWDateSideways = NO;
BOOL OWReallyLocked(void);       // Notifications.x
static CGFloat sOWSheetAngle = 0; // её поворот относительно корпуса телефона
static NSHashTable *sOWWallHosts;
static __weak UIView *sOWSheetView;
static __weak UIWindow *sOWSheetWindow;

static CGFloat OWAngle(UIView *view) {
    id<UICoordinateSpace> fixed = UIScreen.mainScreen.fixedCoordinateSpace;
    CGPoint a = [view convertPoint:CGPointZero toCoordinateSpace:fixed];
    CGPoint b = [view convertPoint:CGPointMake(100, 0) toCoordinateSpace:fixed];
    return round(atan2(b.y - a.y, b.x - a.x) / M_PI_2) * M_PI_2;
}

// поворот шторки или экрана блокировки относительно корпуса, если они сейчас боком; иначе 0
CGFloat OWSheetTurn(void) {
    return sOWSideways ? sOWSheetAngle : 0;
}

static void OWPlace(UIView *host, const void *key, NSInteger role) {
    OWWallView *view = objc_getAssociatedObject(host, key);
    if (!view) {
        view = [[OWWallView alloc] initWithFrame:host.bounds role:role];
        view.autoresizingMask = UIViewAutoresizingNone;
        objc_setAssociatedObject(host, key, view, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!sOWWallHosts) sOWWallHosts = [NSHashTable weakObjectsHashTable];
        [sOWWallHosts addObject:host];
    }
    if (view.superview != host) [host addSubview:view];
    CGFloat turn = sOWSideways ? sOWSheetAngle - OWAngle(host) : 0;
    CGSize size = host.bounds.size;
    // стороны меняются местами, только если поворот на четверть оборота
    CGRect bounds = fabs(sin(turn)) > 0.5 ? CGRectMake(0, 0, size.height, size.width) : CGRectMake(0, 0, size.width, size.height);
    CGAffineTransform transform = CGAffineTransformMakeRotation(turn);
    CGPoint center = CGPointMake(CGRectGetMidX(host.bounds), CGRectGetMidY(host.bounds));
    if (!CGAffineTransformEqualToTransform(view.transform, transform)) view.transform = transform;
    if (!CGRectEqualToRect(view.bounds, bounds)) view.bounds = bounds;
    if (!CGPointEqualToPoint(view.center, center)) view.center = center;
}

static void OWRefreshDate(UIView *view, NSInteger depth) {
    if ([NSStringFromClass([view class]) isEqualToString:@"CSProminentSubtitleDateView"]) {
        SEL update = NSSelectorFromString(@"_updateLabel");
        if ([view respondsToSelector:update]) ((void (*)(id, SEL))objc_msgSend)(view, update);
        return;
    }
    if (depth <= 0) return;
    for (UIView *sub in [view.subviews copy]) OWRefreshDate(sub, depth - 1);
}

// ориентация, в которой шторка сейчас откроется, ещё до её раскладки
static BOOL OWSideNow(UIView *sheet) {
    // у iPhone с кнопкой «Домой» экран блокировки всегда портретный
    if (OWReallyLocked()) return NO;
    SEL active = NSSelectorFromString(@"activeInterfaceOrientation");
    UIApplication *app = UIApplication.sharedApplication;
    if ([app respondsToSelector:active])
        return UIInterfaceOrientationIsLandscape(((NSInteger (*)(id, SEL))objc_msgSend)(app, active));
    return sheet.bounds.size.width > sheet.bounds.size.height;
}

// sheet == nil: шторка убрана, всё возвращается в портретное положение
static void OWAim(UIView *sheet) {
    // у убранной шторки окно скрыто: её раскладка не должна поворачивать обои «Домой»
    if (sheet && (!sheet.window || sheet.window.hidden)) return;
    if (sheet) {
        sOWSheetView = sheet;
        sOWSheetWindow = sheet.window;
    }
    CGFloat angle = sheet ? OWAngle(sheet) : 0;
    BOOL sideways = sheet && sheet.bounds.size.width > sheet.bounds.size.height;
    if (sheet && OWSideNow(sheet) != sOWDateSideways) {
        sOWDateSideways = !sOWDateSideways;
        OWRefreshDate(sheet.window, 12);
    }
    if (sideways == sOWSideways && angle == sOWSheetAngle) return;
    sOWSideways = sideways;
    sOWSheetAngle = angle;
    for (UIView *host in sOWWallHosts.allObjects) OWPlace(host, &kOWWindowKey, 0);
}

// 13.4.1 (CSCombinedListViewController): отступ списка считается по listMinY, а при новом открытии
// список стоит наверху
static void OWList(id sheet, NSString *action) {
    id target = sheet;
    for (NSString *step in @[@"mainPageContentViewController", @"combinedListViewController"]) {
        SEL next = NSSelectorFromString(step);
        if (![target respondsToSelector:next]) return;
        target = ((id (*)(id, SEL))objc_msgSend)(target, next);
    }
    SEL selector = NSSelectorFromString(action);
    if ([target respondsToSelector:selector]) ((void (*)(id, SEL))objc_msgSend)(target, selector);
}

// Переворот с одного бока на другой не меняет размеров, и раскладка шторки не вызывается
static void OWWatchTurns(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [NSNotificationCenter.defaultCenter addObserverForName:UIDeviceOrientationDidChangeNotification object:nil
            queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            if (!sOWSideways) return;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (sOWSideways) OWAim(sOWSheetView);
            });
        }];
    });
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

// Копии обоев, которые экран блокировки сдвигает при разблокировке. С ними все обои
// сохраняют системный переход шторки: размытие, пока палец не отпущен.
static void OWCoverEffect(UIView *effect) {
    if (![effect.window isKindOfClass:NSClassFromString(@"SBCoverSheetWindow")]) return;
    CGSize screen = UIScreen.mainScreen.bounds.size;
    CGSize have = effect.bounds.size;
    if (fabs(have.width - screen.width) > 1 || fabs(have.height - screen.height) > 1) return;
    UIView *host = effect;
    for (UIView *sub in effect.subviews) {
        if ([NSStringFromClass([sub class]) isEqualToString:@"LSRStillCoverView"]) host = sub;
    }
    OWWallView *view = objc_getAssociatedObject(effect, &kOWCoverKey);
    if (!view) {
        view = [[OWWallView alloc] initWithFrame:host.bounds role:1];
        objc_setAssociatedObject(effect, &kOWCoverKey, view, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        sOWCovers++;
    }
    if (view.superview != host) [host addSubview:view];
    if (!CGRectEqualToRect(view.frame, host.bounds)) view.frame = host.bounds;
}

// ---------- Раскладка и значки для миниатюры в «Настройках» ----------
// Значки рисует сам SpringBoard, поэтому в миниатюре есть всё, включая веб-ярлыки.
typedef struct { CGSize size; CGFloat scale; CGFloat continuousCornerRadius; } OWIconImageInfo;

static id OWSend(id target, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    return [target respondsToSelector:selector] ? ((id (*)(id, SEL))objc_msgSend)(target, selector) : nil;
}

static id OWSendObject(id target, NSString *name, id argument) {
    SEL selector = NSSelectorFromString(name);
    return [target respondsToSelector:selector] ? ((id (*)(id, SEL, id))objc_msgSend)(target, selector, argument) : nil;
}

NSString *OWItemIdentifier(id item);

// Идентификаторы значков первой страницы, дока и папок на них
static void OWCollect(id items, NSMutableArray *out, BOOL folders) {
    if (![items isKindOfClass:NSArray.class]) return;
    for (id item in (NSArray *)items) {
        if ([item isKindOfClass:NSString.class]) {
            [out addObject:item];
        } else if (folders && [item isKindOfClass:NSDictionary.class]) {
            id lists = ((NSDictionary *)item)[@"iconLists"];
            if ([lists isKindOfClass:NSArray.class]) {
                for (id list in (NSArray *)lists) {
                    if (![list isKindOfClass:NSArray.class] || ![(NSArray *)list count]) continue;
                    OWCollect(list, out, NO);
                    break;
                }
            }
            NSString *identifier = OWItemIdentifier(item);
            if (identifier) [out addObject:identifier];
        } else if ([item isKindOfClass:NSDictionary.class]) {
            NSString *identifier = OWItemIdentifier(item);
            if (identifier) [out addObject:identifier];
        }
    }
}

static NSInteger OWExportIcons(NSDictionary *state) {
    id controller = OWSend(NSClassFromString(@"SBIconController"), @"sharedInstance");
    id model = OWSend(controller, @"model") ?: OWSend(OWSend(controller, @"iconManager"), @"iconModel");
    if (!model) return 0;
    NSMutableArray *wanted = [NSMutableArray array];
    id lists = state[@"iconLists"];
    if ([lists isKindOfClass:NSArray.class] && [(NSArray *)lists count]) OWCollect(((NSArray *)lists)[0], wanted, YES);
    OWCollect(state[@"buttonBar"], wanted, YES);
    NSString *dir = [kOWDir stringByAppendingPathComponent:@"Icons"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSMutableDictionary *names = [NSMutableDictionary dictionary];
    OWIconImageInfo info = { CGSizeMake(60, 60), UIScreen.mainScreen.scale, 13.5 };
    SEL draw = NSSelectorFromString(@"iconImageWithInfo:");
    for (NSString *identifier in wanted) {
        @try {
            id icon = OWSendObject(model, @"expectedIconForDisplayIdentifier:", identifier)
                ?: OWSendObject(model, @"applicationIconForBundleIdentifier:", identifier)
                ?: OWSendObject(model, @"leafIconForIdentifier:", identifier);
            if (![icon respondsToSelector:draw]) continue;
            UIImage *image = ((UIImage *(*)(id, SEL, OWIconImageInfo))objc_msgSend)(icon, draw, info);
            NSData *png = image ? UIImagePNGRepresentation(image) : nil;
            NSString *file = [[identifier stringByReplacingOccurrencesOfString:@"/" withString:@"_"] stringByAppendingPathExtension:@"png"];
            if (![png writeToFile:[dir stringByAppendingPathComponent:file] atomically:YES]) continue;
            id name = OWSend(icon, @"displayName");
            names[identifier] = [name isKindOfClass:NSString.class] ? name : @"";
        } @catch (NSException *e) {
        }
    }
    // Значки первой страницы по порядку: для записей раскладки необычного вида
    @try {
        id pages = OWSend(OWSend(model, @"rootFolder"), @"lists");
        id page = [pages isKindOfClass:NSArray.class] && [(NSArray *)pages count] ? OWSend(((NSArray *)pages)[0], @"icons") : nil;
        NSUInteger count = [page isKindOfClass:NSArray.class] ? MIN([(NSArray *)page count], (NSUInteger)24) : 0;
        for (NSUInteger i = 0; i < count; i++) {
            id icon = ((NSArray *)page)[i];
            if (![icon respondsToSelector:draw]) continue;
            UIImage *image = ((UIImage *(*)(id, SEL, OWIconImageInfo))objc_msgSend)(icon, draw, info);
            NSData *png = image ? UIImagePNGRepresentation(image) : nil;
            NSString *key = [NSString stringWithFormat:@"@page%lu", (unsigned long)i];
            if (![png writeToFile:[dir stringByAppendingPathComponent:[key stringByAppendingPathExtension:@"png"]] atomically:YES]) continue;
            id name = OWSend(icon, @"displayName");
            names[key] = [name isKindOfClass:NSString.class] ? name : @"";
        }
    } @catch (NSException *e) {
    }
    if (names.count) [names writeToFile:[kOWDir stringByAppendingPathComponent:@"Icons.plist"] atomically:YES];
    return names.count;
}

static void OWCopyIcons(BOOL force) {
    NSData *data = [NSData dataWithContentsOfFile:@"/var/mobile/Library/SpringBoard/IconState.plist"];
    if (!data) return;
    [NSFileManager.defaultManager createDirectoryAtPath:kOWDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *copy = [kOWDir stringByAppendingPathComponent:@"IconState.plist"];
    NSData *old = [NSData dataWithContentsOfFile:copy];
    BOOL same = old && [data isEqualToData:old];
    [data writeToFile:copy atomically:YES];
    // Значки перерисовываются только после изменения раскладки
    if (!sOWReady || (!force && same && sOWIcons > 0)) return;
    id state = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL];
    if ([state isKindOfClass:NSDictionary.class]) sOWIcons = OWExportIcons(state);
}

// ---------- Отчёт: что на самом деле есть в SpringBoard ----------
static void OWDumpView(UIView *view, NSInteger depth, NSMutableString *out) {
    if (out.length > 14000 || depth > 6) return;
    [out appendFormat:@"%*s%@ %.0fx%.0f%@\n", (int)depth * 1, "", NSStringFromClass([view class]),
        view.bounds.size.width, view.bounds.size.height, view.hidden ? @" hidden" : @""];
    for (UIView *sub in view.subviews) OWDumpView(sub, depth + 1, out);
}

NSString *OWNotificationsReport(void);
NSString *OWPlayerReport(void);
NSString *OWCameraReport(void);
NSString *OWPhoneReport(void);   // Phone.x
NSString *OWSearchSummary(void);  // Search.x

static void OWWriteReport(void) {
    sOWReady = YES;
    OWCopyIcons(YES);
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"OW15 3.6 SB, iOS %@\n", UIDevice.currentDevice.systemVersion];
    [out appendFormat:@"lockImg=%d homeImg=%d lockShown=%d\n", sOWLock != nil, sOWHome != nil, sOWLockShown];
    [out appendFormat:@"dim=%d night=%d bubblesLock=%d bubblesHome=%d\n", sOWDim, OWSystemDark(), sOWLockBokeh != nil, sOWHomeBokeh != nil];
    [out appendFormat:@"tiltLock=%d tiltHome=%d icons=%ld\n", sOWLockTilt, sOWHomeTilt, (long)sOWIcons];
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
    [out appendString:OWNotificationsReport()];
    [out appendString:OWPlayerReport()];
    [out appendString:OWCameraReport()];
    [out appendString:OWPhoneReport()];
    [out appendString:OWSearchSummary()];
    [out appendString:OWPullReport()];
    [out writeToFile:[kOWDir stringByAppendingPathComponent:@"status.txt"] atomically:YES
            encoding:NSUTF8StringEncoding error:nil];
}

static NSString *OWReadText(NSString *name) {
    return [NSString stringWithContentsOfFile:[kOWDir stringByAppendingPathComponent:name] encoding:NSUTF8StringEncoding error:nil];
}

// Экран звонка работает в песочнице и не читает папку твика: уменьшенная копия обоев передаётся
// через общий домен настроек (его читает InCallService)
static void OWPublishCall(UIImage *image, NSString *key) {
    NSData *data = nil;
    if (image && image.size.width > 0) {
        CGFloat scale = MIN(1.0, 360.0 / image.size.width);
        CGSize size = CGSizeMake(floor(image.size.width * scale), floor(image.size.height * scale));
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
        UIImage *small = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            [image drawInRect:CGRectMake(0, 0, size.width, size.height)];
        }];
        data = UIImageJPEGRepresentation(small, 0.7);
    }
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)data, CFSTR("com.local.oldwallpaper15.call"));
    CFPreferencesAppSynchronize(CFSTR("com.local.oldwallpaper15.call"));
    // собственный домен InCallService приложение читает всегда, даже из песочницы
    NSString *own = [@"OW15" stringByAppendingString:key];
    CFPreferencesSetAppValue((__bridge CFStringRef)own, (__bridge CFPropertyListRef)data, CFSTR("com.apple.InCallService"));
    CFPreferencesAppSynchronize(CFSTR("com.apple.InCallService"));
    // Safari читает обои из своего домена
    CFPreferencesSetAppValue((__bridge CFStringRef)own, (__bridge CFPropertyListRef)data, CFSTR("com.apple.mobilesafari"));
    CFPreferencesAppSynchronize(CFSTR("com.apple.mobilesafari"));
}

// тему системы знает только SpringBoard: экран звонка сам всегда тёмный и читать системную настройку
// из песочницы не может, поэтому текущая тема передаётся ему так же, как и обои
static void OWPublishStyle(BOOL dark) {
    CFPreferencesSetAppValue(CFSTR("OW15Style"), dark ? CFSTR("dark") : CFSTR("light"), CFSTR("com.apple.InCallService"));
    CFPreferencesAppSynchronize(CFSTR("com.apple.InCallService"));
    CFPreferencesSetAppValue(CFSTR("OW15Style"), dark ? CFSTR("dark") : CFSTR("light"), CFSTR("com.apple.mobilesafari"));
    CFPreferencesAppSynchronize(CFSTR("com.apple.mobilesafari"));
}

static void OWWatchStyle(void) {
    static dispatch_source_t timer;
    if (timer) return;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC, NSEC_PER_SEC);
    __block int last = -1;
    dispatch_source_set_event_handler(timer, ^{
        int dark = OWSystemDark();
        if (dark != last) { last = dark; OWPublishStyle(dark); }
    });
    dispatch_resume(timer);
}

static void OWReload(void) {
    OWCopyIcons(NO);
    sOWLockTilt = [NSFileManager.defaultManager fileExistsAtPath:[kOWDir stringByAppendingPathComponent:@"Lock.perspective"]];
    sOWHomeTilt = [NSFileManager.defaultManager fileExistsAtPath:[kOWDir stringByAppendingPathComponent:@"Home.perspective"]];
    sOWDim = [NSFileManager.defaultManager fileExistsAtPath:[kOWDir stringByAppendingPathComponent:@"Dim"]];
    sOWLockDark = [UIImage imageWithContentsOfFile:[kOWDir stringByAppendingPathComponent:@"LockDark.jpg"]];
    sOWHomeDark = [UIImage imageWithContentsOfFile:[kOWDir stringByAppendingPathComponent:@"HomeDark.jpg"]];
    sOWLockLive = OWReadText(@"Lock.live");
    sOWHomeLive = OWReadText(@"Home.live");
    sOWLockBokeh = [NSDictionary dictionaryWithContentsOfFile:[kOWDir stringByAppendingPathComponent:@"Lock.bokeh"]];
    sOWHomeBokeh = [NSDictionary dictionaryWithContentsOfFile:[kOWDir stringByAppendingPathComponent:@"Home.bokeh"]];
    sOWLockFull = [UIImage imageWithContentsOfFile:[kOWDir stringByAppendingPathComponent:@"Lock.full.jpg"]];
    sOWHomeFull = [UIImage imageWithContentsOfFile:[kOWDir stringByAppendingPathComponent:@"Home.full.jpg"]];
    sOWLockDarkFull = [UIImage imageWithContentsOfFile:[kOWDir stringByAppendingPathComponent:@"LockDark.full.jpg"]];
    sOWHomeDarkFull = [UIImage imageWithContentsOfFile:[kOWDir stringByAppendingPathComponent:@"HomeDark.full.jpg"]];
    sOWNight = OWSystemDark();
    sOWLock = [UIImage imageWithContentsOfFile:[kOWDir stringByAppendingPathComponent:@"Lock.jpg"]];
    sOWHome = [UIImage imageWithContentsOfFile:[kOWDir stringByAppendingPathComponent:@"Home.jpg"]];
    OWPublishCall(sOWLock, @"Lock");
    OWPublishCall(sOWHome, @"Home");
    OWPublishCall(sOWLockDark, @"LockDark");
    OWPublishCall(sOWHomeDark, @"HomeDark");
    OWWatchStyle();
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

static void OWIconsRequested(CFNotificationCenterRef center, void *observer, CFStringRef name,
                             const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        sOWReady = YES;
        OWCopyIcons(NO);
    });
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
    if (!lock) {
        sOWReady = YES;
        OWCopyIcons(NO);
    }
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
// Сбрасывает таймер гашения экрана блокировки
static void OWResetIdle(void) {
    Class cls = NSClassFromString(@"SBIdleTimerGlobalCoordinator");
    SEL shared = NSSelectorFromString(@"sharedInstance"), reset = NSSelectorFromString(@"resetIdleTimerForReason:");
    if (![cls respondsToSelector:shared]) return;
    id coordinator = ((id (*)(id, SEL))objc_msgSend)(cls, shared);
    if ([coordinator respondsToSelector:reset]) ((void (*)(id, SEL, id))objc_msgSend)(coordinator, reset, @"OldWallpaper15");
}

@interface OWPressTarget : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, strong) NSTimer *awake;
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
// Экран не гаснет, пока палец удерживается и пока ролик не отмотался назад
- (void)keepAwake {
    OWResetIdle();
    if (self.awake) return;
    self.awake = [NSTimer timerWithTimeInterval:0.5 target:self selector:@selector(awakeTick) userInfo:nil repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:self.awake forMode:NSRunLoopCommonModes];
}
- (void)awakeTick {
    if (sOWLockShown && OWMoviesBusy()) {
        OWResetIdle();
        return;
    }
    [self.awake invalidate];
    self.awake = nil;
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
    [self keepAwake];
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

// ---------- Значок «Календаря» из iOS 13.4.1 ----------
// Размеры и шрифты из прошивки (CoreUIKit, CUIKIconDrawingObject, значок экрана «Домой» на SE):
// холст 60 pt; день недели полностью, 11 pt Medium, красный, базовая линия 16,5 pt, поля по 6 pt,
// межбуквенный интервал до -0,2 и шрифт до 0,75 прежде чем писать сокращённо; число 39,5 pt Thin
// (системный шрифт с градацией 2), чёрное, базовая линия на 33,5 pt ниже.
typedef struct { CGSize size; CGFloat scale; CGFloat continuousCornerRadius; } OWIconInfo;

static UIFont *OWGraded(UIFont *font) {
    static CTFontRef (*graded)(CTFontRef, int);
    static dispatch_once_t once;
    dispatch_once(&once, ^{ graded = (CTFontRef (*)(CTFontRef, int))dlsym(RTLD_DEFAULT, "CTFontCreateCopyOfSystemUIFontWithGrade"); });
    if (!graded) return font;
    CTFontRef copy = graded((__bridge CTFontRef)font, 2);
    return copy ? (__bridge_transfer UIFont *)copy : font;
}

static UIImage *OWCalendarIcon(UIImage *mask) {
    if (![mask isKindOfClass:UIImage.class] || mask.size.width < 20) return mask;
    NSDate *now = NSDate.date;
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = NSLocale.currentLocale;
    formatter.dateFormat = @"cccc";
    NSString *name = [formatter stringFromDate:now];
    formatter.dateFormat = @"ccc";
    NSString *brief = [formatter stringFromDate:now];
    NSString *number = [NSString stringWithFormat:@"%ld",
        (long)[NSCalendar.currentCalendar component:NSCalendarUnitDay fromDate:now]];

    CGFloat room = 60 - 2 * 6;
    __block CGFloat size = 11;
    __block CGFloat kern = 0;
    UIColor *red = [UIColor colorWithRed:1 green:59 / 255.0 blue:48 / 255.0 alpha:1];
    NSDictionary *(^style)(void) = ^NSDictionary *{
        return @{ NSFontAttributeName: [UIFont systemFontOfSize:size weight:UIFontWeightMedium],
                  NSForegroundColorAttributeName: red, NSKernAttributeName: @(kern) };
    };
    while ([name sizeWithAttributes:style()].width > room && kern > -0.19) kern -= 0.1;
    CGFloat width = [name sizeWithAttributes:style()].width;
    if (width > room) {
        if (room / width >= 0.75) {
            size = 11 * room / width;
        } else {
            name = brief;
            kern = 0;
        }
    }
    NSDictionary *nameStyle = style();
    UIFont *nameFont = nameStyle[NSFontAttributeName];
    UIFont *numberFont = OWGraded([UIFont systemFontOfSize:39.5 weight:UIFontWeightThin]);
    NSDictionary *numberStyle = @{ NSFontAttributeName: numberFont, NSForegroundColorAttributeName: UIColor.blackColor };

    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = mask.scale;
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:mask.size format:format];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextRef ctx = context.CGContext;
        CGContextSaveGState(ctx);
        CGContextScaleCTM(ctx, mask.size.width / 60, mask.size.height / 60);
        [UIColor.whiteColor setFill];
        UIRectFill(CGRectMake(0, 0, 60, 60));
        CGSize nameSize = [name sizeWithAttributes:nameStyle];
        [name drawAtPoint:CGPointMake((60 - nameSize.width) / 2, 16.5 - nameFont.ascender) withAttributes:nameStyle];
        CGFloat x = ceil(60 - [number sizeWithAttributes:numberStyle].width) * 0.5;
        if ([number isEqualToString:@"21"] || [number isEqualToString:@"31"]) x += 1 / mask.scale;
        if ([number isEqualToString:@"4"] || [number isEqualToString:@"14"]) x -= 1 / mask.scale;
        [number drawAtPoint:CGPointMake(x, 16.5 + 33.5 - numberFont.ascender) withAttributes:numberStyle];
        CGContextRestoreGState(ctx);
        // форма значка берётся с картинки системы
        [mask drawInRect:CGRectMake(0, 0, mask.size.width, mask.size.height) blendMode:kCGBlendModeDestinationIn alpha:1];
    }];
}

// то же для «Поиска» (Search.x): его слои с картинкой календаря перерисовываются так же, как значок на экране «Домой»
UIImage *OWCalendarIconPublic(UIImage *mask) {
    return OWCalendarIcon(mask);
}

// ---------- Значки системных приложений из iOS 13.4.1 ----------
// Картинки лежат в /var/jb/Library/OldWallpaper15/Home/Icons/<bundle id>@2x.png (их достаёт scripts/wallpapers.sh
// из прошивки). «Календарь» (число на значке) и «Часы» (живые стрелки) рисуются отдельно.
static UIImage *OWOldIcon(id icon, id image) {
    if (![image isKindOfClass:UIImage.class] || ((UIImage *)image).size.width < 20) return image;
    UIImage *mask = image;
    NSString *bundle = OWSend(icon, @"applicationBundleID");
    if (![bundle isKindOfClass:NSString.class] || !bundle.length) return image;
    if ([bundle isEqualToString:@"com.apple.mobilecal"] || [bundle isEqualToString:@"com.apple.mobiletimer"]) return image;
    static NSMutableDictionary *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    id old;
    @synchronized (cache) {
        old = cache[bundle];
        if (!old) {
            NSString *path = [NSString stringWithFormat:@"/var/jb/Library/OldWallpaper15/Home/Icons/%@@2x.png", bundle];
            if (![NSFileManager.defaultManager fileExistsAtPath:path] && [bundle isEqualToString:@"com.apple.Maps"])
                path = @"/var/jb/Library/OldWallpaper15/Home/Maps@2x.png";
            old = [UIImage imageWithContentsOfFile:path] ?: NSNull.null;
            cache[bundle] = old;
        }
    }
    if (![old isKindOfClass:UIImage.class]) return image;
    UIImage *picture = old;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = mask.scale;
    format.opaque = NO;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:mask.size format:format]
        imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGRect all = CGRectMake(0, 0, mask.size.width, mask.size.height);
        [picture drawInRect:all];
        // форма значка берётся с картинки системы
        [mask drawInRect:all blendMode:kCGBlendModeDestinationIn alpha:1];
    }];
}

%group OWSpringBoard

%hook SBApplicationIcon
- (id)unmaskedIconImageWithInfo:(OWIconInfo)info {
    return OWOldIcon(self, %orig);
}
- (id)generateIconImageWithInfo:(OWIconInfo)info {
    return OWOldIcon(self, %orig);
}
%end

// ---------- Значок камеры под экраном блокировки из iOS 13.4.1 ----------
// CSPageControl прошивки: картинка SBCameraPageIndicator, окрашенная в цвет точек —
// белый у текущей страницы и белый с непрозрачностью 0,45 у остальных.
%hook CSPageControl
- (id)_cameraIndicator {
    id original = %orig;
    if (![original isKindOfClass:UIImage.class]) return original;
    static UIImage *camera;
    if (!camera) camera = [[UIImage imageWithContentsOfFile:
        @"/var/jb/Library/OldWallpaper15/Home/SBCameraPageIndicator@2x.png"]
        imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    return camera ?: original;
}
- (id)_currentPageIndicatorColor {
    id original = %orig;
    return [original isKindOfClass:UIColor.class] ? UIColor.whiteColor : original;
}
- (id)_pageIndicatorColor {
    id original = %orig;
    return [original isKindOfClass:UIColor.class] ? [UIColor colorWithWhite:1 alpha:0.45] : original;
}
%end

%hook SBHCalendarApplicationIcon
- (id)unmaskedIconImageWithInfo:(OWIconInfo)info {
    return OWCalendarIcon(%orig);
}
- (id)generateIconImageWithInfo:(OWIconInfo)info {
    return OWCalendarIcon(%orig);
}
%end

// поставщик картинки календаря: «Поиск» и другие места могут спросить его напрямую, мимо значка; без этого
// на экране оказываются сразу две картинки (системная с «FRI» и наша с «Friday»)
%hook SBCalendarIconImageProvider
- (id)unmaskedIconImageWithInfo:(OWIconInfo)info {
    return OWCalendarIcon(%orig);
}
- (id)iconImageWithInfo:(OWIconInfo)info {
    return OWCalendarIcon(%orig);
}
%end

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

// ---------- Параллакс значков iOS 17 выключен: при наклоне двигаются только обои ----------
%hook SBHIconManager
- (BOOL)_shouldParallaxInIconLocation:(id)location {
    return NO;
}
// в iOS 13 нет виджетов на страницах значков, значит и кнопки «+»
- (BOOL)showsAddWidgetButtonWhileEditing {
    return NO;
}
%end

%hook SBRootFolderView
// скрытие рабочих столов появилось в iOS 14: нажатие на точки в режиме редактирования ничего не открывает
- (void)pageControlDidReceiveButtonTap:(id)control {
    if (((BOOL (*)(id, SEL))objc_msgSend)(self, @selector(isEditing))) return;
    %orig;
}
- (BOOL)showsAddWidgetButton {
    return NO;
}
- (void)setShowsAddWidgetButton:(BOOL)shows {
    %orig(NO);
}
- (void)setShowsAddWidgetButton:(BOOL)shows animated:(BOOL)animated {
    %orig(NO, animated);
}
%end

// ---------- Точки страниц: без овальной подложки ----------
// Подложку и нажатие в iOS 17 включает режим «кнопки» у точек.
// Овал на время касания рисует сама UIPageControl (iOS 14+): стиль «минимальный» его не имеет,
// а протягивания пальцем по точкам в iOS 13 не было.
%hook SBIconListPageControl
- (void)setActsAsButton:(BOOL)acts {
    %orig(NO);
}
- (void)setBackgroundStyle:(long long)style {
    %orig(2);
}
- (void)setAllowsContinuousInteraction:(BOOL)allows {
    %orig(NO);
}
- (void)didMoveToWindow {
    %orig;
    UIPageControl *dots = (UIPageControl *)self;
    dots.backgroundStyle = UIPageControlBackgroundStyleMinimal;
    dots.allowsContinuousInteraction = NO;
}
%end

// ---------- Разметка 4,7″ из iOS 13.4.1 ----------
// Значки на страницах: верхний ряд на 28 pt (в iOS 17 — на 30).
%hook SBIconListGridLayoutConfiguration
- (UIEdgeInsets)portraitLayoutInsets {
    UIEdgeInsets insets = %orig;
    if (UIScreen.mainScreen.bounds.size.height < 812 && fabs(insets.top - 30) < 0.5 && fabs(insets.bottom - 137) < 0.5) {
        insets.top = 28;
        insets.bottom = 139;
    }
    return insets;
}
%end

// Док: подложка высотой 92 pt от нижнего края, значки — с отступом 16 pt сверху и снизу.
%hook SBDockView
- (void)layoutSubviews {
    %orig;
    UIView *dock = (UIView *)self;
    CGSize screen = UIScreen.mainScreen.bounds.size;
    if (screen.height >= 812 || screen.width >= screen.height) return;
    CGFloat top = dock.bounds.size.height - 92;
    id back = OWSend(self, @"backgroundView");
    if ([back isKindOfClass:UIView.class] && [back superview] == dock) {
        CGRect frame = [(UIView *)back frame];
        frame.size.height = CGRectGetMaxY(frame) - top;
        frame.origin.y = top;
        [(UIView *)back setFrame:frame];
    }
    Class lists = NSClassFromString(@"SBIconListView"), icons = NSClassFromString(@"SBIconView");
    for (UIView *list in dock.subviews) {
        if (!lists || ![list isKindOfClass:lists]) continue;
        CGRect frame = list.frame;
        frame.origin.y = top;
        frame.size.height = 92;
        list.frame = frame;
        [list layoutIfNeeded];
        for (UIView *icon in list.subviews) {
            if (![icon isKindOfClass:icons]) continue;
            frame.origin.y = top + 16 - (icon.center.y - icon.bounds.size.height / 2);
            list.frame = frame;
            break;
        }
    }
}
%end

// ---------- Haptic Touch и редактирование экрана «Домой» ----------
// Времена не меняются: в 13.4.1 и 17.4.1 они совпадают. Меню открывается через 0,4 с (в медленном
// режиме 0,5 с, -[_UILongPressClickInteractionDriver clickDownDuration]); если держать дальше, через
// 1,4 с значок поднимается (+[SBIconView _defaultDragInteractionLiftDelay]), меню закрывается и
// начинается редактирование. Поэтому остаётся системное поведение.
%hook SBIconView
// Значок удаления в режиме редактирования: тип 0 — SBXCloseBoxView (крестик, как у приложений
// iOS 13), тип 1 — SBMinusCloseBoxView («минус» iOS 17).
- (long long)_closeBoxType {
    return 0;
}
%end

// удержание пустого места на экране «Домой» редактирование не начинает: его отдельный
// распознаватель снимается, остаётся удержание самого значка
%hook SBIconController
- (void)_configureEditingGestureRecognizers {
    %orig;
    Ivar ivar = class_getInstanceVariable(object_getClass(self), "_longPressToEditGestureRecognizer");
    if (!ivar) return;
    UIGestureRecognizer *press = object_getIvar(self, ivar);
    press.enabled = NO;
    [press.view removeGestureRecognizer:press];
}
// касание пустого места из редактирования не выводит: в 13.4.1 такого обработчика нет (выход —
// кнопка «Домой»), он появился позже
- (void)_handleEditingGesture:(UIGestureRecognizer *)gesture {
    if ([gesture isKindOfClass:UITapGestureRecognizer.class]) return;
    %orig;
}
%end

// сама картинка крестика — из SpringBoardHome iOS 13.4.1
%hook SBXCloseBoxView
- (UIImage *)defaultContentImage {
    UIImage *image = %orig;
    static UIImage *old;
    if (!old) old = [UIImage imageWithContentsOfFile:@"/var/jb/Library/OldWallpaper15/Home/IconCloseBoxX@2x.png"];
    return old ? [old imageWithRenderingMode:image.renderingMode] : image;
}
%end

%hook SBFolderView
- (BOOL)isParallaxEnabled {
    return NO;
}
%end

%hook UIView
- (void)addMotionEffect:(UIMotionEffect *)effect {
    const char *name = object_getClassName(self);
    if (name && !strncmp(name, "SB", 2) && (strstr(name, "Icon") || strstr(name, "Folder") || strstr(name, "Dock") || strstr(name, "HomeScreen"))) return;
    %orig;
}
%end

%hook CSCoverSheetViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    BOOL sideways = OWSideNow(self.view);
    if (sideways != sOWDateSideways) {
        sOWDateSideways = sideways;
        OWRefreshDate(self.view.window ?: sOWSheetWindow ?: self.view, 12);
    }
    OWList(self, @"_updateListViewContentInset");
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    sOWAppear++;
    OWShow(YES);
    OWAddPress(self.view);
    OWAim(self.view);
    OWList(self, @"_updateListViewContentInset");
    OWWatchTurns();
}
- (void)viewDidLayoutSubviews {
    %orig;
    OWAim(self.view);
    // отступ списка мог быть посчитан до поворота: считаем заново, когда listMinY изменился
    static double last = 0;
    SEL top = NSSelectorFromString(@"listMinY");
    if (![(id)self respondsToSelector:top]) return;
    double now = ((double (*)(id, SEL))objc_msgSend)(self, top);
    if (now == last) return;
    last = now;
    dispatch_async(dispatch_get_main_queue(), ^{ OWList(self, @"_updateListViewContentInset"); });
}
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    OWAim(nil);
    OWList(self, @"resetContentOffset");
}
// -[CSCoverSheetViewController listMinY] из 13.4.1 для 4,7″ — верх уведомлений и плеера.
// Портрет: базовая линия часов 140 + до даты 36 + от даты до списка 29. Боком: 71.
- (double)listMinY {
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return %orig;
    CGSize screen = UIScreen.mainScreen.bounds.size;
    if (MIN(screen.width, screen.height) != 375 || MAX(screen.width, screen.height) != 667) return %orig;
    // шторка, уже разложенная боком, боковая и тогда, когда OWSideNow отвечает «нет»: иначе плеер
    // остаётся на портретной высоте
    UIView *sheet = ((UIViewController *)self).viewIfLoaded;
    BOOL laidSideways = sheet.window && sheet.bounds.size.width > sheet.bounds.size.height;
    return laidSideways || OWSideNow(sheet) ? 71 : 140 + 36 + 29;
}
- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    sOWDisappear++;
    OWShow(NO);
}
%end

// При свайпе к камере система кладёт на сдвигающуюся страницу свою копию обоев.
// Накрываем её своей, чтобы системные обои не мелькали.
static void OWCoverPage(UIView *effect) {
    if (![effect isKindOfClass:UIView.class] || !sOWLock) return;
    OWWallView *view = objc_getAssociatedObject(effect, &kOWPageKey);
    if (!view) {
        view = [[OWWallView alloc] initWithFrame:effect.bounds role:1];
        objc_setAssociatedObject(effect, &kOWPageKey, view, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        sOWCovers++;
    }
    if (view.superview != effect) [effect addSubview:view];
    if (!CGRectEqualToRect(view.frame, effect.bounds)) view.frame = effect.bounds;
}

// Дата как в iOS 13.4.1 (SBFLockScreenDateSubtitleDateView): боком или при очень крупном шрифте
// пишется по шаблону «EEEMMMd». Полную строку «EEEE, MMMM d» выводит LockScreenRestore.
%hook NSDateFormatter
- (NSString *)stringFromDate:(NSDate *)date {
    NSDateFormatter *own = (NSDateFormatter *)self;
    if (![own.dateFormat isEqualToString:@"EEEE, MMMM d"]) return %orig;
    BOOL large = UIContentSizeCategoryCompareToCategory(UIApplication.sharedApplication.preferredContentSizeCategory,
        UIContentSizeCategoryExtraExtraExtraLarge) != NSOrderedAscending;
    if (!sOWDateSideways && !large) return %orig;
    NSDateFormatter *compact = [NSDateFormatter new];
    compact.locale = own.locale;
    compact.timeZone = own.timeZone;
    compact.dateFormat = [NSDateFormatter dateFormatFromTemplate:@"EEEMMMd" options:0 locale:own.locale];
    return [compact stringFromDate:date];
}
%end

%hook CSCoverSheetView
- (void)setWallpaperEffectView:(UIView *)effect {
    %orig;
    OWCoverPage(effect);
}
- (void)_layoutWallpaperEffectView {
    %orig;
    OWCoverPage([(NSObject *)self valueForKey:@"wallpaperEffectView"]);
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

// LockScreenRestore на телефонах поднимает верхний отступ списка до 205 (портретные 140+36+29), не
// глядя на поворот, и боком плеер с уведомлениями уезжают вниз. Боком возвращаем 71 из 13.4.1.
%group OWListInset
%hook CSCombinedListViewController
- (UIEdgeInsets)_listViewDefaultContentInsets {
    UIEdgeInsets insets = %orig;
    CGSize screen = UIScreen.mainScreen.bounds.size;
    if (MIN(screen.width, screen.height) != 375 || MAX(screen.width, screen.height) != 667) return insets;
    UIView *view = ((UIViewController *)(id)self).viewIfLoaded;
    BOOL laidSideways = view.window && view.bounds.size.width > view.bounds.size.height;
    if (laidSideways || OWSideNow(view)) insets.top = MIN(insets.top, 71);
    return insets;
}
%end
%end

// Вытягивание поиска вниз. В 13.4.1 (и в iOS 12) плашка поиска доходит до высоты шапки (94 pt, SBSearchGesture
// searchHeaderHeight) и дальше не идёт, сколько ни тяни. В iOS 17 прогресс продолжает расти, плашка тянется
// следом, а сверху нарастает размытие экрана. Ограничиваем прогресс единицей.
// Фон поиска как в 13.4.1: SBSearchBackdropView берёт рецепт 14 (SpotlightBackground), а он
// ведёт на CoreMaterial/knowledgeBackground — один и тот же в светлой и тёмной теме.
// Значения из прошивки 13.4.1: размытие 30, насыщенность 1.25, яркость 0.37 {0, 0.13, 0.13, 0}
@interface NSObject (OWSearchMat)
+ (id)materialViewWithRecipeNamed:(NSString *)name inBundle:(NSBundle *)bundle configuration:(long)configuration;
@end

static NSBundle *OWSearchMaterialBundle(void) {
    static NSBundle *bundle;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *dir = @"/var/jb/Library/OldWallpaper15/Materials";
        [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        NSDictionary *recipe = @{
            @"baseMaterial": @{@"materialFiltering": @{
                @"blurAtEnd": @1,
                @"blurRadius": @30,
                @"luminanceAmount": @0.37,
                @"luminanceValues": @[@0, @0.13, @0.13, @0],
                @"saturation": @1.25,
            }},
            @"materialSettingsVersion": @2,
        };
        [recipe writeToFile:[dir stringByAppendingPathComponent:@"owSearchBackdrop.materialrecipe"] atomically:YES];
        [@{@"CFBundleIdentifier": @"com.local.backto13.materials", @"CFBundleName": @"Materials"}
            writeToFile:[dir stringByAppendingPathComponent:@"Info.plist"] atomically:YES];
        bundle = [NSBundle bundleWithPath:dir];
    });
    return bundle;
}

%group OWSearchMaterial
%hook SBSearchBackdropView
- (id)_materialViewForStyle:(long)style {
    id original = %orig;
    NSBundle *bundle = OWSearchMaterialBundle();
    Class cls = NSClassFromString(@"MTMaterialView");
    if (!bundle || ![(id)cls respondsToSelector:@selector(materialViewWithRecipeNamed:inBundle:configuration:)]) return original;
    id view = [(id)cls materialViewWithRecipeNamed:@"owSearchBackdrop" inBundle:bundle configuration:1];
    return view ?: original;
}
%end
%end

%group OWPullDown
// Смещение плашки при вытягивании в iOS 17 берётся не только из прогресса: пока идёт показ, SBRootFolderView
// читает presentationOffset у searchPresenter (он следует за пальцем без предела). Ограничиваем его расстоянием до
// первой строки иконок, на которое плашка сдвигается при прогрессе 1.
static double sOWPullCap = 0;
static NSMutableSet *sOWPullPatched;

static void OWPatchPresenter(id presenter) {
    if (!presenter) return;
    Class cls = object_getClass(presenter);
    if (!sOWPullPatched) sOWPullPatched = [NSMutableSet set];
    NSString *key = NSStringFromClass(cls);
    if ([sOWPullPatched containsObject:key]) return;
    [sOWPullPatched addObject:key];
    SEL sel = NSSelectorFromString(@"presentationOffset");
    Method method = class_getInstanceMethod(cls, sel);
    if (!method) return;
    char *type = method_copyReturnType(method);
    BOOL isDouble = type && type[0] == 'd';
    free(type);
    if (!isDouble) return;
    double (*orig)(id, SEL) = (double (*)(id, SEL))method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^double(id me) {
        double value = orig(me, sel);
        return sOWPullCap > 0 ? MIN(value, sOWPullCap) : value;
    }));
}

static NSString *sOWPullInfo = @"";
static NSString *OWPullReport(void) {
    return [NSString stringWithFormat:@"pulldown: cap=%.1f %@\n", sOWPullCap, sOWPullInfo];
}

// В iOS 17 весь вид поиска (вместе с клавиатурой) едет за пальцем и дальше выдвинутого положения. Выдвинутое
// положение — origin.y = 0, поэтому всё, что ниже, возвращаем на 0.
static void OWPullClamp(UIView *root) {
    NSMutableString *info = [NSMutableString string];
    for (NSString *name in @[@"searchPresentableView", @"searchPulldownWrapperView"]) {
        SEL sel = NSSelectorFromString(name);
        if (![root respondsToSelector:sel]) continue;
        UIView *view = ((UIView *(*)(id, SEL))objc_msgSend)(root, sel);
        if (![view isKindOfClass:UIView.class]) continue;
        [info appendFormat:@"%@ %@ y=%.1f ty=%.1f; ", name, NSStringFromClass(view.class), view.frame.origin.y, view.transform.ty];
        if (![name isEqualToString:@"searchPresentableView"]) continue;
        CGAffineTransform t = view.transform;
        if (t.ty > 0) { t.ty = 0; view.transform = t; }
        CGRect f = view.frame;
        if (f.origin.y > 0) { f.origin.y = 0; view.frame = f; }
    }
    sOWPullInfo = info;
}

%hook SBRootFolderView
- (void)layoutSubviews {
    %orig;
    OWPullClamp((UIView *)self);
}
- (void)setPullDownSearchVisibilityProgress:(double)progress {
    SEL rowSel = NSSelectorFromString(@"_spotlightFirstIconRowOffset");
    if ([(id)self respondsToSelector:rowSel]) {
        double cap = ((double (*)(id, SEL))objc_msgSend)((id)self, rowSel);
        if (cap > 0) sOWPullCap = cap;
    }
    SEL presenterSel = NSSelectorFromString(@"searchPresenter");
    if ([(id)self respondsToSelector:presenterSel])
        OWPatchPresenter(((id (*)(id, SEL))objc_msgSend)((id)self, presenterSel));
    %orig(MIN(progress, 1.0));
    OWPullClamp((UIView *)self);
}
%end
%hook SBRootFolderController
- (void)searchGesture:(id)gesture changedPercentComplete:(double)percent {
    %orig(gesture, MIN(percent, 1.0));
}
%end
// iOS 17.4.1 (SpringBoard.framework): SBIconController получает тот же жест и передаёт
// searchHeaderHeight * percent прозрачному окну Spotlight без ограничения — оно и уезжает за пальцем
%hook SBIconController
- (void)searchGesture:(id)gesture changedPercentComplete:(double)percent {
    %orig(gesture, MIN(percent, 1.0));
}
%end
%hook SBSpotlightTransientOverlayInteractiveGestureTransaction
- (void)updatePresentationWithProgress:(double)progress translation:(double)translation {
    if (progress > 1.0) translation = translation / progress;
    %orig(MIN(progress, 1.0), translation);
}
%end
%end

// Поиск живёт в процессе Spotlight: картинка значка «Календаря» рисуется там тем же классом, что и на экране «Домой»,
// поэтому в Spotlight нужен тот же перехват, иначе остаётся системная картинка с «FRI» и жирной цифрой
%group OWSpotlightCalendar
%hook SBHCalendarApplicationIcon
- (id)unmaskedIconImageWithInfo:(OWIconInfo)info {
    return OWCalendarIcon(%orig);
}
- (id)generateIconImageWithInfo:(OWIconInfo)info {
    return OWCalendarIcon(%orig);
}
%end
%hook SBCalendarIconImageProvider
- (id)unmaskedIconImageWithInfo:(OWIconInfo)info {
    return OWCalendarIcon(%orig);
}
- (id)iconImageWithInfo:(OWIconInfo)info {
    return OWCalendarIcon(%orig);
}
%end
%end

%ctor {
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.Spotlight"]) {
        dlopen("/System/Library/PrivateFrameworks/SpringBoardHome.framework/SpringBoardHome", RTLD_NOW);
        %init(OWSpotlightCalendar);
    }
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
    %init(OWSpringBoard);
    dispatch_async(dispatch_get_main_queue(), ^{
        %init(OWPullDown);
        if (NSClassFromString(@"SBSearchBackdropView")) %init(OWSearchMaterial);
    });
    // после загрузки всех твиков: этот перехват должен оказаться поверх чужого
    dispatch_async(dispatch_get_main_queue(), ^{ %init(OWListInset); });
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, OWChanged,
        CFSTR("com.local.oldwallpaper15/wallpaper"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, OWReportRequested,
        CFSTR("com.local.oldwallpaper15/report"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, OWIconsRequested,
        CFSTR("com.local.oldwallpaper15/icons"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    // В режиме энергосбережения перспектива выключается
    [NSNotificationCenter.defaultCenter addObserverForName:NSProcessInfoPowerStateDidChangeNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            [NSNotificationCenter.defaultCenter postNotificationName:kOWUpdate object:nil];
        }];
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
