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
#import <notify.h>

// страховка: если поле на экране так и не появилось, твик отступает до следующей версии
static NSString *const kOWSearchBroken = @"OWSearchTopFailed177";

// Из Spotlight буфер обмена недоступен, поэтому сведения идут в отчёт из настроек твика:
// отметки — через состояние уведомления, подробности — через настройки Spotlight.
static const char *kOWSearchState = "com.local.oldwallpaper15.search";
static CFStringRef const kOWSearchText = CFSTR("OWSearchReport");
static int sSearchToken = NOTIFY_TOKEN_INVALID;
static uint64_t sSearchFlags;

enum {
    OWSearchLoaded = 1, OWSearchGaveUp = 2, OWSearchDefaults = 4, OWSearchUtilities = 8,
    OWSearchController = 16, OWSearchBarClass = 32, OWSearchHooked = 64, OWSearchAppeared = 128,
    OWSearchHeaderSet = 256, OWSearchAskedBottom = 512, OWSearchAskedSame = 1024,
    OWSearchHasHeader = 2048, OWSearchHasField = 4096, OWSearchFieldInWindow = 8192,
    OWSearchFieldVisible = 16384, OWSearchForced = 32768, OWSearchBarInWindow = 65536,
};

// След по шагам и защита от падения: отметки пишутся в настройки Spotlight и переживают его
// гибель. Если дважды после установки поля Spotlight не прожил и пяти секунд, при следующем
// запуске остаётся стандартный поиск.
static CFStringRef const kOWSearchTrail = CFSTR("OWSearchTrail177");
static NSString *const kOWSearchPending = @"OWSearchPending177";

static void OWSearchStep(NSString *step) {
    static NSMutableSet *done;
    if (!done) done = [NSMutableSet set];
    if ([done containsObject:step]) return;
    [done addObject:step];
    id old = CFBridgingRelease(CFPreferencesCopyAppValue(kOWSearchTrail, CFSTR("com.apple.Spotlight")));
    NSString *trail = [old isKindOfClass:NSString.class] ? old : @"";
    if (trail.length > 1500) trail = [trail substringFromIndex:trail.length - 1200];
    trail = [trail stringByAppendingFormat:@"%@ ", step];
    CFPreferencesSetAppValue(kOWSearchTrail, (__bridge CFStringRef)trail, CFSTR("com.apple.Spotlight"));
    CFPreferencesAppSynchronize(CFSTR("com.apple.Spotlight"));
}

static void OWSearchArm(void) {
    static BOOL armed;
    if (armed) return;
    armed = YES;
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    [store setInteger:[store integerForKey:kOWSearchPending] + 1 forKey:kOWSearchPending];
    [store synchronize];
    OWSearchStep(@"armed");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [NSUserDefaults.standardUserDefaults setInteger:0 forKey:kOWSearchPending];
        OWSearchStep(@"alive5s");
    });
}

static void OWSearchMark(uint64_t flag) {
    if ((sSearchFlags & flag) == flag) return;
    sSearchFlags |= flag;
    if (sSearchToken != NOTIFY_TOKEN_INVALID) notify_set_state(sSearchToken, sSearchFlags);
}

// часть отчёта SpringBoard
NSString *OWSearchSummary(void) {
    uint64_t state = 0;
    int token = NOTIFY_TOKEN_INVALID;
    if (notify_register_check(kOWSearchState, &token) == NOTIFY_STATUS_OK) {
        notify_get_state(token, &state);
        notify_cancel(token);
    }
    CFPreferencesAppSynchronize(CFSTR("com.apple.Spotlight"));
    id text = CFBridgingRelease(CFPreferencesCopyAppValue(kOWSearchText, CFSTR("com.apple.Spotlight")));
    id trail = CFBridgingRelease(CFPreferencesCopyAppValue(kOWSearchTrail, CFSTR("com.apple.Spotlight")));
    return [NSString stringWithFormat:@"search: flags=%llu\ntrail: %@\n%@\n", state,
        [trail isKindOfClass:NSString.class] ? trail : @"-",
        [text isKindOfClass:NSString.class] ? text : @"search: no details"];
}

