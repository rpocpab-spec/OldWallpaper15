// iOS 13: поле Search стоит сверху. В iOS 17 на телефоне его показывает
// SPUIUnifiedFieldViewController (SpotlightUIInternal): берёт headerView у поиска и привязывает
// низ поля к верху клавиатуры (keyboardLayoutGuide, приоритет 999; ещё ниже 16 pt от края не
// опускается). Версии до 1.7.7 переключали Spotlight на ветку с верхней панелью, которой на
// телефонах Apple не пользуется, и поиск оставался одним блюром. Теперь системный поиск работает
// как есть, меняется только привязка поля, фон под ним, «Cancel» и отступы результатов.
#import <UIKit/UIKit.h>
#import "OWFeatures.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <notify.h>

// страховка: если поле на экране так и не появилось, твик отступает до следующей версии
static NSString *const kOWSearchBroken = @"OWSearchTopFailed199";

// Из Spotlight буфер обмена недоступен, поэтому сведения идут в отчёт из настроек твика:
// отметки — через состояние уведомления, подробности — через настройки Spotlight.
static const char *kOWSearchState = "com.local.oldwallpaper15.search";
static CFStringRef const kOWSearchText = CFSTR("OWSearchReport");
static int sSearchToken = NOTIFY_TOKEN_INVALID;
static uint64_t sSearchFlags;

enum {
    OWSearchLoaded = 1, OWSearchGaveUp = 2, OWSearchFieldClass = 4, OWSearchHooked = 8,
    OWSearchInit = 16, OWSearchMoved = 32, OWSearchNoConstraint = 64, OWSearchAppeared = 128,
    OWSearchFieldVisible = 256, OWSearchHeaderHit = 512, OWSearchHeaderRestyled = 1024, OWSearchMetrics = 2048, OWSearchMic = 4096, OWSearchWide = 8192, OWSearchCorners = 16384,
};

// След по шагам и защита от падения: отметки пишутся в настройки Spotlight и переживают его
// гибель. Если дважды после установки поля Spotlight не прожил и пяти секунд, при следующем
// запуске остаётся стандартный поиск.
static CFStringRef const kOWSearchTrail = CFSTR("OWSearchTrail181");
static NSString *const kOWSearchPending = @"OWSearchPending199";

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
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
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
    id pinLogSB = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("OWPinLog.SpringBoard"), CFSTR("com.apple.Spotlight")));
    id pinLogSP = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("OWPinLog.Spotlight"), CFSTR("com.apple.Spotlight")));
    NSString *pinLog = [NSString stringWithFormat:@"[SpringBoard]\n%@\n[Spotlight]\n%@",
        [pinLogSB isKindOfClass:NSString.class] ? pinLogSB : @"-", [pinLogSP isKindOfClass:NSString.class] ? pinLogSP : @"-"];
    return [NSString stringWithFormat:@"search: flags=%llu\ntrail: %@\n%@\n== pins log\n%@\n", state,
        [trail isKindOfClass:NSString.class] ? trail : @"-",
        [text isKindOfClass:NSString.class] ? text : @"search: no details",
        pinLog];
}

static id OWSearchGet(id target, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (![target respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(target, selector);
}

static NSString *OWSearchBrief(id object) {
    if (!object) return @"-";
    if (![object isKindOfClass:UIView.class]) return NSStringFromClass([object class]);
    UIView *view = object;
    NSString *extra = @"";
    id font = OWSearchGet(view, @"font");
    if ([font isKindOfClass:UIFont.class]) extra = [NSString stringWithFormat:@" font=%@ %.1f", ((UIFont *)font).fontName, ((UIFont *)font).pointSize];
    id text = OWSearchGet(view, @"text");
    if ([text isKindOfClass:NSString.class] && [(NSString *)text length] && [(NSString *)text length] < 30) extra = [extra stringByAppendingFormat:@" text=%@", text];
    if (view.layer.cornerRadius > 0) extra = [extra stringByAppendingFormat:@" r=%.1f", view.layer.cornerRadius];
    if (view.backgroundColor) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if ([view.backgroundColor getRed:&r green:&g blue:&b alpha:&a] && a > 0)
            extra = [extra stringByAppendingFormat:@" bg=%.2f,%.2f,%.2f,%.2f", r, g, b, a];
    }
    return [NSString stringWithFormat:@"%@ %@ hid=%d a=%.2f win=%d%@", NSStringFromClass([view class]),
        NSStringFromCGRect(view.frame), view.hidden, view.alpha, view.window != nil, extra];
}

static UIView *OWSearchFindClass(UIView *view, NSString *name) {
    if ([NSStringFromClass(view.class) isEqualToString:name]) return view;
    for (UIView *sub in view.subviews) {
        UIView *found = OWSearchFindClass(sub, name);
        if (found) return found;
    }
    return nil;
}

static void OWSearchDump(UIView *view, NSInteger depth, NSMutableString *out) {
    if (out.length > 32000) return;
    [out appendFormat:@"%*s%@\n", (int)depth, "", OWSearchBrief(view)];
    if ([view isKindOfClass:UINavigationBar.class]) {
        for (UINavigationItem *item in ((UINavigationBar *)view).items)
            [out appendFormat:@"%*sitem title=%@ titleView=%@\n", (int)depth + 1, "", item.title, OWSearchBrief(item.titleView)];
        [out appendFormat:@"%*sheader=%@\n", (int)depth + 1, "", OWSearchBrief(OWSearchGet(view, @"header"))];
    }
    if (depth >= 11) return;
    for (UIView *sub in view.subviews) OWSearchDump(sub, depth + 1, out);
}

static void OWSearchWrite(NSString *text) {
    CFPreferencesSetAppValue(kOWSearchText, (__bridge CFStringRef)text, CFSTR("com.apple.Spotlight"));
    CFPreferencesAppSynchronize(CFSTR("com.apple.Spotlight"));
}

static UIView *OWSearchView(id target, NSString *name) {
    id view = OWSearchGet(target, name);
    return [view isKindOfClass:UIView.class] ? view : nil;
}

// отчёт без текста запросов и результатов: только названия видов и их размеры
static void OWSearchReport(UIViewController *controller) {
    UIView *header = OWSearchView(controller, @"searchHeader");
    NSMutableString *out = [NSMutableString stringWithFormat:@"OW15 search, iOS %@\n",
        UIDevice.currentDevice.systemVersion];
    [out appendFormat:@"header=%@\n", OWSearchBrief(header)];
    [out appendFormat:@"field=%@\n", OWSearchBrief(OWSearchGet(header, @"searchField"))];
    OWSearchDump(controller.view.window ?: controller.view, 0, out);
    UIView *tableHeader = OWSearchFindClass(controller.view.window ?: controller.view, @"SearchUICollectionTableHeader");
    if (tableHeader) {
        NSMutableString *part = [NSMutableString stringWithString:@"== table header\n"];
        OWSearchDump(tableHeader, 0, part);
        [out appendString:part];
    }
    OWSearchWrite(out);
}

static BOOL OWSearchLandscape(id header) {
    id field = OWSearchGet(header, @"searchField");
    SEL selector = NSSelectorFromString(@"needsLandscapeHeight");
    if (![field respondsToSelector:selector]) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(field, selector);
}

// поле переехало наверх: только тогда меняются отступы и фон
static BOOL sSearchTop;

// поле как в iOS 13.4.1: высота 36, скругление 10, обычный шрифт Body, тёмная клавиатура
static void OWSearchStyle(UIView *header) {
    id field = OWSearchGet(header, @"searchField");
    if (![field isKindOfClass:UITextField.class]) return;
    ((UITextField *)field).keyboardAppearance = UIKeyboardAppearanceDark;
    SEL metrics = NSSelectorFromString(@"applyMetrics");
    if ([field respondsToSelector:metrics]) ((void (*)(id, SEL))objc_msgSend)(field, metrics);
}

static void OWSearchRound(UIView *view) {
    SEL selector = NSSelectorFromString(@"_setContinuousCornerRadius:");
    if ([view respondsToSelector:selector]) ((void (*)(id, SEL, CGFloat))objc_msgSend)(view, selector, 10);
}

static void OWSearchMove(UIViewController *controller) {
    UIView *header = OWSearchView(controller, @"searchHeader");
    UIView *root = controller.viewIfLoaded;
    if (!root || header.superview != root) return;
    NSLayoutConstraint *toKeyboard = nil;
    for (NSLayoutConstraint *c in root.constraints) {
        id other = c.firstItem == header ? c.secondItem : (c.secondItem == header ? c.firstItem : nil);
        if (!c.active || c.firstAttribute != NSLayoutAttributeBottom || ![other isKindOfClass:UILayoutGuide.class]) continue;
        if (other == root.keyboardLayoutGuide) toKeyboard = c;
    }
    if (!toKeyboard) {
        // привязка не нашлась — поле остаётся внизу, как в системе
        OWSearchMark(OWSearchNoConstraint);
        return;
    }
    OWSearchStep(@"move");
    toKeyboard.active = NO;
    [header.topAnchor constraintEqualToAnchor:root.safeAreaLayoutGuide.topAnchor].active = YES;
    sSearchTop = YES;
    OWSearchStyle(header);
    OWSearchMark(OWSearchMoved);
    OWSearchStep(@"moved");
}

%group OWSearch

%hook SPUIUnifiedFieldViewController

- (id)initWithNavigationController:(id)navigation {
    OWSearchStep(@"init");
    OWSearchArm();
    id controller = %orig;
    OWSearchMark(OWSearchInit);
    OWSearchStep(@"initDone");
    OWSearchMove(controller);
    return controller;
}

- (void)viewDidLayoutSubviews {
    %orig;
    if (!sSearchTop) return;
    UIViewController *controller = (UIViewController *)(id)self;
    UIView *root = controller.view;
    UIView *header = OWSearchView(controller, @"searchHeader");
    if (header.superview != root) return;
    // светлая подложка под клавиатурой iOS 17 не нужна: у тёмной клавиатуры 13.4.1 свой фон
    OWSearchView(controller, @"keyboardVisualEffectView").hidden = YES;
    // размытие под строкой состояния продлевается под поле
    UIView *blur = OWSearchView(controller, @"topBlur");
    blur.frame = CGRectMake(0, 0, root.bounds.size.width, CGRectGetMaxY(header.frame));
    if (root.subviews.lastObject != header) [root bringSubviewToFront:header];
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    OWSearchStep(@"didAppear");
    OWSearchMark(OWSearchAppeared);
    UIView *shown = OWSearchView(self, @"searchHeader");
    SEL cancel = NSSelectorFromString(@"showCancelButton:animated:");
    if (sSearchTop && [shown respondsToSelector:cancel])
        ((void (*)(id, SEL, BOOL, BOOL))objc_msgSend)(shown, cancel, YES, NO);
    __weak UIViewController *weakSelf = (UIViewController *)(id)self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        UIViewController *controller = weakSelf;
        if (!controller.viewIfLoaded.window) return;
        UIView *header = OWSearchView(controller, @"searchHeader");
        if (header.window && header.bounds.size.height > 10) OWSearchMark(OWSearchFieldVisible);
        OWSearchReport(controller);
    });
}

