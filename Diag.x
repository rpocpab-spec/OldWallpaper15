// 0.6: вход на экран «Обои» по заголовку + проверка системных фреймворков по правильным путям.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>

@interface NSObject (OWLegacy)
- (id)initWithSpec:(id)spec;
@end

static char kOWChildKey;
static char kOWSkipKey;

static BOOL OWIsPage(UIViewController *vc) {
    if ([vc isKindOfClass:UINavigationController.class]) return NO;
    if ([NSStringFromClass([vc class]) hasPrefix:@"OW"]) return NO;
    if (objc_getAssociatedObject(vc, &kOWSkipKey)) return NO;
    return vc.navigationController && vc.parentViewController == vc.navigationController;
}

static Class OWListClass(void) {
    return NSClassFromString(@"WallpaperSettings.WallpaperAlbumListController")
        ?: NSClassFromString(@"WallpaperAlbumListTableViewController");
}

static NSString *OWProbe(void) {
    NSMutableString *r = [NSMutableString stringWithFormat:@"OW15 0.6, iOS %@\n",
                          UIDevice.currentDevice.systemVersion];
    NSArray *paths = @[
        @"/System/Library/PrivateFrameworks/Settings/WallpaperSettings.framework/WallpaperSettings",
        @"/System/Library/PrivateFrameworks/WallpaperSettings.framework/WallpaperSettings",
        @"/System/Library/PrivateFrameworks/PaperBoardUI.framework/PaperBoardUI",
        @"/System/Library/PrivateFrameworks/SpringBoardUIServices.framework/SpringBoardUIServices",
        @"/System/Library/PreferenceBundles/Wallpaper.bundle/Wallpaper"];
    for (NSString *p in paths) {
        void *h = dlopen(p.fileSystemRepresentation, RTLD_NOW);
        [r appendFormat:@"%@%@ = %d\n", [p containsString:@"/Settings/"] ? @"Settings/" : @"",
                        p.lastPathComponent, h != NULL];
    }

    for (NSString *dir in @[@"/System/Library/PrivateFrameworks/Settings",
                            @"/System/Library/PrivateFrameworks",
                            @"/System/Library/PreferenceBundles"]) {
        for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]) {
            if ([name containsString:@"allpaper"]) [r appendFormat:@"dir %@: %@\n", dir.lastPathComponent, name];
        }
    }

    NSArray *classes = @[@"WSWallpaperSettingsCoordinator",
                         @"WallpaperSettings.WallpaperAlbumListController",
                         @"WallpaperAlbumListTableViewController",
                         @"WallpaperAlbumListTableViewControllerPhoneSpec",
                         @"WallpaperSettings.WallpaperCollectionsCell",
                         @"PBUIBokehWallpaperView",
                         @"PBUIStaticWallpaperView",
                         @"SBSUIWallpaperPreviewViewController"];
    for (NSString *n in classes) [r appendFormat:@"%@ = %d\n", n, NSClassFromString(n) != nil];

    int shown = 0;
    for (uint32_t i = 0; i < _dyld_image_count() && shown < 60; i++) {
        const char *image = _dyld_get_image_name(i);
        if (!image || !(strstr(image, "WallpaperSettings") || strstr(image, "Wallpaper.bundle"))) continue;
        [r appendFormat:@"image %s\n", image];
        unsigned int count = 0;
        const char **names = (const char **)objc_copyClassNamesForImage(image, &count);
        for (unsigned int j = 0; j < count && shown < 60; j++, shown++) [r appendFormat:@"+ %s\n", names[j]];
        free((void *)names);
    }
    return r;
}

static void OWShowProbe(UIViewController *page) {
    if (!page.view.window || page.presentedViewController) return;
    NSString *report = OWProbe();
    NSLog(@"[OldWallpaper15] %@", report);
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Проверка системы" message:report
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Копировать отчёт" style:UIAlertActionStyleDefault
                                        handler:^(UIAlertAction *x) { UIPasteboard.generalPasteboard.string = report; }]];
    Class listClass = OWListClass();
    Class specClass = NSClassFromString(@"WallpaperAlbumListTableViewControllerPhoneSpec");
    __weak UIViewController *weakPage = page;
    if (specClass && [listClass instancesRespondToSelector:@selector(initWithSpec:)]) {
        [a addAction:[UIAlertAction actionWithTitle:@"Открыть системный выбор" style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *x) {
            UIPasteboard.generalPasteboard.string = report;
            @try {
                id vc = [[listClass alloc] initWithSpec:[specClass new]];
                if ([vc isKindOfClass:UIViewController.class]) {
                    objc_setAssociatedObject(vc, &kOWSkipKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    [weakPage.navigationController pushViewController:vc animated:YES];
                }
            } @catch (NSException *e) {
                UIPasteboard.generalPasteboard.string = [report stringByAppendingString:e.description];
            }
        }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Закрыть" style:UIAlertActionStyleCancel handler:nil]];
    [page presentViewController:a animated:YES completion:nil];
}

static BOOL OWEmbed(UIViewController *vc) {
    UIViewController *old = objc_getAssociatedObject(vc, &kOWChildKey);
    if (old) {
        [vc.view bringSubviewToFront:old.view];
        return YES;
    }
    if (!OWIsPage(vc)) return NO;
    NSString *t = vc.navigationItem.title ?: vc.title;
    if (![t isEqualToString:@"Обои"] && ![t isEqualToString:@"Wallpaper"]) return NO;
    Class cls = NSClassFromString(@"OWRootController");
    if (!cls) return NO;
    UIViewController *root = [cls new];
    objc_setAssociatedObject(vc, &kOWChildKey, root, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [vc addChildViewController:root];
    root.view.frame = vc.view.bounds;
    root.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [vc.view addSubview:root.view];
    [root didMoveToParentViewController:vc];

    // Отчёт показывается один раз за запуск «Настроек».
    static BOOL probed = NO;
    if (!probed) {
        probed = YES;
        __weak UIViewController *weakSelf = vc;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
            UIViewController *page = weakSelf;
            if (page) OWShowProbe(page);
        });
    }
    return YES;
}

static void OWReportPage(UIViewController *vc) {
    static BOOL reported = NO;
    if (reported || !OWIsPage(vc) || vc.navigationController.viewControllers.count < 2 || vc.presentedViewController) return;
    reported = YES;
    NSString *report = [NSString stringWithFormat:@"OW15 0.6\nclass=%@\ntitle=%@\nnavTitle=%@",
                        NSStringFromClass([vc class]), vc.title, vc.navigationItem.title];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Экран не распознан" message:report
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Копировать отчёт" style:UIAlertActionStyleDefault
                                        handler:^(UIAlertAction *x) { UIPasteboard.generalPasteboard.string = report; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Закрыть" style:UIAlertActionStyleCancel handler:nil]];
    [vc presentViewController:a animated:YES completion:nil];
}

%hook UIViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    OWEmbed(self);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (OWEmbed(self)) return;
    __weak UIViewController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        UIViewController *vc = weakSelf;
        if (!vc || !vc.view.window) return;
        if (!OWEmbed(vc)) OWReportPage(vc);
    });
}

%end
