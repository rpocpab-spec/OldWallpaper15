// «Телефон» как в iOS 13: экран вызова, карточка контакта и таблицы. Таблицы идут от края до края. iOS 17
// строит их скруглёнными вставками (InsetGrouped), здесь они становятся обычными сгруппированными (Grouped);
// сама CNContactView в 13.4.1 просит именно этот стиль.
#import <UIKit/UIKit.h>
#import <notify.h>
#import <dlfcn.h>

static const char *kOWPhoneState = "com.local.oldwallpaper15.phone";
static int sPhoneToken = NOTIFY_TOKEN_INVALID;
static uint64_t sPhoneFlags;

enum { OWPhoneLoaded = 1, OWPhoneTable = 2, OWPhoneList = 4, OWPhoneCard = 8, OWPhoneCardOff = 16,
       OWPhoneButtons = 32, OWPhoneLines = 64, OWPhoneRecents = 128, OWPhoneRecentsOff = 256 };

// экран вызова живёт в отдельной программе, у него своё состояние
static const char *kOWCallState = "com.local.oldwallpaper15.incall";
static int sCallToken = NOTIFY_TOKEN_INVALID;
enum { OWCallLoaded = 1, OWCallClass = 2, OWCallAsked = 4, OWCallOff = 8, OWCallGlyphs = 16 };
static uint64_t sCallFlags;
static NSString *const kOWCallPending = @"OWCallPending190";

static void OWCallMark(uint64_t flag) {
    if ((sCallFlags & flag) == flag) return;
    sCallFlags |= flag;
    if (sCallToken != NOTIFY_TOKEN_INVALID) notify_set_state(sCallToken, sCallFlags);
}

// страховка: если «Телефон» трижды подряд не прожил пяти секунд после открытия карточки,
// карточка контакта остаётся системной
static NSString *const kOWCardPending = @"OWCardPending190";

static void OWCardArm(void) {
    static BOOL armed;
    if (armed) return;
    armed = YES;
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    [store setInteger:[store integerForKey:kOWCardPending] + 1 forKey:kOWCardPending];
    [store synchronize];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [NSUserDefaults.standardUserDefaults setInteger:0 forKey:kOWCardPending];
    });
}

static void OWPhoneMark(uint64_t flag) {
    if ((sPhoneFlags & flag) == flag) return;
    sPhoneFlags |= flag;
    if (sPhoneToken != NOTIFY_TOKEN_INVALID) notify_set_state(sPhoneToken, sPhoneFlags);
}

static uint64_t OWReadState(const char *name) {
    uint64_t state = 0;
    int token = NOTIFY_TOKEN_INVALID;
    if (notify_register_check(name, &token) == NOTIFY_STATUS_OK) {
        notify_get_state(token, &state);
        notify_cancel(token);
    }
    return state;
}

// часть отчёта SpringBoard
NSString *OWPhoneReport(void) {
    return [NSString stringWithFormat:@"phone: flags=%llu incall=%llu\n",
            OWReadState(kOWPhoneState), OWReadState(kOWCallState)];
}

%group OWPhone

%hook UITableView
- (id)initWithFrame:(CGRect)frame style:(UITableViewStyle)style {
    if (style == UITableViewStyleInsetGrouped) {
        OWPhoneMark(OWPhoneTable);
        style = UITableViewStyleGrouped;
    }
    return %orig(frame, style);
}
%end

%hook UICollectionLayoutListConfiguration
- (id)initWithAppearance:(UICollectionLayoutListAppearance)appearance {
    if (appearance == UICollectionLayoutListAppearanceInsetGrouped) {
        OWPhoneMark(OWPhoneList);
        appearance = UICollectionLayoutListAppearanceGrouped;
    }
    return %orig(appearance);
}
%end

%end

// В iOS 17 у карточки контакта есть и системный вид без «плашек»: круглые кнопки под
// аватаркой (стиль 4 — тот же залитый круг, что стиль 3 в 13.4.1) и обычная таблица
%group OWPhoneCardStyle
%hook CNContactStyle
- (long long)contactViewPlatterStyle {
    OWCardArm();
    OWPhoneMark(OWPhoneCard);
    return 0;
}
- (double)sectionCornerRadius {
    return 0;
}
- (double)sectionContentInset {
    return 0;
}
%end
%end

