// 0.7: подмена экрана «Обои» по заголовку, без привязки к именам классов.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static char kOWChildKey;

void OWBarStyle(UIViewController *controller);

// Полоса заголовка, как в настройках iOS 13: видна всегда и появляется вместе со страницей.
// У главного списка с крупным заголовком в iOS 13 полосы не было, его не трогаем.
static void OWBar(UIViewController *vc, UINavigationController *nav) {
    if (!nav || [vc isKindOfClass:UINavigationController.class]) return;
    UINavigationItemLargeTitleDisplayMode mode = vc.navigationItem.largeTitleDisplayMode;
    BOOL large = nav.navigationBar.prefersLargeTitles && mode != UINavigationItemLargeTitleDisplayModeNever
        && (mode == UINavigationItemLargeTitleDisplayModeAlways || nav.viewControllers.firstObject == vc);
    if (!large) OWBarStyle(vc);
}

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

// Перехват только в «Настройках»: в SpringBoard он не нужен
%group OWSettings

%hook UIViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (OWIsPage(self)) OWBar(self, self.navigationController);
    OWEmbed(self);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (OWIsPage(self)) OWBar(self, self.navigationController);
    if (OWEmbed(self)) return;
    __weak UIViewController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        UIViewController *vc = weakSelf;
        if (!vc || !vc.view.window) return;
        OWEmbed(vc);
    });
}

%end

%hook UINavigationController

// ещё до начала анимации, чтобы полоса не появлялась с опозданием
- (void)pushViewController:(UIViewController *)controller animated:(BOOL)animated {
    if (self.viewControllers.count) OWBar(controller, self);
    %orig;
}

%end

%end

%ctor {
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.Preferences"]) %init(OWSettings);
}