%end

// системный отступ вниз на высоту поля становится отступом сверху
%hook SPUINavigationController
- (void)setAdditionalSafeAreaInsets:(UIEdgeInsets)insets {
    if (sSearchTop && insets.bottom > 0 && insets.top == 0) {
        insets.top = insets.bottom;
        insets.bottom = 0;
    }
    %orig(insets);
}
%end

%hook SPUISearchViewController
- (void)setAdditionalKeyboardHeight:(double)height {
    %orig(sSearchTop ? 0 : height);
}
%end

// метрики поля сверху; без клавиатуры iOS 17 центрирует подсказку, в 13.4.1 она слева
%hook SPUITextField
- (void)keyboardFrameChanged:(id)note {
    if (!sSearchTop) %orig;
}
- (void)setKeyboardAppearance:(UIKeyboardAppearance)appearance {
    %orig(sSearchTop ? UIKeyboardAppearanceDark : appearance);
}
- (double)backgroundCornerRadius {
    return sSearchTop ? 10 : %orig;
}
- (double)textFieldHeight {
    return sSearchTop ? 36 : %orig;
}
- (CGSize)intrinsicContentSize {
    CGSize size = %orig;
    if (!sSearchTop) return size;
    CGSize screen = UIScreen.mainScreen.bounds.size;
    return CGSizeMake(MIN(size.width, MIN(screen.width, screen.height) - 16), 36);
}
- (void)applyMetrics {
    %orig;
    if (!sSearchTop) return;
    UITextField *field = (UITextField *)(id)self;
    field.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    OWSearchRound(OWSearchView(self, @"tintView"));
    UIView *blur = OWSearchView(self, @"blurView");
    OWSearchRound(blur);
    OWSearchRound(OWSearchView(blur, @"contentView"));
    [field invalidateIntrinsicContentSize];
}
%end

// отступы и «Cancel» — как в SPUISearchHeader iOS 13.4.1 на телефоне
%hook SPUISearchHeader
- (double)topPadding {
    return OWSearchLandscape(self) ? 7 : 4;
}
- (double)bottomPadding {
    return OWSearchLandscape(self) ? 7 : 8;
}
// при нижнем поле iOS 17 кнопку не показывает; в 13.4.1 она следует за аргументом
- (void)showCancelButton:(BOOL)show animated:(BOOL)animated {
    %orig;
    if (!sSearchTop) return;
    id field = OWSearchGet(self, @"searchFieldTrailingConstraint");
    id cancel = OWSearchGet(self, @"cancelButtonTrailingConstraint");
    UIView *button = OWSearchView(self, @"cancelButton");
    if (![field isKindOfClass:NSLayoutConstraint.class] || ![cancel isKindOfClass:NSLayoutConstraint.class] || !button) return;
    NSLayoutConstraint *off = show ? field : cancel, *on = show ? cancel : field;
    off.active = NO;
    on.active = YES;
    button.alpha = show ? 1 : 0;
    [(UIView *)(id)self layoutIfNeeded];
}
%end

%end

// Пока поиск открывается и закрывается, SpringBoard прячет настоящее поле и показывает его
// копию (портал) над клавиатурой — из-за этого поле «прыгало» снизу вверх. Когда поле стоит
// сверху, копия не нужна.
%group OWSearchSpringBoard
%hook SBSpotlightPresentableViewController
- (void)_beginRequiringSearchBarPortalViewForReason:(id)reason {
    static int token = NOTIFY_TOKEN_INVALID;
    if (token == NOTIFY_TOKEN_INVALID) notify_register_check(kOWSearchState, &token);
    uint64_t state = 0;
    if (token != NOTIFY_TOKEN_INVALID) notify_get_state(token, &state);
    if (!(state & OWSearchMoved) || (state & OWSearchGaveUp)) %orig;
}
%end
%end


