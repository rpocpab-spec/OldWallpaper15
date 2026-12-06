// Переименованные приложения (Ersatz, AppData и т. п.) в поиске показываются под теми же именами,
// что и на экране «Домой». Такие твики меняют имя только внутри SpringBoard, а значки поиска
// создаются в отдельном процессе Spotlight. Поэтому SpringBoard записывает имена, под которыми
// показывает значки, а Spotlight берёт их из этого списка. Сам поиск по буквам идёт по системному
// индексу и этим не меняется.
#import <UIKit/UIKit.h>
#import "OWFeatures.h"
#import <objc/message.h>
#import <dlfcn.h>

static NSString *const kOWNamesDir = @"/var/jb/var/mobile/Library/OldWallpaper15";
static NSString *OWNamesFile(void) { return [kOWNamesDir stringByAppendingPathComponent:@"Names.plist"]; }

#define kOWNamesAsk CFSTR("com.local.oldwallpaper15/names")

static id OWNamesGet(id target, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (![target respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(target, selector);
}

// ==================== SpringBoard ====================

static void OWNamesExport(void) {
    id controller = OWNamesGet(NSClassFromString(@"SBIconController"), @"sharedInstance");
    id model = OWNamesGet(controller, @"model") ?: OWNamesGet(OWNamesGet(controller, @"iconManager"), @"iconModel");
    id icons = OWNamesGet(model, @"leafIcons");
    if ([icons isKindOfClass:NSSet.class]) icons = [(NSSet *)icons allObjects];
    if (![icons isKindOfClass:NSArray.class]) return;
    SEL ask = NSSelectorFromString(@"displayNameForLocation:");
    NSMutableDictionary *names = [NSMutableDictionary dictionary];
    for (id icon in (NSArray *)icons) {
        @try {
            NSString *identifier = OWNamesGet(icon, @"applicationBundleID");
            if (![identifier isKindOfClass:NSString.class] || !identifier.length || ![icon respondsToSelector:ask]) continue;
            NSString *name = ((id (*)(id, SEL, id))objc_msgSend)(icon, ask, @"SBIconLocationRoot");
            if ([name isKindOfClass:NSString.class] && name.length) names[identifier] = name;
        } @catch (NSException *e) {
        }
    }
    if (!names.count || [names isEqualToDictionary:[NSDictionary dictionaryWithContentsOfFile:OWNamesFile()] ?: @{}]) return;
    [NSFileManager.defaultManager createDirectoryAtPath:kOWNamesDir withIntermediateDirectories:YES
        attributes:nil error:nil];
    [names writeToFile:OWNamesFile() atomically:YES];
}

static void OWNamesHeard(CFNotificationCenterRef center, void *observer, CFStringRef name,
                         const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{ OWNamesExport(); });
}

// ==================== Spotlight ====================

static NSString *OWNamesFor(NSString *identifier) {
    static NSDictionary *names;
    static NSDate *stamp;
    static CFAbsoluteTime looked;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    // список обновляется не чаще раза в три секунды: SpringBoard пишет его заново только при изменениях
    if (now - looked > 3) {
        looked = now;
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), kOWNamesAsk, NULL, NULL, YES);
        NSDate *date = [NSFileManager.defaultManager attributesOfItemAtPath:OWNamesFile() error:nil].fileModificationDate;
        if (date && ![date isEqualToDate:stamp]) {
            stamp = date;
            names = [NSDictionary dictionaryWithContentsOfFile:OWNamesFile()];
        }
    }
    return names[identifier];
}

%group OWNamesSearch

%hook SBLeafIcon
- (id)displayNameForLocation:(id)location {
    id original = %orig;
    NSString *identifier = OWNamesGet((id)self, @"applicationBundleID");
    if (![identifier isKindOfClass:NSString.class]) return original;
    return OWNamesFor(identifier) ?: original;
}
%end

%end

%ctor {
    if (!OWFeatureOn(@"search")) return;
    NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
    if ([bundle isEqualToString:@"com.apple.springboard"]) {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, OWNamesHeard,
            kOWNamesAsk, NULL, CFNotificationSuspensionBehaviorCoalesce);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            OWNamesExport();
        });
    } else if ([bundle isEqualToString:@"com.apple.Spotlight"]) {
        dlopen("/System/Library/PrivateFrameworks/SpringBoardHome.framework/SpringBoardHome", RTLD_NOW);
        if (NSClassFromString(@"SBLeafIcon")) {
            %init(OWNamesSearch);
        }
    }
}