static id OWSearchGet(id target, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (![target respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(target, selector);
}

static BOOL OWSearchFieldSeen(UIViewController *controller) {
    id field = OWSearchGet(OWSearchGet(controller, @"headerView"), @"searchField");
    if (![field isKindOfClass:UIView.class]) return NO;
    UIView *view = field;
    OWSearchMark(OWSearchHasField | (view.window ? OWSearchFieldInWindow : 0));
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
    if (((UIView *)bar).window) OWSearchMark(OWSearchBarInWindow);
    if (!item || item.titleView == header) return;
    OWSearchArm();
    OWSearchStep(@"place");
    item.titleView = header;
    OWSearchStep(@"placed");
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
    CFPreferencesSetAppValue(kOWSearchText, (__bridge CFStringRef)out, CFSTR("com.apple.Spotlight"));
    CFPreferencesAppSynchronize(CFSTR("com.apple.Spotlight"));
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
    OWSearchMark(OWSearchForced);
    UINavigationBar *bar = OWSearchBar(controller.view.window, 8);
    UINavigationItem *item = bar.items.firstObject ?: controller.navigationItem;
    if (item.titleView != header) item.titleView = header;
    if (bar.hidden) bar.hidden = NO;
    [bar setNeedsLayout];
}

%group OWSearch

%hook SPUINavigationBar
- (void)setHeader:(id)header {
    OWSearchMark(OWSearchHeaderSet);
    OWSearchStep(@"setHeader");
    %orig;
    OWSearchStep(@"setHeaderDone");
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
    OWSearchMark(OWSearchAskedBottom);
    return NO;
}
%end

%hook SUIUtilities
+ (BOOL)isSearchFieldConsistencyEnabled {
    OWSearchMark(OWSearchAskedSame);
    return NO;
}
%end

%hook SPUISearchViewController
- (void)viewWillAppear:(BOOL)animated {
    OWSearchStep(@"willAppear");
    OWSearchArm();
    %orig;
    OWSearchStep(@"willAppearDone");
}
- (void)viewDidAppear:(BOOL)animated {
    OWSearchStep(@"didAppear");
    %orig;
    OWSearchMark(OWSearchAppeared);
    __weak UIViewController *weakSelf = (UIViewController *)(id)self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{
        UIViewController *controller = weakSelf;
        if (controller && !OWSearchFieldSeen(controller)) OWSearchForce(controller);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        UIViewController *controller = weakSelf;
        if (!controller) return;
        if (OWSearchGet(controller, @"headerView")) OWSearchMark(OWSearchHasHeader);
        BOOL seen = OWSearchFieldSeen(controller);
        if (seen) OWSearchMark(OWSearchFieldVisible);
        static NSInteger misses;
        // поиск уже закрыт — неудачу не считаем
        BOOL closed = !controller.viewIfLoaded.window || controller.view.window.hidden;
        if (seen) misses = 0;
        else if (!closed) ++misses;
        // подробности пишутся при каждом открытии: поле может считаться видимым и не быть им
        OWSearchReport(controller, [NSString stringWithFormat:@"seen=%d closed=%d misses=%ld", seen, closed, (long)misses]);
        if (seen || closed) return;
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
    notify_register_check(kOWSearchState, &sSearchToken);
    if ([NSUserDefaults.standardUserDefaults boolForKey:kOWSearchBroken]) {
        OWSearchMark(OWSearchLoaded | OWSearchGaveUp);
        return;
    }
    OWSearchMark(OWSearchLoaded);
    if ([NSUserDefaults.standardUserDefaults integerForKey:kOWSearchPending] >= 2) {
        OWSearchStep(@"gaveUpAfterCrashes");
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:kOWSearchBroken];
        [NSUserDefaults.standardUserDefaults synchronize];
        OWSearchMark(OWSearchGaveUp);
        return;
    }
    OWSearchStep(@"launch");
    // после отступления подробности последней неудачи остаются, поэтому заглушка пишется только здесь
    CFPreferencesSetAppValue(kOWSearchText, CFSTR("search: loaded, not opened yet"), CFSTR("com.apple.Spotlight"));
    CFPreferencesAppSynchronize(CFSTR("com.apple.Spotlight"));
    for (NSString *name in @[@"SpotlightUIShared", @"SpotlightUI", @"SpotlightUIInternal"]) {
        NSString *path = [NSString stringWithFormat:@"/System/Library/PrivateFrameworks/%@.framework/%@", name, name];
        dlopen(path.fileSystemRepresentation, RTLD_NOW);
    }
    if (NSClassFromString(@"SPUIDefaults")) OWSearchMark(OWSearchDefaults);
    if (NSClassFromString(@"SUIUtilities")) OWSearchMark(OWSearchUtilities);
    if (NSClassFromString(@"SPUISearchViewController")) OWSearchMark(OWSearchController);
    if (NSClassFromString(@"SPUINavigationBar")) OWSearchMark(OWSearchBarClass);
    // выключать только вместе: по одному переключатели дают пустой экран поиска
    if (NSClassFromString(@"SPUIDefaults") && NSClassFromString(@"SUIUtilities")
        && NSClassFromString(@"SPUISearchViewController") && NSClassFromString(@"SPUINavigationBar")) {
        OWSearchMark(OWSearchHooked);
        %init(OWSearch);
    }
}