// «Siri Suggestions» и другие заголовки секций. В 13.4.1 заголовок — SearchUITableHeaderView: шрифт
// Headline с жирным начертанием (без заглавных букв), расстояние от верха до базовой линии 19.5,
// от базовой линии до низа 8; у кнопки справа тот же шрифт, а верхний отступ на 8 меньше (11.5).
// Отступы считает тот же метод SearchUIAutoLayout customBaselineInsets:font:, что и в 13.4.1.
// На iPad заголовки в скруглённых секциях остаются системными.
@interface SearchUITableHeaderView : UIView
@end

static id OWHeaderGet(id target, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    if (![target respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(target, sel);
}

static UIFont *OWHeaderFont(void) {
    UIFont *base = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    UIFontDescriptor *bold = [base.fontDescriptor fontDescriptorWithSymbolicTraits:UIFontDescriptorTraitBold];
    return bold ? [UIFont fontWithDescriptor:bold size:0] : base;
}

static void OWHeaderInsets(id label, CGFloat top, CGFloat bottom) {
    SEL set = NSSelectorFromString(@"setCustomAlignmentRectInsets:");
    SEL calc = NSSelectorFromString(@"customBaselineInsets:font:");
    Class layout = NSClassFromString(@"SearchUIAutoLayout");
    if (!label || ![label respondsToSelector:set] || ![layout respondsToSelector:calc]) return;
    UIFont *font = OWHeaderGet(label, @"font");
    if (!font) return;
    UIEdgeInsets insets = ((UIEdgeInsets (*)(Class, SEL, CGFloat, CGFloat, CGFloat, CGFloat, UIFont *))objc_msgSend)(layout, calc, top, 0, bottom, 0, font);
    ((void (*)(id, SEL, UIEdgeInsets))objc_msgSend)(label, set, insets);
}

// на случай, если заголовок рисует не titleLabel: шрифт ставится на все подписи внутри
static BOOL OWHeaderFontWalk(UIView *view, UIFont *font, int depth) {
    BOOL changed = NO;
    SEL setFont = NSSelectorFromString(@"setFont:");
    if ([view isKindOfClass:UILabel.class] || [view respondsToSelector:NSSelectorFromString(@"text")]) {
        id current = OWHeaderGet(view, @"font");
        if ([current isKindOfClass:UIFont.class] && [view respondsToSelector:setFont] && ![current isEqual:font]) {
            ((void (*)(id, SEL, UIFont *))objc_msgSend)(view, setFont, font);
            changed = YES;
        }
    }
    if (depth > 0) for (UIView *sub in view.subviews) if (OWHeaderFontWalk(sub, font, depth - 1)) changed = YES;
    return changed;
}

static void OWHeaderRestyle(UIView *header) {
    OWSearchMark(OWSearchHeaderHit);
    UIFont *font = OWHeaderFont();
    id title = OWHeaderGet(header, @"titleLabel");
    id button = OWHeaderGet(header, @"headerOptionButton");
    id buttonTitle = OWHeaderGet(button, @"titleLabel");
    SEL setFont = NSSelectorFromString(@"setFont:");
    BOOL changed = NO;
    for (id label in @[title ?: NSNull.null, buttonTitle ?: NSNull.null]) {
        if (label == NSNull.null || ![label respondsToSelector:setFont]) continue;
        UIFont *current = OWHeaderGet(label, @"font");
        if ([current isEqual:font]) continue;
        ((void (*)(id, SEL, UIFont *))objc_msgSend)(label, setFont, font);
        changed = YES;
    }
    if (OWHeaderFontWalk(header, font, 6)) changed = YES;
    // основной цвет TemplateKit на тёмном размытом фоне (TLKVibrantDarkAppearance primaryColor): светлый, около 90% белого
    if ([title respondsToSelector:NSSelectorFromString(@"setTextColor:")]) {
        // TLKVibrantDarkAppearance primaryColor = 229/255, TLKVibrantLightAppearance primaryColor = 30/255
        BOOL darkTheme = header.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
        UIColor *light = [UIColor colorWithWhite:(darkTheme ? 229.0 : 30.0) / 255.0 alpha:1];
        id current = OWHeaderGet(title, @"textColor");
        if (![current isEqual:light]) {
            ((void (*)(id, SEL, UIColor *))objc_msgSend)(title, NSSelectorFromString(@"setTextColor:"), light);
            changed = YES;
        }
    }
    if (!changed) return;
    OWSearchMark(OWSearchHeaderRestyled);
    OWHeaderInsets(title, 19.5, 8);
    OWHeaderInsets(buttonTitle, 11.5, 0);
    [header setNeedsLayout];
}

%group OWSearchHeaders
// iPhone с iOS 17 рисует заголовок как строку списка (UIListContentConfiguration) в скруглённой секции;
// в 13.4.1 его рисует метка — просим именно такой вариант
%hook SearchUITableHeaderView
- (void)updateWithSection:(id)section isExpanded:(BOOL)expanded usesInsetRoundedSection:(BOOL)rounded {
    %orig(section, expanded, NO);
    OWHeaderRestyle((UIView *)self);
}
%end
// В iOS 17.4.1 заголовок раздела («Siri Suggestions») — общий класс SearchUITableHeaderViewShared:
// его используют и таблица, и коллекция
%hook SearchUITableHeaderViewShared
- (void)layoutSubviews {
    OWHeaderRestyle((UIView *)self);
    %orig;
    // iOS 17.4.1 задаёт текст заголовка через UIListContentConfiguration уже после раскладки
    __weak UIView *weak = (UIView *)self;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *header = weak;
        if (header) OWHeaderRestyle(header);
    });
}
%end
%end

// Поле поиска как в 13.4.1 (размеры из SpotlightUI 13.4.1, SPUITextField):
//  - текст начинается с x=30, на 1 ниже, и сужен: ширина = ширина - (30 - x) - 4;
//  - кнопка очистки сдвинута на 2 влево (в письме справа налево — на 1);
//  - микрофон занимает место кнопки очистки, высота — высота его картинки dictation_mic_button,
//    по вертикали он выровнен по центру кнопки очистки.
// В iOS 17.4.1 для обычного телефона (без плавающего окна и нижнего поля) этих сдвигов нет.
static BOOL OWFieldPlain(void) {
    if ([UIApplication.sharedApplication userInterfaceLayoutDirection] == UIUserInterfaceLayoutDirectionRightToLeft) return NO;
    // поле перенесено наверх, как в 13.4.1: метрики 13.4.1 нужны именно ему
    if (sSearchTop) return YES;
    Class defaults = NSClassFromString(@"SPUIDefaults");
    for (NSString *name in @[@"enableFloatingWindow", @"bottomSearchFieldEnabled"]) {
        SEL selector = NSSelectorFromString(name);
        if ([defaults respondsToSelector:selector] && ((BOOL (*)(id, SEL))objc_msgSend)(defaults, selector)) return NO;
    }
    return YES;
}

static UIImage *OWFieldMicImage(void) {
    SEL kit = NSSelectorFromString(@"kitImageNamed:");
    if (![UIImage respondsToSelector:kit]) return nil;
    return ((UIImage *(*)(id, SEL, NSString *))objc_msgSend)(UIImage.class, kit, @"dictation_mic_button");
}

