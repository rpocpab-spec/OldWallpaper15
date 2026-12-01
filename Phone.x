// «Телефон» как в iOS 13: таблицы идут от края до края. iOS 17 строит их скруглёнными
// вставками (InsetGrouped), здесь они становятся обычными сгруппированными (Grouped);
// сама CNContactView в 13.4.1 просит именно этот стиль.
#import <UIKit/UIKit.h>
#import <notify.h>

static const char *kOWPhoneState = "com.local.oldwallpaper15.phone";
static int sPhoneToken = NOTIFY_TOKEN_INVALID;
static uint64_t sPhoneFlags;

enum { OWPhoneLoaded = 1, OWPhoneTable = 2, OWPhoneList = 4 };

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

%ctor {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.mobilephone"]) return;
    notify_register_check(kOWPhoneState, &sPhoneToken);
    sPhoneFlags = 0;
    OWPhoneMark(OWPhoneLoaded);
    %init(OWPhone);
}
