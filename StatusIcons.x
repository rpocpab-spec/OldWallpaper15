// Значки статус-бара в шторке и на экране «Домой», как в iOS 13.4.1. Имена символов в обеих системах
// совпадают, а рисунки разные, поэтому берутся из набора CoreGlyphs самой 13.4.1: он остаётся
// настоящим набором символов, и размер значка система подбирает как обычно.
// Геопозиция и VPN в 13.4.1 — готовые картинки из Artwork.bundle (UIKitCore).
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <dlfcn.h>

static NSString *const kOWStatus = @"/var/jb/Library/OldWallpaper15/Status";

static UIImage *OWStatusArt(NSString *name) {
    NSString *path = [kOWStatus stringByAppendingFormat:@"/%@@2x.png", name];
    NSData *data = [NSData dataWithContentsOfFile:path];
    UIImage *image = data ? [UIImage imageWithData:data scale:2] : nil;
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static UIImage *OWStatusGlyph(NSString *name) {
    static NSArray *bundles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *found = [NSMutableArray array];
        for (NSString *file in @[@"CoreGlyphs.bundle", @"CoreGlyphsPrivate.bundle"]) {
            NSBundle *bundle = [NSBundle bundleWithPath:[kOWStatus stringByAppendingPathComponent:file]];
            if (bundle) [found addObject:bundle];
        }
        bundles = found;
    });
    for (NSBundle *bundle in bundles) {
        UIImage *image = [UIImage imageNamed:name inBundle:bundle withConfiguration:nil];
        if (image) return image;
    }
    return nil;
}

static NSString *OWStatusName(id item, NSString *method, id update) {
    SEL selector = NSSelectorFromString(method);
    if (![item respondsToSelector:selector]) return nil;
    id name = ((id (*)(id, SEL, id))objc_msgSend)(item, selector, update);
    return [name isKindOfClass:NSString.class] ? name : nil;
}

static id OWStatusImage(id item, id update, id original) {
    if (!original) return original;
    NSString *symbol = OWStatusName(item, @"systemImageNameForUpdate:", update);
    UIImage *old = nil;
    if ([symbol isEqualToString:@"location.fill"]) old = OWStatusArt(@"Black_Location");
    else if ([symbol isEqualToString:@"location"]) old = OWStatusArt(@"Black_Geofence");
    else if (symbol) old = OWStatusGlyph(symbol);
    else if ([OWStatusName(item, @"imageNameForUpdate:", update) isEqualToString:@"VPN"]) old = OWStatusArt(@"Black_VPN");
    return old ?: original;
}

// Луна «Не беспокоить»: на экране блокировки и в шторке уведомлений непрозрачная, в остальное время
// с непрозрачностью 0.3. Значения 1.0 и 0.3 — из _UIStatusBarIndicatorQuietModeItem 13.4.1, зависимость
// от блокировки — из SpringBoard 13.4.1 (_updateQuietModeItem, режим «Только когда iPhone заблокирован»;
// выбора «Всегда» в iOS 17 нет). Белая луна в открытой шторке — как на iPhone 5s владельца: в коде
// 13.4.1 отдельной проверки шторки в этом методе нет.
static NSMapTable *sOWMoons;   // значок статус-бара → его отображаемый элемент
static BOOL sOWShade;           // шторка или экран блокировки на экране

static BOOL OWStatusLocked(void) {
    Class kind = NSClassFromString(@"SBLockScreenManager");
    SEL shared = NSSelectorFromString(@"sharedInstance"), locked = NSSelectorFromString(@"isUILocked");
    if (![kind respondsToSelector:shared]) return YES;
    id manager = ((id (*)(id, SEL))objc_msgSend)(kind, shared);
    if (![manager respondsToSelector:locked]) return YES;
    return ((BOOL (*)(id, SEL))objc_msgSend)(manager, locked);
}

static void OWStatusMoonAlpha(id displayItem) {
    SEL set = NSSelectorFromString(@"setViewAlpha:");
    if ([displayItem respondsToSelector:set])
        ((void (*)(id, SEL, CGFloat))objc_msgSend)(displayItem, set, (sOWShade || OWStatusLocked()) ? 1.0 : 0.3);
}

static void OWStatusMoons(void) {
    for (id item in sOWMoons.keyEnumerator.allObjects) OWStatusMoonAlpha([sOWMoons objectForKey:item]);
}

static void OWStatusLockChanged(CFNotificationCenterRef center, void *observer, CFStringRef name,
                                const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{ OWStatusMoons(); });
    // состояние блокировки может смениться чуть позже уведомления
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ OWStatusMoons(); });
}

// статус-бар iOS 17 — это классы STUIStatusBar… из SystemStatusUI; прежние классы UIKit оставлены
%group OWStatusSystem

%hook STUIStatusBarIndicatorItem
- (id)imageForUpdate:(id)update {
    return OWStatusImage((id)self, update, %orig);
}
%end

%hook STUIStatusBarIndicatorQuietModeItem
- (id)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    id result = %orig;
    if (displayItem) {
        [sOWMoons setObject:displayItem forKey:(id)self];
        OWStatusMoonAlpha(displayItem);
    }
    return result;
}
%end

%hook CSCoverSheetViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    sOWShade = YES;
    OWStatusMoons();
}
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    sOWShade = NO;
    OWStatusMoons();
}
%end

%end

%group OWStatus

%hook _UIStatusBarIndicatorItem
- (id)imageForUpdate:(id)update {
    return OWStatusImage((id)self, update, %orig);
}
%end

%end

%ctor {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
    %init(OWStatus);
    dlopen("/System/Library/PrivateFrameworks/SystemStatusUI.framework/SystemStatusUI", RTLD_NOW);
    if (NSClassFromString(@"STUIStatusBarIndicatorQuietModeItem")) {
        sOWMoons = [NSMapTable weakToWeakObjectsMapTable];
        %init(OWStatusSystem);
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, OWStatusLockChanged,
            CFSTR("com.apple.springboard.lockstate"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    }
}
