// 0.7: подмена экрана «Обои» по заголовку, без привязки к именам классов.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static char kOWChildKey;

// Полоса заголовка, как в настройках iOS 13: видна всегда и появляется вместе со страницей.
// Страницы настроек сами переписывают вид полосы уже после начала перехода,
// поэтому отмеченным заголовкам не даём вернуть прозрачный вариант.
static char kOWBarKey, kOWRootKey;

// Один общий объект на все страницы: при одинаковом виде полоса во время перехода стоит на месте
// сплошной, как на iOS 13, а меняются только заголовки.
static UINavigationBarAppearance *OWShared(void) {
    static UINavigationBarAppearance *a;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        a = [UINavigationBarAppearance new];
        [a configureWithDefaultBackground];
    });
    return a;
}

static void OWPin(UINavigationBar *bar, UINavigationItem *item, BOOL root) {
    if (!item) return;
    BOOL large = item.largeTitleDisplayMode == UINavigationItemLargeTitleDisplayModeAlways
        || (root && bar.prefersLargeTitles && item.largeTitleDisplayMode != UINavigationItemLargeTitleDisplayModeNever);
    if (large) {
        // у главного списка с крупным заголовком вверху полосы нет, после прокрутки она та же самая
        if (!objc_getAssociatedObject(item, &kOWRootKey) && !objc_getAssociatedObject(item, &kOWBarKey)) {
            objc_setAssociatedObject(item, &kOWRootKey, OWShared(), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            item.standardAppearance = OWShared();
        }
        return;
    }
    if (objc_getAssociatedObject(item, &kOWBarKey)) return;
    objc_setAssociatedObject(item, &kOWBarKey, OWShared(), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    item.scrollEdgeAppearance = OWShared();
    item.standardAppearance = OWShared();
}

static BOOL OWIsPage(UIViewController *vc) {
    if ([vc isKindOfClass:UINavigationController.class]) return NO;
    if ([NSStringFromClass([vc class]) hasPrefix:@"OW"]) return NO;
    return vc.navigationController && vc.parentViewController == vc.navigationController;
}

// Пока не истёк срок (его ставит кнопка «Обои» в BackTo13), экран «Обои» остаётся системным
CFAbsoluteTime gOWNativeUntil = 0;

static BOOL OWEmbed(UIViewController *vc) {
    if (CFAbsoluteTimeGetCurrent() < gOWNativeUntil) return NO;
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
    OWEmbed(self);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (OWEmbed(self)) return;
    __weak UIViewController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        UIViewController *vc = weakSelf;
        if (!vc || !vc.view.window) return;
        OWEmbed(vc);
    });
}

%end

// все пути перехода проходят через полосу: отмечаем заголовок до того, как она его нарисует
%hook UINavigationBar
- (void)pushNavigationItem:(UINavigationItem *)item animated:(BOOL)animated {
    OWPin(self, item, self.items.count == 0);
    %orig;
}
- (void)setItems:(NSArray *)items animated:(BOOL)animated {
    NSUInteger index = 0;
    for (UINavigationItem *item in items) OWPin(self, item, index++ == 0);
    %orig;
}
%end

%hook UINavigationItem
- (void)setScrollEdgeAppearance:(UINavigationBarAppearance *)appearance {
    UINavigationBarAppearance *pinned = objc_getAssociatedObject(self, &kOWBarKey);
    %orig(pinned ?: appearance);
}
- (void)setStandardAppearance:(UINavigationBarAppearance *)appearance {
    UINavigationBarAppearance *pinned = objc_getAssociatedObject(self, &kOWBarKey)
        ?: objc_getAssociatedObject(self, &kOWRootKey);
    %orig(pinned ?: appearance);
}
- (UINavigationBarAppearance *)scrollEdgeAppearance {
    return objc_getAssociatedObject(self, &kOWBarKey) ?: %orig;
}
- (UINavigationBarAppearance *)standardAppearance {
    return objc_getAssociatedObject(self, &kOWBarKey) ?: objc_getAssociatedObject(self, &kOWRootKey) ?: %orig;
}
%end

%end

%ctor {
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.Preferences"]) %init(OWSettings);
}