// iOS 17.4.1 держит внутри прежний экран вызова Apple: сетка 3×2 и отдельная красная кнопка
// завершения, отступы берутся из тех же таблиц, что в 13.4.1. Его выбирает этот признак
%group OWInCall
%hook CNKFeatures
- (BOOL)isButtonLayoutEnabled {
    OWCallMark(OWCallAsked);
    return NO;
}
%end
%end

// Круглые кнопки под аватаркой. Стили 6, 7, 10 и 11 в iOS 17 — прямоугольные плашки; стиль 4 —
// залитый круг 37×37 с подписью, его рисование совпадает со стилем 3 из 13.4.1
@interface CNActionView : UIView
- (long long)style;
- (UIView *)platterView;
- (BOOL)disabled;
@end

static long long OWRoundStyle(long long style) {
    if (style != 6 && style != 7 && style != 10 && style != 11) return style;
    OWCardArm();
    OWPhoneMark(OWPhoneButtons);
    return 4;
}

%group OWPhoneButtonStyle

%hook CNActionsView
- (void)setStyle:(long long)style {
    %orig(OWRoundStyle(style));
}
%end

%hook CNActionView
- (void)setStyle:(long long)style {
    %orig(OWRoundStyle(style));
}
- (void)updatePlatterViewStateAnimated:(BOOL)animated {
    %orig;
    // без своего цвета круг остался бы прозрачным
    if (self.style == 4 && !self.disabled && !self.platterView.backgroundColor)
        self.platterView.backgroundColor = self.tintColor;
}
- (void)containerViewDidLayoutArrangedSubviews:(id)container {
    %orig;
    // в 13.4.1 это обычная окружность, а не «непрерывное» скругление
    if (self.style == 4) self.platterView.layer.cornerCurve = kCACornerCurveCircular;
}
%end

%end

// Линии между разделами карточки. iOS 17 рисует нижнюю линию раздела только в «Контактах» на iPad,
// а в 13.4.1 она есть всегда; цвет и толщина системные в обеих версиях
%group OWPhoneSeparators
%hook CNContactContentDisplayViewController
- (BOOL)tableView:(UITableView *)table shouldDrawBottomSeparatorForSection:(long long)section {
    OWPhoneMark(OWPhoneLines);
    return YES;
}
%end
%end

%group OWPhoneSeparatorsUnitary
%hook CNContactContentUnitaryViewController
- (BOOL)tableView:(UITableView *)table shouldDrawBottomSeparatorForSection:(long long)section {
    OWPhoneMark(OWPhoneLines);
    return YES;
}
%end
%end

// Значки кнопок вызова. Имена символов в 13.4.1 и 17.4.1 совпадают, но рисунок и размер другие: берётся
// рисунок из набора символов самой iOS 13.4.1, стиль LargeTitle (34 pt) и средний масштаб
static NSString *const kOWGlyphs13 = @"/var/jb/Library/OldWallpaper15/Status/Glyphs13.bundle";
static int sCallGlyphDepth;

@interface UIImage (OWTelephony)
+ (NSString *)systemImageNameForSymbolType:(long long)type;
@end

static UIImage *OWCallGlyph(long long type) {
    if (sCallGlyphDepth <= 0 || ![UIImage respondsToSelector:@selector(systemImageNameForSymbolType:)]) return nil;
    NSString *name = [UIImage systemImageNameForSymbolType:type];
    NSBundle *bundle = [NSBundle bundleWithPath:kOWGlyphs13];
    if (!name.length || !bundle) return nil;
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:34
        weight:UIImageSymbolWeightRegular scale:UIImageSymbolScaleMedium];
    UIImage *image = [UIImage imageNamed:name inBundle:bundle withConfiguration:config];
    if (image) OWCallMark(OWCallGlyphs);
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

%group OWCallGlyphImages