static CGRect OWFieldUIKitClear(id field, CGRect bounds) {
    SEL selector = NSSelectorFromString(@"clearButtonRectForBounds:");
    IMP imp = class_getMethodImplementation(class_getSuperclass(NSClassFromString(@"SPUITextField")), selector);
    return ((CGRect (*)(id, SEL, CGRect))imp)(field, selector, bounds);
}

%group OWSearchFieldMetrics
%hook SPUITextField
- (CGRect)_shiftedBoundsForText:(CGRect)rect {
    if (!OWFieldPlain()) return %orig;
    OWSearchMark(OWSearchMetrics);
    return CGRectMake(30, 1, rect.size.width - (30 - rect.origin.x) - 4, rect.size.height);
}
// SPUITextField leftViewRectForBounds: в iOS 17 при нижнем поле сдвигает лупу на 7 pt вправо (+7), в 13.4.1 сдвига нет;
// поле у нас сверху, поэтому сдвиг убираем
- (CGRect)leftViewRectForBounds:(CGRect)bounds {
    CGRect rect = %orig;
    if (!OWFieldPlain()) return rect;
    Class defaults = NSClassFromString(@"SPUIDefaults");
    SEL bottom = NSSelectorFromString(@"bottomSearchFieldEnabled"), floating = NSSelectorFromString(@"enableFloatingWindow");
    BOOL isBottom = [defaults respondsToSelector:bottom] && ((BOOL (*)(id, SEL))objc_msgSend)(defaults, bottom);
    BOOL isFloating = [defaults respondsToSelector:floating] && ((BOOL (*)(id, SEL))objc_msgSend)(defaults, floating);
    if (isBottom && !isFloating) rect.origin.x -= 7;
    return rect;
}
- (CGRect)clearButtonRectForBounds:(CGRect)bounds {
    CGRect rect = %orig;
    if (OWFieldPlain()) rect.origin.x -= 2;
    return rect;
}
- (CGRect)rightViewRectForBounds:(CGRect)bounds {
    UIImage *mic = OWFieldMicImage();
    if (!mic || !OWFieldPlain()) return %orig;
    CGRect clear = OWFieldUIKitClear(self, bounds);
    CGFloat height = mic.size.height;
    OWSearchMark(OWSearchMic);
    return CGRectMake(clear.origin.x, clear.origin.y - 0.5 * (height - clear.size.height), clear.size.width, height);
}
- (void)resetMicrophoneButtonWithScale:(NSInteger)scale {
    %orig;
    UIImage *mic = OWFieldMicImage();
    UIView *right = [(UITextField *)self rightView];
    if (!mic || !OWFieldPlain() || ![right isKindOfClass:UIButton.class]) return;
    UIButton *button = (UIButton *)right;
    SEL config = NSSelectorFromString(@"configuration"), setConfig = NSSelectorFromString(@"setConfiguration:");
    if ([button respondsToSelector:config] && [button respondsToSelector:setConfig] && ((id (*)(id, SEL))objc_msgSend)(button, config))
        ((void (*)(id, SEL, id))objc_msgSend)(button, setConfig, nil);
    [button setImage:[mic imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
    button.contentMode = UIViewContentModeCenter;
    [(UITextField *)self setNeedsLayout];
}
%end
%end

// Окно результатов: в 13.4.1 ширина плашки секции = ширина экрана − 16, то есть по 8 pt с каждой стороны
// (+[SearchUI idealPlatterWidthForOrientation:] = _referenceBounds.width − 16; -[SearchUITableViewController
// updateLayoutMarginsWithSize:orientation:] ставит _sectionContentInset = (ширина − платформа) / 2, не меньше 8).
// В iOS 17 строки и заголовки секций лежат в SearchUICollectionViewLayout со своими отступами.
static const CGFloat OWSearchSideInset = 8;

static UICollectionViewLayoutAttributes *OWInsetAttributes(UICollectionViewLayoutAttributes *attributes, UICollectionView *view) {
    if (!attributes || !view || attributes.representedElementCategory == UICollectionElementCategoryDecorationView) return attributes;
    CGFloat width = view.bounds.size.width;
    if (width < 100) return attributes;
    CGRect frame = attributes.frame;
    // только плашки секций и заголовки на всю ширину; горизонтальные ряды и сетки остаются как есть
    if (frame.size.width < width * 0.7) return attributes;
    CGFloat target = width - 2 * OWSearchSideInset;
    if (fabs(frame.origin.x - OWSearchSideInset) < 0.5 && fabs(frame.size.width - target) < 0.5) return attributes;
    UICollectionViewLayoutAttributes *copy = [attributes copy];
    frame.origin.x = OWSearchSideInset;
    frame.size.width = target;
    copy.frame = frame;
    OWSearchMark(OWSearchWide);
    return copy;
}

// Заголовок секции в 13.4.1 лежит на всю ширину экрана: SearchUITableHeaderView containerView:willMeasureArrangedSubviewsFit...
// ставит ему отступы standardTableCellContentInset (16) + 0,5, то есть текст стоит в 16,5 pt от края экрана.
// Плашка отступает на 8 pt, заголовок — нет.
static UICollectionViewLayoutAttributes *OWFullWidthHeader(UICollectionViewLayoutAttributes *attributes, UICollectionView *view) {
    if (!attributes || !view || attributes.representedElementCategory != UICollectionElementCategorySupplementaryView) return attributes;
    CGFloat width = view.bounds.size.width;
    if (width < 100) return attributes;
    CGRect frame = attributes.frame;
    if (frame.size.width < width * 0.7) return attributes;
    if (fabs(frame.origin.x) < 0.5 && fabs(frame.size.width - width) < 0.5) return attributes;
    UICollectionViewLayoutAttributes *copy = [attributes copy];
    frame.origin.x = 0;
    frame.size.width = width;
    copy.frame = frame;
    return copy;
}

%group OWSearchInset
%hook SearchUICollectionViewLayout
- (UICollectionViewLayoutAttributes *)layoutAttributesForItemAtIndexPath:(NSIndexPath *)path {
    return OWInsetAttributes(%orig, ((UICollectionViewLayout *)self).collectionView);
}
- (UICollectionViewLayoutAttributes *)layoutAttributesForSupplementaryViewOfKind:(NSString *)kind atIndexPath:(NSIndexPath *)path {
    return OWFullWidthHeader(%orig, ((UICollectionViewLayout *)self).collectionView);
}
- (NSArray *)layoutAttributesForElementsInRect:(CGRect)rect {
    NSArray *original = %orig;
    UICollectionView *view = ((UICollectionViewLayout *)self).collectionView;
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:original.count];
    for (UICollectionViewLayoutAttributes *attributes in original) {
        BOOL header = attributes.representedElementCategory == UICollectionElementCategorySupplementaryView;
        [result addObject:header ? OWFullWidthHeader(attributes, view) : OWInsetAttributes(attributes, view)];
    }
    return result;
}
%end
%end

// Плашки секций: в 13.4.1 их рисует UIKit как «inset rounded» секции таблицы (в SearchUI своего числа нет),
// радиус — как у inset grouped списка iOS 13, 10 pt. В iOS 17.4.1 плашка — backgroundPlatterView ячейки.
static const CGFloat OWSearchPlatterRadius = 13;

// Цвет плашки по теме, как TLKAppearance platterColor в 13.4.1: в светлой теме (TLKVibrantLightAppearance) белый с альфой 0,84,
// в тёмной (TLKVibrantDarkAppearance) белый с альфой 0,14 — это уже даёт родная плашка iOS 17 (TLKProminenceView), её не трогаем.
// Цвет задаётся обычным backgroundColor плашки (SearchUIBackgroundColorView), без приватного setColor:
static BOOL OWSearchSystemDark(UIView *plate) {
    // тема системы, а не окна: окно Spotlight может быть принудительно светлым или тёмным
    id style = CFBridgingRelease(CFPreferencesCopyValue(CFSTR("AppleInterfaceStyle"), kCFPreferencesAnyApplication,
        kCFPreferencesCurrentUser, kCFPreferencesAnyHost));
    if ([style isKindOfClass:NSString.class]) return [style caseInsensitiveCompare:@"Dark"] == NSOrderedSame;
    return plate.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
}

static void OWSearchPlateTheme(UIView *plate) {
    BOOL dark = OWSearchSystemDark(plate);
    SEL platterSel = NSSelectorFromString(@"platterView");
    id inner = [plate respondsToSelector:platterSel] ? ((id (*)(id, SEL))objc_msgSend)(plate, platterSel) : nil;
    // 13.4.1: светлая тема — белый α0,84, тёмная — белый α0,14; родную плашку iOS 17 прячем в обеих
    UIColor *color = [UIColor colorWithWhite:1 alpha:dark ? 0.14 : 0.84];
    if (![plate.backgroundColor isEqual:color]) plate.backgroundColor = color;
    plate.layer.cornerRadius = OWSearchPlatterRadius;
    plate.layer.cornerCurve = kCACornerCurveContinuous;
    if ([inner isKindOfClass:UIView.class] && !((UIView *)inner).hidden) ((UIView *)inner).hidden = YES;
}

%group OWSearchPlateColor
%hook SearchUIBackgroundColorView
- (void)layoutSubviews {
    %orig;
    OWSearchPlateTheme((UIView *)(id)self);
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    %orig;
    OWSearchPlateTheme((UIView *)(id)self);
    [(UIView *)(id)self setNeedsLayout];
}
%end
%end

%group OWSearchPlatter
%hook SearchUICollectionViewCell
// радиус углов плашки и содержимого: как у уведомлений в твике (kRadius = 13); iOS 17 передаёт сюда свои значения
- (void)updateCornerRadius:(double)radius {
    %orig(OWSearchPlatterRadius);
}
- (void)layoutSubviews {
    %orig;
    SEL getter = NSSelectorFromString(@"backgroundPlatterView");
    if (![(id)self respondsToSelector:getter]) return;
    UIView *platter = ((UIView *(*)(id, SEL))objc_msgSend)(self, getter);
    if (![platter isKindOfClass:UIView.class]) return;
    platter.layer.cornerRadius = OWSearchPlatterRadius;
    platter.layer.cornerCurve = kCACornerCurveContinuous;
}
%end
%end

// Ряд иконок приложений. В 13.4.1 (SearchUIAppIconsRowView) 4 иконки лежат в плашке шириной «экран − 16»: вокруг каждой
// иконки поровну пружин, то есть расстояние между иконками g = (ширина плашки − 4·размер) / 4, а от края плашки — g / 2.
// В iOS 17.4.1 иконки ставятся от края на (preferredHorizontalPlatterInsetForAppIcons + standardTableCellContentInset)
// с промежутком (ширина экрана − 2·отступ − 4·размер) / 3. Подбираем отступ так, чтобы края и промежутки совпали:
// отступ от края экрана = 8 + g / 2.
%group OWSearchIcons
%hook SearchUIAppIconUtilities
+ (double)preferredHorizontalPlatterInsetForAppIcons {
    double original = %orig;
    id me = (id)self;
    Class utils = NSClassFromString(@"SearchUIUtilities");
    SEL ipad = NSSelectorFromString(@"isIpad"), content = NSSelectorFromString(@"standardTableCellContentInset");
    SEL size = NSSelectorFromString(@"appIconItemSize"), count = NSSelectorFromString(@"numberOfAppIconsPerRow");
    if (![utils respondsToSelector:ipad] || ((BOOL (*)(id, SEL))objc_msgSend)((id)utils, ipad)) return original;
    if (![utils respondsToSelector:content] || ![me respondsToSelector:size] || ![me respondsToSelector:count]) return original;
    double cell = ((double (*)(id, SEL))objc_msgSend)((id)utils, content);
    CGSize icon = ((CGSize (*)(id, SEL))objc_msgSend)(me, size);
    NSInteger per = ((NSInteger (*)(id, SEL))objc_msgSend)(me, count);
    SEL reference = NSSelectorFromString(@"_referenceBounds");
    UIScreen *screen = UIScreen.mainScreen;
    CGFloat width = [screen respondsToSelector:reference] ? ((CGRect (*)(id, SEL))objc_msgSend)(screen, reference).size.width : screen.bounds.size.width;
    if (per < 2 || icon.width <= 0 || width < 200) return original;
    double gap = (width - 2 * OWSearchSideInset - per * icon.width) / per;
    // на устройстве (0.0.4) крайняя иконка стоит в 8 + отступ от края экрана, то есть отступ считается от плашки, а не от
    // края экрана и без standardTableCellContentInset: для 13.4.1 нужно gap / 2 от края плашки
    (void)cell;
    double inset = gap / 2;
    return inset > 0 ? inset : 0;
}
%end
%end

// ---------- Закреплённые приложения на месте «Siri Suggestions» ----------
// В iOS 17.4.1 ряд SearchUIAppIconsRowView держит 4 иконки (+numberOfIcons) и получает массив SFSearchResult;
// SearchUIHomeScreenAppIconView -updateWithRowModel: берёт идентификатор приложения из результата (identifier).
// Первые четыре закреплённых подставляются вместо результатов системы, остальные четыре рисуются вторым рядом
// ниже. Список кладёт в настройки com.apple.Spotlight SpringBoard (ключ OWPinned); пока он пуст, ряд системный.
static const void *kOWPinBundle = &kOWPinBundle;
static const void *kOWPinExtras = &kOWPinExtras;
static const void *kOWPinActive = &kOWPinActive;

// Журнал закреплённых приложений и календаря: пишется в настройки Spotlight (ключ OWPinLog) и в текст отчёта
static void OWPinLog(NSString *line) {
    static NSMutableArray *lines;
    static NSMutableSet *seen;
    if (!lines) { lines = [NSMutableArray array]; seen = [NSMutableSet set]; }
    if ([seen containsObject:line] || lines.count >= 60) return;
    [seen addObject:line];
    [lines addObject:line];
    NSString *text = [lines componentsJoinedByString:@"\n"];
    CFPreferencesSetAppValue((__bridge CFStringRef)[@"OWPinLog." stringByAppendingString:NSProcessInfo.processInfo.processName ?: @"?"],
        (__bridge CFStringRef)text, CFSTR("com.apple.Spotlight"));
    id old = CFBridgingRelease(CFPreferencesCopyAppValue(kOWSearchText, CFSTR("com.apple.Spotlight")));
    if (![old isKindOfClass:NSString.class] || ![(NSString *)old length] || [(NSString *)old hasPrefix:@"OW15 pins log"])
        CFPreferencesSetAppValue(kOWSearchText, (__bridge CFStringRef)[@"OW15 pins log\n" stringByAppendingString:text], CFSTR("com.apple.Spotlight"));
    CFPreferencesAppSynchronize(CFSTR("com.apple.Spotlight"));
}

static NSArray *OWPinsList(void) {
    CFPreferencesAppSynchronize(CFSTR("com.apple.Spotlight"));
    id value = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("OWPinned"), CFSTR("com.apple.Spotlight")));
    // SpringBoard читает список сам; Spotlight — из настроек, куда его кладёт SpringBoard
    NSArray *file = [NSArray arrayWithContentsOfFile:@"/var/mobile/Library/OldWallpaper15/Pinned.plist"];
    NSArray *list = file.count ? file : ([value isKindOfClass:NSArray.class] ? value : nil);
    NSMutableArray *out = [NSMutableArray array];
    for (id item in list)
        if ([item isKindOfClass:NSString.class] && [(NSString *)item length] && out.count < 8) [out addObject:item];
    return out;
}

