// iOS 13: поле Search стоит сверху. В iOS 17 его место выбирают два переключателя внутри Spotlight:
// +[SPUIDefaults bottomSearchFieldEnabled] (на телефонах «да») и системная функция
// +[SUIUtilities isSearchFieldConsistencyEnabled]. Нижнее «объединённое» поле строится, если включён
// хотя бы один, поэтому в 1.6.8, где выключался только первый, поле пропадало. С обоими выключенными
// Spotlight идёт по ветке с верхней панелью. Но в этой ветке iOS 17 поле создаёт и никуда не ставит:
// -[SPUINavigationBar setHeader:] и pushNavigationItem:animated: вызывают setTitleView: только при
// включённой единой схеме, поэтому в 1.7.2 был виден один блюр. Ставим поле в панель сами.
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <dlfcn.h>

// страховка: если поле на экране так и не появилось, твик отступает до следующей версии
static NSString *const kOWSearchBroken = @"OWSearchTopFailed174";

static id OWSearchGet(id target, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (![target respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(target, selector);
}

static BOOL OWSearchFieldSeen(UIViewController *controller) {
    id field = OWSearchGet(OWSearchGet(controller, @"headerView"), @"searchField");
    if (![field isKindOfClass:UIView.class]) return NO;
    UIView *view = field;
    if (!view.window || view.bounds.size.height < 10 || view.bounds.size.width < 100) return NO;
    for (UIView *up = view; up; up = up.superview)
        if (up.hidden || up.alpha < 0.05) return NO;
    CGRect frame = [view convertRect:view.bounds toView:nil];
    return CGRectIntersectsRect(frame, view.window.bounds);
}

// поле ставится в первый (корневой, поисковый) элемент панели: на открытых из поиска карточках
// остаются обычные заголовок и кнопка «Назад»
static void OWSearchPlace(id bar) {
    id header = OWSearchGet(bar, @"header");
    if (![header isKindOfClass:UIView.class] || ![bar isKindOfClass:UINavigationBar.class]) return;
    UINavigationItem *item = ((UINavigationBar *)bar).items.firstObject;
    if (!item || item.titleView == header) return;
    item.titleView = header;
    item.title = nil;
    item.hidesBackButton = YES;
}

static NSString *OWSearchBrief(id object) {
    if (!object) return @"-";
    if (![object isKindOfClass:UIView.class]) return NSStringFromClass([object class]);
    UIView *view = object;
    return [NSString stringWithFormat:@"%@ %@ hid=%d a=%.2f win=%d", NSStringFromClass([view class]),
        NSStringFromCGRect(view.frame), view.hidden, view.alpha, view.window != nil];
}

static void OWSearchDump(UIView *view, NSInteger depth, NSMutableString *out) {
    if (out.length > 14000) return;
    [out appendFormat:@"%*s%@\n", (int)depth, "", OWSearchBrief(view)];
    if ([view isKindOfClass:UINavigationBar.class]) {
        for (UINavigationItem *item in ((UINavigationBar *)view).items)
            [out appendFormat:@"%*sitem title=%@ titleView=%@\n", (int)depth + 1, "", item.title, OWSearchBrief(item.titleView)];
        [out appendFormat:@"%*sheader=%@\n", (int)depth + 1, "", OWSearchBrief(OWSearchGet(view, @"header"))];
    }
    if (depth >= 11) return;
    for (UIView *sub in view.subviews) OWSearchDump(sub, depth + 1, out);
}

static void OWSearchTree(UIViewController *controller, NSInteger depth, NSMutableString *out) {
    [out appendFormat:@"%*sVC %@ nav=%@\n", (int)depth, "", NSStringFromClass([controller class]),
        OWSearchBrief(controller.navigationController)];
    if (depth >= 6) return;
    for (UIViewController *child in controller.childViewControllers) OWSearchTree(child, depth + 1, out);
}

// отчёт без текста запросов и результатов: только названия видов и их размеры
static void OWSearchReport(UIViewController *controller, NSString *note) {
    UIView *header = OWSearchGet(controller, @"headerView");
    NSMutableString *out = [NSMutableString stringWithFormat:@"OW15 search, iOS %@, %@\n",
        UIDevice.currentDevice.systemVersion, note];
    [out appendFormat:@"headerView=%@ in=%@\n", OWSearchBrief(header),
        [header isKindOfClass:UIView.class] ? OWSearchBrief(((UIView *)header).superview) : @"-"];
    [out appendFormat:@"field=%@\n", OWSearchBrief(OWSearchGet(header, @"searchField"))];
    OWSearchTree(controller.view.window.rootViewController ?: controller, 0, out);
    OWSearchDump(controller.view.window ?: controller.view, 0, out);
    UIPasteboard.generalPasteboard.string = out;
}

static UINavigationBar *OWSearchBar(UIView *view, NSInteger depth) {
    if ([view isKindOfClass:UINavigationBar.class]) return (UINavigationBar *)view;
    if (depth > 0) for (UIView *sub in view.subviews) {
        UINavigationBar *found = OWSearchBar(sub, depth - 1);
        if (found) return found;
    }
    return nil;
}

// запасной путь: система панели поле не отдала — берём его у самого поиска
static void OWSearchForce(UIViewController *controller) {
    UIView *header = OWSearchGet(controller, @"headerView");
    if (![header isKindOfClass:UIView.class] || !controller.viewIfLoaded.window) return;
    UINavigationBar *bar = OWSearchBar(controller.view.window, 8);
    UINavigationItem *item = bar.items.firstObject ?: controller.navigationItem;
    if (item.titleView != header) item.titleView = header;
    if (bar.hidden) bar.hidden = NO;
    [bar setNeedsLayout];
}

%group OWSearch

%hook SPUINavigationBar
- (void)setHeader:(id)header {
    %orig;
    OWSearchPlace((id)self);
}
- (void)pushNavigationItem:(id)item animated:(BOOL)animated {
    %orig;
    OWSearchPlace((id)self);
}
- (void)didMoveToWindow {
    %orig;
    OWSearchPlace((id)self);
}
- (void)layoutSubviews {
    OWSearchPlace((id)self);
    %orig;
}
%end

%hook SPUIDefaults
+ (BOOL)bottomSearchFieldEnabled {
    return NO;
}
%end

%hook SUIUtilities
+ (BOOL)isSearchFieldConsistencyEnabled {
    return NO;
}
%end

%hook SPUISearchViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    __weak UIViewController *weakSelf = (UIViewController *)(id)self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{
        UIViewController *controller = weakSelf;
        if (controller && !OWSearchFieldSeen(controller)) OWSearchForce(controller);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        UIViewController *controller = weakSelf;
        // поиск уже закрыт — проверять нечего
        if (!controller.viewIfLoaded.window || controller.view.window.hidden) return;
        static NSInteger misses;
        if (OWSearchFieldSeen(controller)) {
            misses = 0;
            return;
        }
        ++misses;
        OWSearchReport(controller, [NSString stringWithFormat:@"field not seen %ld", (long)misses]);
        // отступаем только после трёх неудач подряд: поиск могли закрыть во время проверки
        if (misses < 3) return;
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:kOWSearchBroken];
        [NSUserDefaults.standardUserDefaults synchronize];
        exit(0);   // Spotlight запустится заново уже со стандартным поиском
    });
}
%end

%end

%ctor {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.Spotlight"]) return;
    if ([NSUserDefaults.standardUserDefaults boolForKey:kOWSearchBroken]) return;
    for (NSString *name in @[@"SpotlightUIShared", @"SpotlightUI", @"SpotlightUIInternal"]) {
        NSString *path = [NSString stringWithFormat:@"/System/Library/PrivateFrameworks/%@.framework/%@", name, name];
        dlopen(path.fileSystemRepresentation, RTLD_NOW);
    }
    // выключать только вместе: по одному переключатели дают пустой экран поиска
    if (NSClassFromString(@"SPUIDefaults") && NSClassFromString(@"SUIUtilities")
        && NSClassFromString(@"SPUISearchViewController") && NSClassFromString(@"SPUINavigationBar")) %init(OWSearch);
}