%hook PHAudioCallControlsViewController
- (id)imageForControlType:(unsigned long long)type {
    sCallGlyphDepth++;
    id image = %orig;
    sCallGlyphDepth--;
    return image;
}
%end

%hook UIImage
+ (id)tpHierarchicalImageForSymbolType:(long long)type pointSize:(double)size {
    return OWCallGlyph(type) ?: %orig;
}
+ (id)tpHierarchicalImageForSymbolType:(long long)type pointSize:(double)size scale:(long long)scale {
    return OWCallGlyph(type) ?: %orig;
}
%end

%end

// Значок вкладки «Клавиши»: в 13.4.1 это своя картинка приложения (tabbar_keypad), в 17 — символ из точек
static NSString *const kOWTabKeypad = @"/var/jb/Library/OldWallpaper15/Phone/tabbar_keypad@2x.png";

%group OWPhoneKeypadIcon
%hook DialerController
+ (UIImage *)tabBarIconImage {
    UIImage *image = [UIImage imageWithContentsOfFile:kOWTabKeypad];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] ?: %orig;
}
%end
%end

// «Недавние»: в iOS 17.4.1 оставлены обе версии списка. По этому признаку берётся прежняя ячейка
// (MPLegacyRecentsTableViewCell) и прежняя сборка данных; значков-аватарок в 13.4.1 не было
static NSString *const kOWRecentsPending = @"OWRecentsPending190";

%group OWPhoneRecentsStyle
%hook TUFeatureFlags
- (BOOL)phoneRecentsEnabled {
    OWPhoneMark(OWPhoneRecents);
    return NO;
}
- (BOOL)phoneRecentsAvatarsEnabled {
    return NO;
}
%end
%end

// страховка: три запуска подряд короче десяти секунд — список остаётся системным
static void OWRecentsStart(void) {
    if (![NSClassFromString(@"TUFeatureFlags") instancesRespondToSelector:NSSelectorFromString(@"phoneRecentsEnabled")] ||
        !NSClassFromString(@"MPLegacyRecentsTableViewCell")) return;
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    NSInteger pending = [store integerForKey:kOWRecentsPending];
    if (pending >= 3) {
        OWPhoneMark(OWPhoneRecentsOff);
        return;
    }
    [store setInteger:pending + 1 forKey:kOWRecentsPending];
    [store synchronize];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [NSUserDefaults.standardUserDefaults setInteger:0 forKey:kOWRecentsPending];
    });
    %init(OWPhoneRecentsStyle);
}

// Отладочный снимок экрана: удержание тремя пальцами (1 с) копирует в буфер список элементов —
// классы, размеры, цвета и шрифты. Тексты, имена и номера в него не попадают
@interface OWSnapshot : NSObject <UIGestureRecognizerDelegate>
@end

static NSString *OWColorText(UIColor *color, UITraitCollection *traits) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!color || ![[color resolvedColorWithTraitCollection:traits] getRed:&r green:&g blue:&b alpha:&a] || a == 0) return nil;
    return [NSString stringWithFormat:@"%.0f,%.0f,%.0f,%.2f", r * 255, g * 255, b * 255, a];
}

static void OWSnapshotView(UIView *view, NSInteger depth, NSMutableString *out) {
    if (out.length > 60000 || depth > 40) return;
    CGRect r = [view convertRect:view.bounds toView:nil];
    [out appendFormat:@"%*s%@ %.1f %.1f %.1fx%.1f", (int)depth, "", NSStringFromClass(view.class),
        r.origin.x, r.origin.y, r.size.width, r.size.height];
    NSString *back = OWColorText(view.backgroundColor, view.traitCollection);
    if (back) [out appendFormat:@" bg=%@", back];
    if (view.layer.cornerRadius > 0) [out appendFormat:@" r=%.1f", view.layer.cornerRadius];
    if (view.alpha < 1) [out appendFormat:@" a=%.2f", view.alpha];
    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        [out appendFormat:@" font=%@/%.1f color=%@", label.font.fontName, label.font.pointSize,
            OWColorText(label.textColor, view.traitCollection)];
    }
    if (view.hidden) {
        [out appendString:@" hidden\n"];
        return;
    }
    [out appendString:@"\n"];
    for (UIView *child in view.subviews) OWSnapshotView(child, depth + 1, out);
}