// закреплённые подставляются только при пустом запросе: иначе ряд показывает настоящие результаты
static BOOL OWPinsQueryEmpty(UIView *view) {
    UIWindow *window = view.window;
    if (!window) return YES;
    NSMutableArray *queue = [NSMutableArray arrayWithObject:window];
    int steps = 0;
    while (queue.count && steps++ < 400) {
        UIView *next = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if ([next isKindOfClass:UITextField.class]) return [(UITextField *)next text].length == 0;
        [queue addObjectsFromArray:next.subviews];
    }
    return YES;
}

static id OWPinResult(NSString *bundle) {
    Class results = NSClassFromString(@"SFSearchResult");
    SEL ident = NSSelectorFromString(@"setIdentifier:");
    if (!results || ![results instancesRespondToSelector:ident]) return nil;
    id result = [[results alloc] init];
    ((void (*)(id, SEL, id))objc_msgSend)(result, ident, bundle);
    return result;
}

static id OWPinModel(NSString *bundle) {
    Class models = NSClassFromString(@"SearchUIRowModel");
    SEL make = NSSelectorFromString(@"initWithResult:itemIdentifier:");
    id result = OWPinResult(bundle);
    if (!result || !models || ![models instancesRespondToSelector:make]) return nil;
    return ((id (*)(id, SEL, id, id))objc_msgSend)([models alloc], make, result, nil);
}

