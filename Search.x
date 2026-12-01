// iOS 13: поле Search стоит сверху. В iOS 17 его место выбирают два переключателя внутри Spotlight:
// +[SPUIDefaults bottomSearchFieldEnabled] (на телефонах «да») и системная функция
// +[SUIUtilities isSearchFieldConsistencyEnabled]. Нижнее «объединённое» поле строится, если включён
// хотя бы один, поэтому в 1.6.8, где выключался только первый, поле пропадало. С обоими выключенными
// Spotlight идёт по обычной ветке с полем в верхней панели.
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <dlfcn.h>

// страховка: если поле на экране так и не появилось, твик отступает до следующей версии
static NSString *const kOWSearchBroken = @"OWSearchTopFailed172";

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

%group OWSearch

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
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        UIViewController *controller = weakSelf;
        // поиск уже закрыт — проверять нечего
        if (!controller.viewIfLoaded.window || controller.view.window.hidden) return;
        static NSInteger misses;
        if (OWSearchFieldSeen(controller)) {
            misses = 0;
            return;
        }
        // отступаем только после трёх неудач подряд: поиск могли закрыть во время проверки
        if (++misses < 3) return;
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
        && NSClassFromString(@"SPUISearchViewController")) %init(OWSearch);
}