@implementation OWSnapshot
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
        shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}
- (void)held:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan || ![gesture.view isKindOfClass:UIWindow.class]) return;
    UIWindow *window = (UIWindow *)gesture.view;
    NSMutableString *out = [NSMutableString stringWithFormat:@"OW snapshot %@ flags=%llu/%llu\n",
        NSBundle.mainBundle.bundleIdentifier, sPhoneFlags, sCallFlags];
    OWSnapshotView(window, 0, out);
    UIPasteboard.generalPasteboard.string = out;
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
}
@end

static void OWSnapshotStart(void) {
    static OWSnapshot *target;
    target = [OWSnapshot new];
    [NSNotificationCenter.defaultCenter addObserverForName:UIWindowDidBecomeVisibleNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
        UIWindow *window = note.object;
        if (![window isKindOfClass:UIWindow.class]) return;
        for (UIGestureRecognizer *gesture in window.gestureRecognizers)
            if ([gesture.delegate isKindOfClass:OWSnapshot.class]) return;
        UILongPressGestureRecognizer *held =
            [[UILongPressGestureRecognizer alloc] initWithTarget:target action:@selector(held:)];
        held.numberOfTouchesRequired = 3;
        held.minimumPressDuration = 1.0;
        held.cancelsTouchesInView = NO;
        held.delegate = target;
        [window addGestureRecognizer:held];
    }];
}

static void OWCallStart(void) {
    notify_register_check(kOWCallState, &sCallToken);
    sCallFlags = 0;
    OWCallMark(OWCallLoaded);
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    // страховка: два запуска подряд короче десяти секунд — экран вызова остаётся системным
    NSInteger pending = [store integerForKey:kOWCallPending];
    if (pending >= 2) {
        OWCallMark(OWCallOff);
        return;
    }
    dlopen("/System/Library/PrivateFrameworks/ConversationKit.framework/ConversationKit", RTLD_NOW);
    if (![NSClassFromString(@"CNKFeatures") instancesRespondToSelector:NSSelectorFromString(@"isButtonLayoutEnabled")]) return;
    OWCallMark(OWCallClass);
    [store setInteger:pending + 1 forKey:kOWCallPending];
    [store synchronize];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [NSUserDefaults.standardUserDefaults setInteger:0 forKey:kOWCallPending];
    });
    %init(OWInCall);
    if (NSClassFromString(@"PHAudioCallControlsViewController") &&
        [UIImage respondsToSelector:NSSelectorFromString(@"tpHierarchicalImageForSymbolType:pointSize:")])
        %init(OWCallGlyphImages);
}

%ctor {
    NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
    if ([bundle isEqualToString:@"com.apple.InCallService"]) {
        OWSnapshotStart();
        OWCallStart();
        return;
    }
    if (![bundle isEqualToString:@"com.apple.mobilephone"]) return;
    notify_register_check(kOWPhoneState, &sPhoneToken);
    sPhoneFlags = 0;
    OWPhoneMark(OWPhoneLoaded);
    OWSnapshotStart();
    %init(OWPhone);
    if (NSClassFromString(@"DialerController")) %init(OWPhoneKeypadIcon);
    OWRecentsStart();
    if ([NSUserDefaults.standardUserDefaults integerForKey:kOWCardPending] >= 3) {
        OWPhoneMark(OWPhoneCardOff);
        return;
    }
    dlopen("/System/Library/Frameworks/ContactsUI.framework/ContactsUI", RTLD_NOW);
    if (NSClassFromString(@"CNContactStyle")) %init(OWPhoneCardStyle);
    if (NSClassFromString(@"CNActionView") && NSClassFromString(@"CNActionsView")) %init(OWPhoneButtonStyle);
    if (NSClassFromString(@"CNContactContentDisplayViewController")) %init(OWPhoneSeparators);
    if (NSClassFromString(@"CNContactContentUnitaryViewController")) %init(OWPhoneSeparatorsUnitary);
}