// запуск делает SpringBoard (у Spotlight нет права запускать приложения): настройка + уведомление
static void OWPinLaunch(NSString *bundle) {
    // два пути нажатия (жест и методы значка) могут сработать вместе: второй запуск подряд пропускается
    static CFAbsoluteTime last;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - last < 0.6) return;
    last = now;
    OWPinLog([@"launch requested: " stringByAppendingString:bundle ?: @"?"]);
    CFPreferencesSetAppValue(CFSTR("OWLaunch"), (__bridge CFStringRef)bundle, CFSTR("com.apple.Spotlight"));
    CFPreferencesAppSynchronize(CFSTR("com.apple.Spotlight"));
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        CFSTR("com.local.oldwallpaper15/spotlaunch"), NULL, NULL, YES);
}

void OWPinLogPublic(NSString *line) {
    OWPinLog(line);
}

// Нажатие на закреплённый значок: свой жест, потому что результат у него «пустой» и система его не запускает
static const void *kOWPinTapKey = &kOWPinTapKey;

@interface OWPinTap : NSObject
- (void)fire:(UITapGestureRecognizer *)gesture;
@end

@implementation OWPinTap
- (void)fire:(UITapGestureRecognizer *)gesture {
    NSString *bundle = objc_getAssociatedObject(gesture.view, kOWPinBundle);
    OWPinLog([@"tap gesture: " stringByAppendingString:bundle ?: @"-"]);
    if (bundle.length) OWPinLaunch(bundle);
}
@end

// высота второго ряда: иконка вместе с подписью и промежуток
static CGFloat OWPinStep(UIView *row) {
    NSArray *views = [(id)row valueForKey:@"iconViews"];
    UIView *first = [views.firstObject isKindOfClass:UIView.class] ? views.firstObject : nil;
    CGFloat height = first.frame.size.height;
    if (height <= 0 && first) height = [first sizeThatFits:CGSizeMake(200, 200)].height;
    return height > 0 ? height + 8 : 0;
}

