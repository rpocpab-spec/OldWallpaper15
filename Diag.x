#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>

static NSString *owLastIdent = nil;

@interface PSSpecifier : NSObject
- (NSString *)identifier;
@end
@interface PSListController : UIViewController
- (NSInteger)indexForIndexPath:(NSIndexPath *)path;
- (PSSpecifier *)specifierAtIndex:(NSInteger)index;
@end
@interface NSObject (OWLegacy)
- (id)initWithSpec:(id)spec;
@end

static Class OWListClass(void) {
    return NSClassFromString(@"WallpaperSettings.WallpaperAlbumListController")
        ?: NSClassFromString(@"WallpaperAlbumListTableViewController");
}

static NSString *OWReport(void) {
    dlopen("/System/Library/PrivateFrameworks/WallpaperSettings.framework/WallpaperSettings", RTLD_NOW);
    dlopen("/System/Library/PrivateFrameworks/SpringBoardUIServices.framework/SpringBoardUIServices", RTLD_NOW);
    [[NSBundle bundleWithPath:@"/System/Library/PreferenceBundles/Wallpaper.bundle"] load];

    NSMutableString *r = [NSMutableString stringWithFormat:@"OW15 0.2, iOS %@\ntap=%@\n",
                          UIDevice.currentDevice.systemVersion, owLastIdent];
    NSArray *names = @[@"WSWallpaperSettingsCoordinator",
                       @"WallpaperSettings.WallpaperAlbumListController",
                       @"WallpaperAlbumListTableViewController",
                       @"WallpaperAlbumListTableViewControllerPhoneSpec",
                       @"SBSUIWallpaperPreviewViewController"];
    for (NSString *n in names) [r appendFormat:@"%@=%d\n", n, NSClassFromString(n) != nil];

    unsigned int count = 0;
    int shown = 0;
    __unsafe_unretained Class *list = objc_copyClassList(&count);
    for (unsigned int i = 0; i < count && shown < 60; i++) {
        const char *c = class_getName(list[i]);
        if (strstr(c, "WallpaperSettings") || strstr(c, "WallpaperAlbum") || strstr(c, "WSWallpaper")) {
            [r appendFormat:@"+ %s\n", c];
            shown++;
        }
    }
    free(list);
    return r;
}

static UIViewController *OWTop(void) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)s).windows) {
            if (!w.isKeyWindow) continue;
            UIViewController *v = w.rootViewController;
            while (v.presentedViewController) v = v.presentedViewController;
            return v;
        }
    }
    return nil;
}

static void OWShowReport(UINavigationController *nav) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
        UIViewController *host = OWTop();
        if (!host || [host isKindOfClass:UIAlertController.class]) return;
        NSString *report = OWReport();
        NSLog(@"[OldWallpaper15] %@", report);
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Диагностика" message:report
                                                            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"Копировать отчёт" style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *x) { UIPasteboard.generalPasteboard.string = report; }]];
        Class listClass = OWListClass();
        Class specClass = NSClassFromString(@"WallpaperAlbumListTableViewControllerPhoneSpec");
        if (nav && specClass && [listClass instancesRespondToSelector:@selector(initWithSpec:)]) {
            [a addAction:[UIAlertAction actionWithTitle:@"Открыть старый выбор" style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *x) {
                @try {
                    id vc = [[listClass alloc] initWithSpec:[specClass new]];
                    if ([vc isKindOfClass:UIViewController.class]) [nav pushViewController:vc animated:YES];
                } @catch (NSException *e) {
                    UIPasteboard.generalPasteboard.string = e.description;
                }
            }]];
        }
        [a addAction:[UIAlertAction actionWithTitle:@"Закрыть" style:UIAlertActionStyleCancel handler:nil]];
        [host presentViewController:a animated:YES completion:nil];
    });
}

%hook PSListController

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self respondsToSelector:@selector(indexForIndexPath:)] &&
        [self respondsToSelector:@selector(specifierAtIndex:)]) {
        NSInteger index = [self indexForIndexPath:indexPath];
        if (index >= 0 && index != NSNotFound) owLastIdent = [[[self specifierAtIndex:index] identifier] copy];
    }
    %orig;
}

%end

%hook UIViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    static BOOL reported = NO;
    NSString *n = NSStringFromClass([self class]);
    if (reported || !self.navigationController || [n hasPrefix:@"OW"]) return;
    if ([n containsString:@"Wallpaper"] || [owLastIdent.lowercaseString containsString:@"wallpaper"]) {
        reported = YES;
        OWShowReport(self.navigationController);
    }
}

%end

%ctor {
    %init;
    __block BOOL first = YES;
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                    object:nil queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) {
        if (!first) return;
        first = NO;
        OWShowReport(nil);
    }];
}
