// 0.7: подмена экрана «Обои» по заголовку, без привязки к именам классов.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static char kOWChildKey;

static BOOL OWIsPage(UIViewController *vc) {
    if ([vc isKindOfClass:UINavigationController.class]) return NO;
    if ([NSStringFromClass([vc class]) hasPrefix:@"OW"]) return NO;
    return vc.navigationController && vc.parentViewController == vc.navigationController;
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
    return YES;
}

static void OWReportPage(UIViewController *vc) {
    static BOOL reported = NO;
    if (reported || !OWIsPage(vc) || vc.navigationController.viewControllers.count < 2 || vc.presentedViewController) return;
    reported = YES;
    NSString *report = [NSString stringWithFormat:@"OW15 0.7\nclass=%@\ntitle=%@\nnavTitle=%@",
                        NSStringFromClass([vc class]), vc.title, vc.navigationItem.title];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Экран не распознан" message:report
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Копировать отчёт" style:UIAlertActionStyleDefault
                                        handler:^(UIAlertAction *x) { UIPasteboard.generalPasteboard.string = report; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Закрыть" style:UIAlertActionStyleCancel handler:nil]];
    [vc presentViewController:a animated:YES completion:nil];
}

// Перехват только в «Настройках»: в SpringBoard он не нужен
%group OWSettings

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

%end

%ctor {
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.Preferences"]) %init(OWSettings);
}
