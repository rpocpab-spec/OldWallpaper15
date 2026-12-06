// Значки статус-бара в шторке и на экране «Домой», как в iOS 13.4.1. Имена символов в обеих системах
// совпадают, а рисунки разные, поэтому берутся из набора CoreGlyphs самой 13.4.1: он остаётся
// настоящим набором символов, и размер значка система подбирает как обычно.
// Набору при сборке даётся свой идентификатор: по идентификатору com.apple.CoreGlyphs UIKit вместо
// наших файлов отдаёт символы самой системы (проверено в симуляторе, .github/workflows/glyphtest.yml).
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
        for (NSString *file in @[@"Glyphs13.bundle", @"Glyphs13Private.bundle"]) {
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

static id OWStatusIdentifier(NSString *kind, NSString *method) {
    Class item = NSClassFromString(kind);
    SEL selector = NSSelectorFromString(method);
    return [item respondsToSelector:selector] ? ((id (*)(id, SEL))objc_msgSend)(item, selector) : nil;
}

static NSUInteger OWStatusIndex(NSArray *placements, id identifier) {
    SEL selector = NSSelectorFromString(@"identifier");
    for (NSUInteger i = 0; identifier && i < placements.count; i++)
        if ([placements[i] respondsToSelector:selector]
            && [((id (*)(id, SEL))objc_msgSend)(placements[i], selector) isEqual:identifier]) return i;
    return NSNotFound;
}

static id OWMoonInward(id placements) {
    if (![placements isKindOfClass:NSArray.class]) return placements;
    NSUInteger moon = OWStatusIndex(placements, OWStatusIdentifier(@"STUIStatusBarIndicatorQuietModeItem", @"defaultDisplayIdentifier"));
    if (moon == NSNotFound) return placements;
    NSUInteger target = moon;
    for (NSString *kind in @[@"STUIStatusBarBluetoothItem", @"STUIStatusBarIndicatorAlarmItem",
            @"STUIStatusBarIndicatorRotationLockItem", @"STUIStatusBarIndicatorLocationItem",
            @"STUIStatusBarIndicatorAirPlayItem", @"STUIStatusBarIndicatorTTYItem",
            @"STUIStatusBarIndicatorStudentItem", @"STUIStatusBarIndicatorAssistantItem",
            @"STUIStatusBarIndicatorCarPlayItem"]) {
        NSUInteger at = OWStatusIndex(placements, OWStatusIdentifier(kind, @"defaultDisplayIdentifier"));
        if (at < target) target = at;
    }
    if (target == moon) return placements;
    NSMutableArray *result = [placements mutableCopy];
    id placement = result[moon];
    [result removeObjectAtIndex:moon];
    [result insertObject:placement atIndex:target];
    return result;
}

// статус-бар iOS 17 — это классы STUIStatusBar… из SystemStatusUI; прежние классы UIKit оставлены
%group OWStatusSystem

%hook STUIStatusBarIndicatorItem
- (id)imageForUpdate:(id)update {
    return OWStatusImage((id)self, update, %orig);
}
%end

// Луна всегда ближайшая к центру, после будильника, Bluetooth и остальных. Списки идут слева направо.
// На экране блокировки и «Домой» система так и ставит, а в Пункте управления берёт другой список, где
// будильник оказывается левее луны.
%hook STUIStatusBarVisualProvider_LegacyPhone
- (id)orderedDisplayItemPlacementsInRegionWithIdentifier:(id)region {
    return OWMoonInward(%orig);
}
%end

// Луна «Не беспокоить». В 13.4.1 она полупрозрачна (0.3) только при настройке «Беззвучно: только когда
// iPhone заблокирован» и пока телефон разблокирован (_updateQuietModeItem), при «Всегда» непрозрачна.
// В iOS 17 такой настройки нет, «Не беспокоить» действует всегда — значит, луна всегда непрозрачна.
%hook STUIStatusBarIndicatorQuietModeItem
- (id)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    id result = %orig;
    SEL set = NSSelectorFromString(@"setViewAlpha:");
    if ([(NSObject *)displayItem respondsToSelector:set]) ((void (*)(id, SEL, CGFloat))objc_msgSend)(displayItem, set, 1.0);
    return result;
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

#import "OWFeatures.h"

%ctor {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
    if (!OWFeatureOn(@"status")) return;
    %init(OWStatus);
    dlopen("/System/Library/PrivateFrameworks/SystemStatusUI.framework/SystemStatusUI", RTLD_NOW);
    if (NSClassFromString(@"STUIStatusBarIndicatorQuietModeItem")) %init(OWStatusSystem);
}
