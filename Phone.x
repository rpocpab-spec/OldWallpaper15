// «Телефон» как в iOS 13: карточка контакта и таблицы. Таблицы идут от края до края. iOS 17 строит их скруглёнными
// вставками (InsetGrouped), здесь они становятся обычными сгруппированными (Grouped);
// сама CNContactView в 13.4.1 просит именно этот стиль.
#import <UIKit/UIKit.h>
#import <notify.h>
#import <dlfcn.h>

static const char *kOWPhoneState = "com.local.oldwallpaper15.phone";
static int sPhoneToken = NOTIFY_TOKEN_INVALID;
static uint64_t sPhoneFlags;

enum { OWPhoneLoaded = 1, OWPhoneTable = 2, OWPhoneList = 4, OWPhoneCard = 8, OWPhoneCardOff = 16 };

// страховка: если «Телефон» трижды подряд не прожил пяти секунд после открытия карточки,
// карточка контакта остаётся системной
static NSString *const kOWCardPending = @"OWCardPending181";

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

// часть отчёта SpringBoard
NSString *OWPhoneReport(void) {
    uint64_t state = 0;
    int token = NOTIFY_TOKEN_INVALID;
    if (notify_register_check(kOWPhoneState, &token) == NOTIFY_STATUS_OK) {
        notify_get_state(token, &state);
        notify_cancel(token);
    }
    return [NSString stringWithFormat:@"phone: flags=%llu\n", state];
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

%ctor {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.mobilephone"]) return;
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
}
