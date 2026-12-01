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
       OWPhoneButtons = 32, OWPhoneLines = 64 };

// экран вызова живёт в отдельной программе, у него своё состояние
static const char *kOWCallState = "com.local.oldwallpaper15.incall";
static int sCallToken = NOTIFY_TOKEN_INVALID;
enum { OWCallLoaded = 1, OWCallClass = 2, OWCallAsked = 4, OWCallOff = 8 };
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
}

%ctor {
    NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
    if ([bundle isEqualToString:@"com.apple.InCallService"]) {
        OWCallStart();
        return;
    }
    if (![bundle isEqualToString:@"com.apple.mobilephone"]) return;
    notify_register_check(kOWPhoneState, &sPhoneToken);
    sPhoneFlags = 0;
    OWPhoneMark(OWPhoneLoaded);
    %init(OWPhone);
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