static void OWPinsApply(UIView *row, NSArray *pins) {
    NSArray *views = [(id)row valueForKey:@"iconViews"];
    NSUInteger inRow = MIN(pins.count, (NSUInteger)4);
    for (NSUInteger i = 0; i < views.count; i++)
        objc_setAssociatedObject(views[i], kOWPinBundle, i < inRow ? pins[i] : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSUInteger extra = pins.count > 4 ? pins.count - 4 : 0;
    NSMutableArray *list = objc_getAssociatedObject(row, kOWPinExtras);
    if (!list) {
        list = [NSMutableArray array];
        objc_setAssociatedObject(row, kOWPinExtras, list, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    Class icons = NSClassFromString(@"SearchUIHomeScreenAppIconView");
    SEL delegate = NSSelectorFromString(@"setEngagementDelegate:"), update = NSSelectorFromString(@"updateWithRowModel:");
    while (extra > list.count && list.count < 4 && icons) {
        UIView *icon = [[icons alloc] init];
        if (!icon) break;
        if ([icon respondsToSelector:delegate]) ((void (*)(id, SEL, id))objc_msgSend)(icon, delegate, row);
        [row addSubview:icon];
        [list addObject:icon];
    }
    for (NSUInteger i = 0; i < list.count; i++) {
        UIView *icon = list[i];
        id model = i < extra ? OWPinModel(pins[4 + i]) : nil;
        if (model && [icon respondsToSelector:update]) {
            ((void (*)(id, SEL, id))objc_msgSend)(icon, update, model);
            objc_setAssociatedObject(icon, kOWPinBundle, pins[4 + i], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            icon.hidden = NO;
        } else {
            objc_setAssociatedObject(icon, kOWPinBundle, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            icon.hidden = YES;
        }
    }
    BOOL was = [objc_getAssociatedObject(row, kOWPinActive) boolValue], now = extra > 0;
    objc_setAssociatedObject(row, kOWPinActive, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [row setNeedsLayout];
    if (was != now) {
        [row invalidateIntrinsicContentSize];
        UIView *up = row.superview;
        while (up && ![up isKindOfClass:UICollectionView.class]) up = up.superview;
        if (up) dispatch_async(dispatch_get_main_queue(), ^{
            [[(UICollectionView *)up collectionViewLayout] invalidateLayout];
        });
    }
}

// ---------- Значок календаря в поиске ----------
// На экране «Домой» значок рисует OWCalendarIcon (SpringBoard.x). В поиске поверх него оставался системный слой
// с «FRI» и жирной «4»: слои значка с картинкой календаря перерисовываются тем же способом, текстовые слои скрываются.
UIImage *OWCalendarIconPublic(UIImage *mask);
static const void *kOWCalDone = &kOWCalDone;

static void OWCalendarWalk(CALayer *layer, int depth) {
    if (depth > 8) return;
    id contents = layer.contents;
    if (contents && CFGetTypeID((__bridge CFTypeRef)contents) == CGImageGetTypeID()) {
        CGImageRef image = (__bridge CGImageRef)contents;
        size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
        // только квадратные картинки размером со значок: подпись «Calendar» шире и сюда не попадает
        if (width >= 100 && height > 0 && fabs((double)width / height - 1) < 0.1
            && objc_getAssociatedObject(layer, kOWCalDone) != contents) {
            CGFloat scale = layer.contentsScale > 0 ? layer.contentsScale : UIScreen.mainScreen.scale;
            UIImage *source = [UIImage imageWithCGImage:image scale:scale orientation:UIImageOrientationUp];
            UIImage *mine = OWCalendarIconPublic(source);
            if (mine.CGImage) {
                layer.contents = (__bridge id)mine.CGImage;
                objc_setAssociatedObject(layer, kOWCalDone, (__bridge id)mine.CGImage, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }
    if ([layer isKindOfClass:CATextLayer.class]) layer.hidden = YES;
    for (CALayer *sub in [layer.sublayers copy]) OWCalendarWalk(sub, depth + 1);
}

static void OWCalendarDescribeLayer(CALayer *layer, int depth, NSMutableString *out) {
    if (depth > 6) return;
    id contents = layer.contents;
    size_t width = (contents && CFGetTypeID((__bridge CFTypeRef)contents) == CGImageGetTypeID()) ? CGImageGetWidth((__bridge CGImageRef)contents) : 0;
    [out appendFormat:@"%*sL %@ %.0fx%.0f img=%zu%@\n", depth * 2, "", NSStringFromClass(layer.class),
        layer.bounds.size.width, layer.bounds.size.height, width, layer.hidden ? @" hidden" : @""];
    for (CALayer *sub in layer.sublayers) OWCalendarDescribeLayer(sub, depth + 1, out);
}

static void OWCalendarDescribeView(UIView *view, int depth, NSMutableString *out) {
    if (depth > 6) return;
    [out appendFormat:@"%*sV %@ %.0fx%.0f%@", depth * 2, "", NSStringFromClass(view.class), view.frame.size.width, view.frame.size.height,
        view.hidden ? @" hidden" : @""];
    if ([view isKindOfClass:UILabel.class]) [out appendFormat:@" text='%@'", [(UILabel *)view text]];
    [out appendString:@"\n"];
    for (UIView *sub in view.subviews) OWCalendarDescribeView(sub, depth + 1, out);
}

static void OWCalendarFix(UIView *view) {
    @try {
        id icon = [view respondsToSelector:NSSelectorFromString(@"icon")] ? [view valueForKey:@"icon"] : nil;
        SEL bundle = NSSelectorFromString(@"applicationBundleID");
        if (!icon || ![icon respondsToSelector:bundle]) {
            OWPinLog([@"icon view without icon: " stringByAppendingString:NSStringFromClass(view.class)]);
            return;
        }
        id name = ((id (*)(id, SEL))objc_msgSend)(icon, bundle);
        OWPinLog([NSString stringWithFormat:@"icon view %@ bundle=%@", NSStringFromClass(view.class), name]);
        if (![name isEqual:@"com.apple.mobilecal"]) return;
        static BOOL described;
        if (!described) {
            described = YES;
            NSMutableString *tree = [NSMutableString stringWithString:@"calendar tree:\n"];
            OWCalendarDescribeView(view, 0, tree);
            [tree appendString:@"layers:\n"];
            OWCalendarDescribeLayer(view.layer, 0, tree);
            OWPinLog(tree);
        }
        OWCalendarWalk(view.layer, 0);
    } @catch (NSException *e) {}
}

%group OWSearchCalendar
%hook SearchUIHomeScreenAppIconView
- (void)layoutSubviews {
    %orig;
    OWCalendarFix((UIView *)(id)self);
}
- (void)updateWithRowModel:(id)model {
    %orig;
    OWCalendarFix((UIView *)(id)self);
}
- (void)iconImageViewDidEndAsynchronousImageLoadForIcon:(id)icon {
    %orig;
    OWCalendarFix((UIView *)(id)self);
}
%end
%end

// В iOS 17.4.1 «Siri Suggestions» — это SearchUIMultiResultCollectionViewCell с коллекцией ячеек приложений;
// список приложений лежит в модели строки (multiResults). Подмена его на закреплённые даёт и два ряда, и «Show Less».
static void OWPinSwap(id model, UIView *view) {
    @try {
        SEL set = NSSelectorFromString(@"setMultiResults:"), get = NSSelectorFromString(@"multiResults");
        if (!model || ![model respondsToSelector:set]) {
            OWPinLog([@"swap: no setMultiResults on " stringByAppendingString:NSStringFromClass([model class]) ?: @"nil"]);
            return;
        }
        NSArray *old = [model respondsToSelector:get] ? ((id (*)(id, SEL))objc_msgSend)(model, get) : nil;
        BOOL empty = OWPinsQueryEmpty(view);
        NSArray *pins = empty ? OWPinsList() : nil;
        OWPinLog([NSString stringWithFormat:@"swap: view=%@ old=%lu empty=%d pins=%lu", NSStringFromClass(view.class),
            (unsigned long)old.count, empty, (unsigned long)pins.count]);
        if (!pins.count) return;
        NSMutableArray *results = [NSMutableArray array];
        for (NSString *bundle in pins) {
            id one = OWPinResult(bundle);
            if (one) [results addObject:one];
        }
        if (results.count != pins.count) return;
        ((void (*)(id, SEL, id))objc_msgSend)(model, set, results);
        OWPinLog([NSString stringWithFormat:@"swap done: %lu", (unsigned long)results.count]);
    } @catch (NSException *e) {
        OWPinLog([@"swap exception: " stringByAppendingString:e.reason ?: @"?"]);
    }
}

%group OWSearchPins
%hook SearchUIMultiResultCollectionViewCell
- (void)updateWithRowModel:(id)model {
    OWPinSwap(model, (UIView *)(id)self);
    %orig(model);
}
%end
%hook SearchUIMultiResultCollectionView
- (void)updateWithRowModel:(id)model {
    OWPinSwap(model, (UIView *)(id)self);
    %orig(model);
}
%end
%hook SearchUIAppIconsRowView
- (void)updateWithResultsForRow:(id)results {
    UIView *row = (UIView *)(id)self;
    NSArray *pins = nil;
    OWPinLog([NSString stringWithFormat:@"row hook: results=%@ count=%ld", NSStringFromClass([results class]),
        (long)([results respondsToSelector:@selector(count)] ? [results count] : -1)]);
    @try {
        BOOL empty = OWPinsQueryEmpty(row);
        pins = empty ? OWPinsList() : nil;
        OWPinLog([NSString stringWithFormat:@"queryEmpty=%d pinsList=%lu", empty, (unsigned long)pins.count]);
    } @catch (NSException *e) { pins = nil; OWPinLog([@"row exception: " stringByAppendingString:e.reason ?: @"?"]); }
    NSMutableArray *first = [NSMutableArray array];
    for (NSUInteger i = 0; i < MIN(pins.count, (NSUInteger)4); i++) {
        id one = OWPinResult(pins[i]);
        if (one) [first addObject:one];
    }
    OWPinLog([NSString stringWithFormat:@"pins=%lu resolved=%lu", (unsigned long)pins.count, (unsigned long)first.count]);
    if (!pins.count || first.count != MIN(pins.count, (NSUInteger)4)) {
        %orig;
        @try { OWPinsApply(row, nil); } @catch (NSException *e) {}
        return;
    }
    %orig(first);
    @try { OWPinsApply(row, pins); } @catch (NSException *e) {}
}
- (CGSize)sizeThatFits:(CGSize)size {
    CGSize fitted = %orig;
    if ([objc_getAssociatedObject(self, kOWPinActive) boolValue]) fitted.height += OWPinStep((UIView *)(id)self);
    return fitted;
}
- (void)layoutSubviews {
    %orig;
    NSArray *list = objc_getAssociatedObject(self, kOWPinExtras);
    if (!list.count || ![objc_getAssociatedObject(self, kOWPinActive) boolValue]) return;
    UIView *row = (UIView *)(id)self;
    NSArray *views = [(id)row valueForKey:@"iconViews"];
    CGFloat step = OWPinStep(row);
    UIView *first = [views.firstObject isKindOfClass:UIView.class] ? views.firstObject : nil;
    if (!first || step <= 0) return;
    // ряд системы мог встать по центру увеличенной высоты: возвращаем его наверх
    CGFloat top = first.frame.origin.y, height = first.frame.size.height;
    if (top > 0.5 && fabs(top - (row.bounds.size.height - height) / 2) < 1.5) {
        for (UIView *icon in views) icon.frame = CGRectOffset(icon.frame, 0, -step / 2);
    }
    for (NSUInteger i = 0; i < list.count && i < views.count; i++) {
        UIView *icon = list[i];
        if (!icon.hidden) icon.frame = CGRectOffset(((UIView *)views[i]).frame, 0, step);
    }
}
%end
%hook SearchUIHomeScreenAppIconView
- (void)updateWithRowModel:(id)model {
    %orig;
    NSString *bundle = nil;
    @try {
        SEL identifying = NSSelectorFromString(@"identifyingResult"), identifier = NSSelectorFromString(@"identifier");
        id result = [model respondsToSelector:identifying] ? ((id (*)(id, SEL))objc_msgSend)(model, identifying) : nil;
        id ident = [result respondsToSelector:identifier] ? ((id (*)(id, SEL))objc_msgSend)(result, identifier) : nil;
        if ([ident isKindOfClass:NSString.class] && OWPinsQueryEmpty((UIView *)(id)self) && [OWPinsList() containsObject:ident])
            bundle = ident;
        OWPinLog([NSString stringWithFormat:@"icon model: id=%@ pinned=%d", ident, bundle != nil]);
    } @catch (NSException *e) {}
    objc_setAssociatedObject(self, kOWPinBundle, bundle, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (bundle && !objc_getAssociatedObject(self, kOWPinTapKey)) {
        OWPinTap *target = [OWPinTap new];
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:target action:@selector(fire:)];
        tap.cancelsTouchesInView = NO;
        [(UIView *)(id)self addGestureRecognizer:tap];
        objc_setAssociatedObject(self, kOWPinTapKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
- (void)iconTapped:(id)sender {
    NSString *bundle = objc_getAssociatedObject(self, kOWPinBundle);
    if (bundle.length) { OWPinLog([@"tap method: " stringByAppendingString:bundle]); OWPinLaunch(bundle); return; }
    %orig;
}
- (void)iconTapped:(id)sender modifierFlags:(NSInteger)flags {
    NSString *bundle = objc_getAssociatedObject(self, kOWPinBundle);
    if (bundle.length) { OWPinLog([@"tap method: " stringByAppendingString:bundle]); OWPinLaunch(bundle); return; }
    %orig;
}
- (void)launchIcon {
    NSString *bundle = objc_getAssociatedObject(self, kOWPinBundle);
    if (bundle.length) { OWPinLog([@"tap method: " stringByAppendingString:bundle]); OWPinLaunch(bundle); return; }
    %orig;
}
- (void)icon:(id)icon launchFromLocation:(id)location context:(id)context {
    NSString *bundle = objc_getAssociatedObject(self, kOWPinBundle);
    if (bundle.length) { OWPinLog([@"tap method: " stringByAppendingString:bundle]); OWPinLaunch(bundle); return; }
    %orig;
}
%end
%end

static void OWInitCalendar(void) {
    if (NSClassFromString(@"SearchUIHomeScreenAppIconView")) %init(OWSearchCalendar);
}

static void OWInitPins(void) {
    if (NSClassFromString(@"SearchUIAppIconsRowView")) %init(OWSearchPins);
}

%ctor {
    if (!OWFeatureOn(@"search")) return;
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
        %init(OWSearchSpringBoard);
        // в iOS 17 строка «Siri Suggestions» рисуется в самом SpringBoard
        dlopen("/System/Library/PrivateFrameworks/SearchUI.framework/SearchUI", RTLD_NOW);
        OWPinLog([NSString stringWithFormat:@"springboard: rowView=%d iconView=%d calImage=%d cardSection=%d",
            NSClassFromString(@"SearchUIAppIconsRowView") != nil, NSClassFromString(@"SearchUIHomeScreenAppIconView") != nil,
            NSClassFromString(@"SearchUICalendarIconImage") != nil, NSClassFromString(@"SearchUIAppIconCardSectionView") != nil]);
        OWInitPins();
        OWInitCalendar();
        return;
    }
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.Spotlight"]) return;
    notify_register_check(kOWSearchState, &sSearchToken);
    if ([NSUserDefaults.standardUserDefaults boolForKey:kOWSearchBroken]) {
        // раньше это отключало поиск навсегда; теперь системный поиск остаётся на один запуск
        [NSUserDefaults.standardUserDefaults setBool:NO forKey:kOWSearchBroken];
        [NSUserDefaults.standardUserDefaults setInteger:0 forKey:kOWSearchPending];
        [NSUserDefaults.standardUserDefaults synchronize];
        OWSearchMark(OWSearchLoaded | OWSearchGaveUp);
        return;
    }
    OWSearchMark(OWSearchLoaded);
    if ([NSUserDefaults.standardUserDefaults integerForKey:kOWSearchPending] >= 2) {
        OWSearchStep(@"gaveUpAfterCrashes");
        [NSUserDefaults.standardUserDefaults setInteger:0 forKey:kOWSearchPending];
        [NSUserDefaults.standardUserDefaults synchronize];
        OWSearchMark(OWSearchGaveUp);
        return;
    }
    OWSearchStep(@"launch");
    OWSearchWrite(@"search: loaded, not opened yet");
    for (NSString *name in @[@"SpotlightUIShared", @"SpotlightUI", @"SpotlightUIInternal"]) {
        NSString *path = [NSString stringWithFormat:@"/System/Library/PrivateFrameworks/%@.framework/%@", name, name];
        dlopen(path.fileSystemRepresentation, RTLD_NOW);
    }
    if (!NSClassFromString(@"SPUIUnifiedFieldViewController") || !NSClassFromString(@"SPUISearchHeader")
        || !NSClassFromString(@"SPUINavigationController") || !NSClassFromString(@"SPUISearchViewController")
        || !NSClassFromString(@"SPUITextField")) return;
    OWSearchMark(OWSearchFieldClass | OWSearchHooked);
    %init(OWSearch);
    dlopen("/System/Library/PrivateFrameworks/SearchUI.framework/SearchUI", RTLD_NOW);
    if (NSClassFromString(@"SearchUITableHeaderViewShared")) %init(OWSearchHeaders);
    if (NSClassFromString(@"SPUITextField")) %init(OWSearchFieldMetrics);
    if (NSClassFromString(@"SearchUICollectionViewLayout")) %init(OWSearchInset);
    if (NSClassFromString(@"SearchUICollectionViewCell")) %init(OWSearchPlatter);
    if (NSClassFromString(@"SearchUIBackgroundColorView")) %init(OWSearchPlateColor);
    if (NSClassFromString(@"SearchUIAppIconUtilities")) %init(OWSearchIcons);
    OWInitPins();
    OWInitCalendar();
}
