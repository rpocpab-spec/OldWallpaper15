// Шторка уведомлений как в iOS 13: «Open», «View», «No Older Notifications» и карточка «Do Not Disturb».
// Устройство классов проверено по прошивке iOS 17.4.1.
#import <UIKit/UIKit.h>
#import "OWFeatures.h"
#import <objc/runtime.h>
#import <dlfcn.h>

BOOL OWUILocked(void);
BOOL OWReallyLocked(void);
BOOL OWIsQuiet(id request);
NSString *const OWQuietText = @"Calls and notifications will be silenced while your iPhone is locked.";

@interface NCNotificationGroupList : NSObject
- (id)_requestForListCell:(id)cell;
- (id)_currentCellForNotificationRequest:(id)request;
- (BOOL)_allowPanningForRequest:(id)request;
- (UIAction *)_openActionForRequest:(id)request;
- (void)_performAction:(id)action forNotificationRequest:(id)request withCompletion:(id)completion;
@end
@interface NCNotificationStructuredListViewController : UIViewController
@end
@interface NCNotificationMasterList : NSObject
@end
@interface NCNotificationListView : UIScrollView
@end
@interface CSCombinedListViewController : UIViewController
@end
@interface CSFocusActivityIndicator : UIView
@end
@interface CSCoverSheetView : UIView
@end

void OWRemoveStart(NSString *identifier);   // Notifications.x

static id OWAsk(id target, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (![target respondsToSelector:selector]) return nil;
    IMP imp = [target methodForSelector:selector];
    return ((id (*)(id, SEL))imp)(target, selector);
}

static UILabel *OWLabel(NSString *text, CGFloat size, UIColor *color) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [UIFont systemFontOfSize:size];
    label.textColor = color;
    label.numberOfLines = 0;
    return label;
}

static UIVisualEffectView *OWMaterial(UIBlurEffectStyle style, CGFloat radius) {
    UIVisualEffectView *view = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:style]];
    view.clipsToBounds = YES;
    view.layer.cornerRadius = radius;
    view.layer.cornerCurve = kCACornerCurveContinuous;
    return view;
}

// ---------- Развёрнутое уведомление, как в iOS 13 ----------
@interface OW13LongLook : UIView
+ (void)showIn:(UIWindow *)window icon:(UIImage *)icon app:(NSString *)app title:(NSString *)title
          body:(NSString *)body actions:(NSArray<NSString *> *)titles handlers:(NSArray<void (^)(void)> *)handlers
     identifier:(NSString *)identifier removing:(NSIndexSet *)removing;
@end

@implementation OW13LongLook {
    NSArray<void (^)(void)> *_handlers;
    UIView *_content;
    UIVisualEffectView *_back, *_circle;
    NSString *_identifier;      // уведомление, из которого развёрнута карточка
    NSIndexSet *_removing;      // действия, которые его убирают
}

+ (void)showIn:(UIWindow *)window icon:(UIImage *)icon app:(NSString *)app title:(NSString *)title
          body:(NSString *)body actions:(NSArray<NSString *> *)titles handlers:(NSArray<void (^)(void)> *)handlers
     identifier:(NSString *)identifier removing:(NSIndexSet *)removing {
    if (!window) return;
    for (UIView *old in window.subviews) if ([old isKindOfClass:self]) [old removeFromSuperview];
    OW13LongLook *view = [[self alloc] initWithFrame:window.bounds];
    view->_handlers = [handlers copy];
    view->_identifier = [identifier copy];
    view->_removing = [removing copy];
    [view build:icon app:app title:title body:body actions:titles];
    [window addSubview:view];
    view.alpha = 0;
    view->_content.transform = CGAffineTransformMakeScale(0.9, 0.9);
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.8 initialSpringVelocity:0 options:0 animations:^{
        view.alpha = 1;
        view->_content.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)build:(UIImage *)icon app:(NSString *)app title:(NSString *)title body:(NSString *)body
      actions:(NSArray<NSString *> *)titles {
    CGSize size = self.bounds.size;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    UIVisualEffectView *back = OWMaterial(UIBlurEffectStyleSystemUltraThinMaterial, 0);
    back.frame = self.bounds;
    [self addSubview:back];
    _back = back;
    UIButton *outside = [UIButton buttonWithType:UIButtonTypeCustom];
    outside.frame = self.bounds;
    [outside addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:outside];

    CGFloat width = size.width - 16;
    _content = [UIView new];
    [self addSubview:_content];

    UIView *card = [UIView new];
    card.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    card.layer.cornerRadius = 13;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    CGFloat nameX = 16;
    if (icon) {
        UIImageView *image = [[UIImageView alloc] initWithFrame:CGRectMake(16, 16, 20, 20)];
        image.image = icon;
        image.clipsToBounds = YES;
        image.layer.cornerRadius = 4.5;
        [card addSubview:image];
        nameX = 44;
    }
    UILabel *name = OWLabel(app.localizedUppercaseString, 13, UIColor.secondaryLabelColor);
    name.frame = CGRectMake(nameX, 16, width - nameX - 16, 20);
    [card addSubview:name];
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 52, width, 1 / UIScreen.mainScreen.scale)];
    line.backgroundColor = UIColor.separatorColor;
    [card addSubview:line];
    CGFloat y = 66;
    if (title.length) {
        UILabel *head = OWLabel(title, 17, UIColor.labelColor);
        head.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
        CGFloat height = ceil([head sizeThatFits:CGSizeMake(width - 40, CGFLOAT_MAX)].height);
        head.frame = CGRectMake(20, y, width - 40, height);
        [card addSubview:head];
        y += height + 2;
    }
    UILabel *text = OWLabel(body, 17, UIColor.labelColor);
    CGFloat height = MIN(ceil([text sizeThatFits:CGSizeMake(width - 40, CGFLOAT_MAX)].height), size.height * 0.35);
    text.frame = CGRectMake(20, y, width - 40, height);
    [card addSubview:text];
    card.frame = CGRectMake(0, 0, width, y + height + 18);
    [_content addSubview:card];

    CGFloat total = card.bounds.size.height;
    if (titles.count) {
        CGFloat row = 58;
        UIVisualEffectView *list = OWMaterial(UIBlurEffectStyleSystemMaterial, 13);
        list.frame = CGRectMake(0, total + 8, width, row * titles.count);
        for (NSUInteger i = 0; i < titles.count; i++) {
            UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
            button.frame = CGRectMake(0, row * i, width, row);
            button.tag = i;
            button.titleLabel.font = [UIFont systemFontOfSize:19];
            [button setTitle:titles[i] forState:UIControlStateNormal];
            [button setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
            [button addTarget:self action:@selector(run:) forControlEvents:UIControlEventTouchUpInside];
            [list.contentView addSubview:button];
            if (!i) continue;
            UIView *split = [[UIView alloc] initWithFrame:CGRectMake(0, row * i, width, 1 / UIScreen.mainScreen.scale)];
            split.backgroundColor = UIColor.separatorColor;
            [list.contentView addSubview:split];
        }
        [_content addSubview:list];
        total += 8 + list.bounds.size.height;
    }
    CGFloat top = MAX(80, round((size.height - total) / 2 + 12));
    _content.frame = CGRectMake(8, top, width, total);

    // крестик как в 13.4.1 (PLGlyphControl из PlatterKit): кнопка 34×34 на размытой подложке уведомлений,
    // значок «x» из прошивки с «вибрантной» окраской; в 12 от правого края карточки и в 8 над ней
    UIVisualEffectView *circle = OWMaterial(UIBlurEffectStyleSystemThinMaterial, 17);
    circle.frame = CGRectMake(size.width - 54, top - 42, 34, 34);
    UIImage *glyph = [UIImage imageWithContentsOfFile:@"/var/jb/Library/OldWallpaper15/Control/DismissX@2x.png"]
        ?: [UIImage systemImageNamed:@"xmark"];
    UIVisualEffectView *vivid = [[UIVisualEffectView alloc] initWithEffect:[UIVibrancyEffect
        effectForBlurEffect:(UIBlurEffect *)circle.effect style:UIVibrancyEffectStyleLabel]];
    vivid.frame = circle.bounds;
    UIImageView *mark = [[UIImageView alloc] initWithImage:[glyph
        imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]];
    mark.contentMode = UIViewContentModeCenter;
    mark.frame = vivid.bounds;
    [vivid.contentView addSubview:mark];
    [circle.contentView addSubview:vivid];
    UIButton *cross = [UIButton buttonWithType:UIButtonTypeCustom];
    cross.frame = circle.bounds;
    cross.accessibilityLabel = @"Close";
    [cross addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [circle.contentView addSubview:cross];
    [self addSubview:circle];
    _circle = circle;
}

// действие убрало уведомление: как в 13.4.1, окно уезжает вниз, уменьшаясь до 0,9, а размытие гаснет;
// само действие и перестроение списка идут после этого
- (void)leave:(void (^)(void))handler {
    self.userInteractionEnabled = NO;
    OWRemoveStart(_identifier);
    UISpringTimingParameters *spring = [[UISpringTimingParameters alloc] initWithMass:2 stiffness:300
        damping:2 * sqrt(600) initialVelocity:CGVectorMake(0, 0)];
    UIViewPropertyAnimator *animator = [[UIViewPropertyAnimator alloc] initWithDuration:0 timingParameters:spring];
    CGPoint middle = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    CGFloat down = self.bounds.size.height;
    NSArray<UIView *> *moving = @[_content, _circle];
    UIVisualEffectView *back = _back;
    [animator addAnimations:^{
        for (UIView *view in moving)
            view.transform = CGAffineTransformMake(0.9, 0, 0, 0.9, 0.1 * (middle.x - view.center.x),
                0.1 * (middle.y - view.center.y) + down);
        back.effect = nil;
    }];
    [animator addCompletion:^(UIViewAnimatingPosition position) {
        [self removeFromSuperview];
        if (handler) handler();
    }];
    [animator startAnimation];
}

- (void)close {
    [UIView animateWithDuration:0.2 animations:^{ self.alpha = 0; }
        completion:^(BOOL finished) { [self removeFromSuperview]; }];
}

- (void)run:(UIButton *)button {
    void (^handler)(void) = button.tag < (NSInteger)_handlers.count ? _handlers[button.tag] : nil;
    if ([_removing containsIndex:button.tag]) {
        [self leave:handler];
        return;
    }
    [self close];
    if (handler) handler();
}
@end

static void OWQuietOff(void);

static UIView *OWFindView(UIView *view, Class wanted) {
    if ([view isKindOfClass:wanted]) return view;
    for (UIView *sub in view.subviews) {
        UIView *found = OWFindView(sub, wanted);
        if (found) return found;
    }
    return nil;
}

// Содержимое карточки читается сразу, а показать её можно позже: после ввода пароля список уже убран.
// Возвращённый блок показывает карточку в переданном окне.
static void (^OWPrepareRequest(NCNotificationGroupList *list, id request))(UIWindow *) {
    UIView *cell = [list _currentCellForNotificationRequest:request];
    if (![cell isKindOfClass:UIView.class]) cell = nil;
    NSString *identifier = OWAsk(request, @"notificationIdentifier");
    if (OWIsQuiet(request)) {
        return ^(UIWindow *window) {
            [OW13LongLook showIn:window icon:nil app:@"Do Not Disturb" title:nil body:OWQuietText
                actions:@[@"Turn Off"] handlers:@[^{ OWQuietOff(); }]
                identifier:identifier removing:[NSIndexSet indexSetWithIndex:0]];
        };
    }
    UIView *look = OWFindView(cell, NSClassFromString(@"NCNotificationShortLookView"));
    id content = OWAsk(request, @"content");
    NSString *app = OWAsk(content, @"header") ?: OWAsk(content, @"defaultHeader");
    NSString *title = OWAsk(look, @"primaryText") ?: OWAsk(content, @"title");
    NSString *body = OWAsk(look, @"secondaryText") ?: OWAsk(content, @"message");
    UIImage *icon = OWAsk(look, @"subordinateIcon") ?: OWAsk(look, @"prominentIcon");
    NSMutableArray *titles = [NSMutableArray array];
    NSMutableArray *handlers = [NSMutableArray array];
    NSMutableIndexSet *removing = [NSMutableIndexSet indexSet];
    NSArray *actions = OWAsk(request, @"defaultEnvironmentActions");
    for (id action in [actions isKindOfClass:NSArray.class] ? actions : @[]) {
        NSString *name = OWAsk(action, @"title");
        if (![name isKindOfClass:NSString.class] || !name.length) continue;
        SEL destructive = NSSelectorFromString(@"isDestructiveAction");
        BOOL removes = [name isEqualToString:@"Delete"] || [name isEqualToString:@"Clear"];
        if (!removes && [action respondsToSelector:destructive])
            removes = ((BOOL (*)(id, SEL))[action methodForSelector:destructive])(action, destructive);
        if (removes) [removing addIndex:titles.count];
        [titles addObject:name];
        [handlers addObject:^{
            [list _performAction:action forNotificationRequest:request withCompletion:^(BOOL done) {}];
        }];
    }
    return ^(UIWindow *window) {
        [OW13LongLook showIn:window icon:icon app:app title:title body:body actions:titles handlers:handlers
            identifier:identifier removing:removing];
    };
}

// ---------- Настоящее уведомление «Do Not Disturb» ----------
// Запрос кладём прямо в список шторки: баннер, звук и включение экрана при этом не участвуют,
// а свайп с «View» и «Clear» остаётся системным. «Open» у этой карточки нет.
static NSString *const kOWQuietID = @"com.local.oldwallpaper15.quiet";
static BOOL sQuiet, sQuietCleared;
static __weak NCNotificationStructuredListViewController *sList;
static id sRequest;
static UILabel *sOlder;
static __weak UIView *sSheet;      // сама шторка (CSCoverSheetView)

BOOL OWIsQuiet(id request) {
    NSString *identifier = OWAsk(request, @"notificationIdentifier");
    return [identifier isKindOfClass:NSString.class] && [identifier hasPrefix:kOWQuietID];
}

static void OWSend(id target, NSString *name, id argument) {
    SEL selector = NSSelectorFromString(name);
    if (![target respondsToSelector:selector]) return;
    ((void (*)(id, SEL, id))[target methodForSelector:selector])(target, selector, argument);
}

static BOOL OWHolds(id section, id request) {
    SEL selector = NSSelectorFromString(@"containsNotificationRequest:");
    if (!request || ![section respondsToSelector:selector]) return NO;
    return ((BOOL (*)(id, SEL, id))[section methodForSelector:selector])(section, selector, request);
}

static void OWQuietOff(void) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        Class cls = NSClassFromString(@"DNDModeAssertionService");
        SEL make = NSSelectorFromString(@"serviceForClientIdentifier:");
        SEL stop = NSSelectorFromString(@"invalidateAllActiveModeAssertionsWithError:");
        if (![cls respondsToSelector:make]) return;
        id service = ((id (*)(id, SEL, id))[cls methodForSelector:make])(cls, make,
            @"com.apple.donotdisturb.control-center.module");
        if (![service respondsToSelector:stop]) return;
        ((id (*)(id, SEL, id __autoreleasing *))[service methodForSelector:stop])(service, stop, NULL);
    });
}

static id OWAction(NSString *identifier, NSString *title) {
    id action = [NSClassFromString(@"NCMutableNotificationAction") new];
    [action setValue:identifier forKey:@"identifier"];
    [action setValue:title forKey:@"title"];
    return action;
}

static id OWQuietRequest(void) {
    id request = [NSClassFromString(@"NCMutableNotificationRequest") new];
    id content = [NSClassFromString(@"NCMutableNotificationContent") new];
    id options = [NSClassFromString(@"NCMutableNotificationOptions") new];
    if (!request || !content || !options) return nil;
    [content setValue:@"Do Not Disturb" forKey:@"header"];
    [content setValue:@"Do Not Disturb" forKey:@"defaultHeader"];
    [content setValue:OWQuietText forKey:@"message"];
    [content setValue:[NSDate date] forKey:@"date"];
    [request setValue:@"com.apple.donotdisturb" forKey:@"sectionIdentifier"];
    // у каждого включения свой идентификатор: смахнутую карточку система запоминает по нему
    NSString *identifier = [NSString stringWithFormat:@"%@.%@", kOWQuietID, NSUUID.UUID.UUIDString];
    [request setValue:identifier forKey:@"notificationIdentifier"];
    [request setValue:identifier forKey:@"threadIdentifier"];
    // дата в будущем держит карточку выше остальных уведомлений
    [request setValue:[NSDate dateWithTimeIntervalSinceNow:365 * 86400] forKey:@"timestamp"];
    [request setValue:[NSSet setWithObjects:@"BulletinDestinationNotificationCenter",
        @"BulletinDestinationLockScreen", nil] forKey:@"requestDestinations"];
    [request setValue:content forKey:@"content"];
    [request setValue:options forKey:@"options"];
    [request setValue:OWAction(@"ow15.clear", @"Clear") forKey:@"clearAction"];
    NSString *__unsafe_unretained *environment =
        (NSString *__unsafe_unretained *)dlsym(RTLD_DEFAULT, "NCNotificationActionEnvironmentDefault");
    if (environment && *environment)
        [request setValue:@{*environment: @[OWAction(@"ow15.off", @"Turn Off")]} forKey:@"supplementaryActions"];
    return request;
}

static NSString *sQuietError, *sOlderTick;
static NSUInteger sUserClears, sKept;

// refresh: вернуть карточку наверх, если после разблокировки система убрала её к старым уведомлениям
static void OWQuietSync(BOOL refresh) {
    NCNotificationStructuredListViewController *list = sList;
    if (!list) return;
    BOOL wanted = sQuiet && !sQuietCleared;
    id incoming = OWAsk(OWAsk(list, @"masterList"), @"incomingSectionList");
    if (sRequest && (!wanted || (refresh && !OWHolds(incoming, sRequest)))) {
        // забываем карточку до удаления: если система на нём споткнётся, следующая всё равно появится
        id old = sRequest;
        sRequest = nil;
        id history = OWAsk(OWAsk(list, @"masterList"), @"historySectionList");
        BOOL knows = [incoming respondsToSelector:NSSelectorFromString(@"containsNotificationRequest:")];
        @try {
            // удаление карточки, которой в списке уже нет, роняет внутренний словарь системы
            if (!knows || OWHolds(incoming, old)) OWSend(list, @"removeNotificationRequest:", old);
            // при удалении система может переложить её к старым уведомлениям
            if (OWHolds(history, old)) OWSend(history, @"removeNotificationRequest:", old);
        } @catch (NSException *exception) {
            sQuietError = exception.reason;
        }
    }
    @try {
        if (wanted && !sRequest) {
            sRequest = OWQuietRequest();
            if (sRequest) OWSend(list, @"insertNotificationRequest:", sRequest);
        }
    } @catch (NSException *exception) {
        sQuietError = exception.reason;
    }
}

static void OWQuietRun(id action) {
    NSString *identifier = OWAsk(action, @"identifier");
    if ([identifier isEqual:@"ow15.off"]) {
        OWQuietOff();
    } else if ([identifier isEqual:@"ow15.clear"]) {
        sQuietCleared = YES;
        sUserClears++;
        dispatch_async(dispatch_get_main_queue(), ^{ OWQuietSync(NO); });
    }
}

// включение и выключение «Do Not Disturb»: каждое новое включение возвращает карточку
static void OWQuietState(BOOL quiet) {
    if (quiet != sQuiet) sQuietCleared = NO;
    sQuiet = quiet;
    OWQuietSync(NO);
}

static BOOL OWActive(id state) {
    SEL active = NSSelectorFromString(@"isActive");
    if (![state respondsToSelector:active]) return state != nil;
    return ((BOOL (*)(id, SEL))[state methodForSelector:active])(state, active);
}

// Пока телефон заблокирован, список сам не перечитывает состояние: если изменение прошло мимо него или
// прежнюю карточку система переложила к старым, новая появлялась только после разблокировки. Поэтому
// при блокировке и при включении и выключении экрана состояние спрашивается у службы заново.
static void OWQuietWake(void) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        Class cls = NSClassFromString(@"DNDStateService");
        SEL make = NSSelectorFromString(@"serviceForClientIdentifier:");
        SEL query = NSSelectorFromString(@"queryCurrentStateWithError:");
        id state = nil;
        if ([cls respondsToSelector:make]) {
            id service = ((id (*)(id, SEL, id))[cls methodForSelector:make])(cls, make,
                @"com.apple.donotdisturb.control-center.module");
            if ([service respondsToSelector:query])
                state = ((id (*)(id, SEL, id __autoreleasing *))[service methodForSelector:query])(service, query, NULL);
        }
        BOOL known = state != nil, quiet = known && OWActive(state);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (known) OWQuietState(quiet);
            OWQuietSync(YES);
        });
    });
}

static void OWQuietScreen(CFNotificationCenterRef center, void *observer, CFStringRef name,
                          const void *object, CFDictionaryRef userInfo) {
    OWQuietWake();
    // список меняется чуть позже самого уведомления
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ OWQuietSync(YES); });
}

// смахнутую карточку убираем из списка сами: приложения, которое отозвало бы её, нет
static void OWQuietCleared(id requests) {
    if (![requests conformsToProtocol:@protocol(NSFastEnumeration)]) return;
    for (id request in requests) {
        if (!OWIsQuiet(request)) continue;
        sQuietCleared = YES;
        sUserClears++;
        dispatch_async(dispatch_get_main_queue(), ^{ OWQuietSync(NO); });
        return;
    }
}

// после разблокировки iOS 17 сама «очищает» новые уведомления — это не смахивание пользователем
static NSArray *OWWithoutQuiet(NSArray *requests) {
    if (![requests isKindOfClass:NSArray.class]) return requests;
    NSMutableArray *others = [NSMutableArray array];
    for (id request in requests) {
        if (OWIsQuiet(request)) sKept++;
        else [others addObject:request];
    }
    return others.count == requests.count ? requests : others;
}

// ---------- Что система умеет развернуть сама ----------
// мини-окно приложения (как у «Сообщений» и Telegram) даёт расширение уведомлений внутри приложения
static BOOL OWHasExtension(NSString *bundle, NSString *category) {
    if (![bundle isKindOfClass:NSString.class] || ![category isKindOfClass:NSString.class] || !category.length) return NO;
    Class cls = NSClassFromString(@"LSApplicationProxy");
    SEL find = NSSelectorFromString(@"applicationProxyForIdentifier:");
    if (![cls respondsToSelector:find]) return NO;
    id proxy = ((id (*)(id, SEL, id))[cls methodForSelector:find])(cls, find, bundle);
    NSURL *app = OWAsk(proxy, @"bundleURL");
    if (![app isKindOfClass:NSURL.class]) return NO;
    NSString *folder = [app.path stringByAppendingPathComponent:@"PlugIns"];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:NULL]) {
        NSString *path = [[folder stringByAppendingPathComponent:name] stringByAppendingPathComponent:@"Info.plist"];
        NSDictionary *extension = [NSDictionary dictionaryWithContentsOfFile:path][@"NSExtension"];
        if (![extension[@"NSExtensionPointIdentifier"] isEqual:@"com.apple.usernotifications.content-extension"]) continue;
        id supported = extension[@"NSExtensionAttributes"][@"UNNotificationExtensionCategory"];
        if ([supported isEqual:category]) return YES;
        if ([supported isKindOfClass:NSArray.class] && [supported containsObject:category]) return YES;
    }
    return NO;
}

static BOOL OWSystemExpands(id request) {
    if (OWIsQuiet(request)) return NO;
    NSArray *actions = OWAsk(request, @"defaultEnvironmentActions");
    if ([actions isKindOfClass:NSArray.class] && actions.count) return YES;
    if (OWAsk(OWAsk(request, @"content"), @"attachmentImage")) return YES;
    return OWHasExtension(OWAsk(request, @"sectionIdentifier"), OWAsk(request, @"categoryIdentifier"));
}

// ---------- Надпись «No Older Notifications» в шторке ----------
// iOS 17 не раскрывает пустую историю, поэтому системная надпись не появляется — ставим свою.
static NSUInteger OWOlderCount(void) {
    id history = OWAsk(OWAsk(sList, @"masterList"), @"historySectionList");
    SEL count = NSSelectorFromString(@"notificationCount");
    if (![history respondsToSelector:count]) return 0;
    return ((NSUInteger (*)(id, SEL))[history methodForSelector:count])(history, count);
}

// карточка, которую сейчас убирают: система сначала сжимает её и только потом удаляет,
// из-за этого надпись переезжала двумя рывками
static char kOWLeavingKey;

static BOOL OWLeaving(UIView *view) {
    NSNumber *since = objc_getAssociatedObject(view, &kOWLeavingKey);
    return since && CACurrentMediaTime() - since.doubleValue < 1.5;
}

// самый нижний край уведомлений в списке; 0 — уведомлений нет
static CGFloat OWBottom(UIView *view, UIView *list) {
    if (view.hidden || view.alpha < 0.01 || view == sOlder || OWLeaving(view)) return 0;
    // карточки и кнопки под раскрытой группой («Show less», «✕»)
    NSString *kind = NSStringFromClass([view class]);
    if ([kind isEqualToString:@"NCNotificationListCell"] || [kind containsString:@"ToggleControl"]
        || [kind containsString:@"CoalescingControls"] || [kind containsString:@"CoalescingHeader"])
        return CGRectGetMaxY([view convertRect:view.bounds toView:list]);
    CGFloat bottom = 0;
    for (UIView *sub in view.subviews) bottom = MAX(bottom, OWBottom(sub, list));
    return bottom;
}

// после удаления из «View» надпись сначала стоит на месте и только потом поднимается
static CFTimeInterval sOlderHeld;

void OWOlderHold(NSTimeInterval seconds) {
    sOlderHeld = CACurrentMediaTime() + seconds;
}

BOOL OWOwnOlder(void) {
    return sList != nil && OWOlderCount() == 0;
}

static UIScrollView *OWPages(UIView *sheet) {
    return (UIScrollView *)OWFindView(sheet, NSClassFromString(@"CSScrollView"));
}

// насколько список вытянут вверх за свой нижний край
static CGFloat OWPull(UIView *list) {
    if (![list isKindOfClass:UIScrollView.class]) return 0;
    UIScrollView *rows = (UIScrollView *)list;
    UIEdgeInsets inset = rows.adjustedContentInset;
    CGFloat rest = MAX(rows.contentSize.height + inset.bottom - rows.bounds.size.height, -inset.top);
    return rows.contentOffset.y - rest;
}

static void OWOlderUpdate(void) {
    UIView *list = OWAsk(sList, @"masterListView");
    if (![list isKindOfClass:UIView.class]) return;
    UIView *host = sSheet;
    // системную подсказку прячет Notifications.x: на её видимость здесь не смотрим,
    // иначе после первой же прокрутки наша надпись пропадала
    // полностью открытую шторку система тоже считает «заблокированной», поэтому смотрим на настоящую блокировку
    // на экране блокировки надпись, как в iOS 13, появляется, только пока список тянут вверх
    BOOL locked = OWReallyLocked();
    CGFloat pull = 0;
    if (locked && [list isKindOfClass:UIScrollView.class]) {
        ((UIScrollView *)list).alwaysBounceVertical = YES;
        pull = OWPull(list);
    }
    if (!host.window || OWOlderCount() != 0 || (locked && pull < 1)) {
        sOlder.hidden = YES;
        return;
    }
    BOOL fresh = !sOlder || sOlder.hidden || sOlder.superview != host;
    if (!fresh && CACurrentMediaTime() < sOlderHeld) return;
    if (!sOlder) {
        // iOS 13: стиль Body (17 pt), 20 pt ниже предыдущего
        sOlder = OWLabel(@"No Older Notifications", 17, UIColor.whiteColor);
        sOlder.textAlignment = NSTextAlignmentCenter;
        sOlder.layer.shadowColor = UIColor.blackColor.CGColor;
        sOlder.layer.shadowOpacity = 0.25;
        sOlder.layer.shadowRadius = 3;
        sOlder.layer.shadowOffset = CGSizeZero;
    }
    // iOS 17 после остановки пустой шторки убирает слой списка с экрана, поэтому надпись лежит на самой шторке
    sOlder.layer.zPosition = 100;
    if (sOlder.superview != host) [host addSubview:sOlder];
    if (sOlder.hidden) sOlder.hidden = NO;
    // y — под последней карточкой, а в пустом списке сразу под датой; x — вместе со страницей шторки
    static CGFloat y = 225, base = 0, sBottom = 0, sColumn = 0;
    UIScrollView *pages = OWPages(host);
    CGFloat x;
    if (list.window == host.window) {
        CGFloat bottom = 0;
        for (UIView *sub in list.subviews) bottom = MAX(bottom, OWBottom(sub, list));
        sBottom = bottom;
        CGPoint point = [list convertPoint:CGPointMake(list.bounds.origin.x, bottom + 20) toView:host];
        x = point.x;
        // под карточками надпись всегда там, где кончается список, пусть и за краем экрана:
        // иначе она налезала на уведомления; пока список скрыт и пуст, прежнее место надёжнее нового
        if (bottom > 0 || (point.y > 0 && point.y < host.bounds.size.height)) y = point.y;
        base = x + pages.contentOffset.x;
        sColumn = list.bounds.size.width;
    } else {
        x = pages ? base - pages.contentOffset.x : 0;
    }
    // 13.4.1, NCNotificationListRevealCoordinator и NCNotificationListSectionRevealHintView:
    // в шторке история раскрыта принудительно (надпись видна целиком); на экране блокировки доля
    // раскрытия — это вытягивание / 75 пт, если список короче экрана, иначе показавшаяся ниже
    // карточек часть / 200 пт. Прозрачность равна доле, а надпись при этом опускается на 20 пт × долю.
    CGFloat reveal = 1;
    if (locked) {
        UIScrollView *rows = (UIScrollView *)list;
        BOOL tall = sBottom > 0 && sBottom + rows.adjustedContentInset.top >= rows.bounds.size.height;
        reveal = tall ? (rows.contentOffset.y + rows.bounds.size.height - sBottom) / 200 : pull / 75;
        reveal = MAX(0, MIN(1, reveal));
    }
    if (fabs(sOlder.alpha - reveal) > 0.005) sOlder.alpha = reveal;
    // боком список занимает правую колонку, как в 13.4.1, и надпись центруется по ней, а не по экрану
    BOOL sideways = host.bounds.size.width > host.bounds.size.height;
    CGFloat width = sideways && sColumn > 0 ? sColumn : host.bounds.size.width;
    CGRect frame = CGRectMake(x, y + (locked ? 20 * reveal : 0), width, 20.5), old = sOlder.frame;
    if (CGRectEqualToRect(old, frame)) return;
    // смахнули карточку: надпись, как в iOS 13, плавно переезжает на новое место, а не прыгает
    UIScrollView *rows = [list isKindOfClass:UIScrollView.class] ? (UIScrollView *)list : nil;
    BOOL glide = !fresh && fabs(old.origin.x - x) < 0.5 && fabs(old.origin.y - y) > 8
        && !rows.dragging && !rows.decelerating && !locked;
    if (!glide) {
        sOlder.frame = frame;
        return;
    }
    // пружина перестроения списка в 13.4.1: жёсткость 145, затухание 22
    UISpringTimingParameters *spring = [[UISpringTimingParameters alloc] initWithMass:1 stiffness:145 damping:22
        initialVelocity:CGVectorMake(0, 0)];
    UIViewPropertyAnimator *move = [[UIViewPropertyAnimator alloc] initWithDuration:0 timingParameters:spring];
    [move addAnimations:^{ sOlder.frame = frame; }];
    [move startAnimation];
}

// для отчёта: что система делает со слоями над списком
static NSString *OWChain(UIView *view) {
    NSMutableString *text = [NSMutableString stringWithFormat:@"window=%d", view.window != nil];
    for (NSInteger i = 0; view && i < 14; view = view.superview, i++)
        [text appendFormat:@" %@:%d/%.2f", NSStringFromClass([view class]), view.hidden, view.alpha];
    return text;
}

// пока шторка на экране, сверяемся сами: не каждое изменение списка вызывает его раскладку
static NSTimer *sTimer;

static void OWOlderWatch(void) {
    if (sTimer.valid) return;
    __block NSInteger away = 0;
    sTimer = [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *timer) {
        UIView *sheet = sSheet;
        if (!sheet.window || sheet.window.hidden) {
            if (++away > 30) [timer invalidate];
            return;
        }
        away = 0;
        OWOlderUpdate();
        UIView *list = OWAsk(sList, @"masterListView");
        if (![list isKindOfClass:UIView.class]) return;
        sOlderTick = [NSString stringWithFormat:@"ui=%d real=%d older=%lu hidden=%d pull=%.0f at=%.0f,%.0f\nchain: %@",
            OWUILocked(), OWReallyLocked(), (unsigned long)OWOlderCount(), sOlder.hidden,
            OWPull(list), sOlder.frame.origin.x, sOlder.frame.origin.y, OWChain(list)];
    }];
}

static void OWOlderSoon(void) {
    static BOOL queued;
    if (queued) return;
    queued = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        queued = NO;
        OWOlderUpdate();
    });
}

NSString *OWShadeReport(void) {
    id master = OWAsk(sList, @"masterList");
    return [NSString stringWithFormat:
        @"open: %@ userClears=%lu kept=%lu\n"
         "shade: quiet=%d cleared=%d list=%d request=%d incoming=%d older=%lu label=%d shown=%d frame=%@ error=%@\n",
        sOlderTick ?: @"-", (unsigned long)sUserClears, (unsigned long)sKept,
        sQuiet, sQuietCleared, sList != nil, sRequest != nil,
        OWHolds(OWAsk(master, @"incomingSectionList"), sRequest), (unsigned long)OWOlderCount(),
        sOlder.superview != nil, sOlder != nil && !sOlder.hidden, NSStringFromCGRect(sOlder.frame), sQuietError ?: @"-"];
}

%group OWShade

// своё окно поверх приложения или экрана «Домой»: после разблокировки окна шторки на экране уже нет
static UIWindow *sViewWindow;

static void OWViewWindowWatch(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!sViewWindow) return;
        for (UIView *view in sViewWindow.subviews)
            if ([view isKindOfClass:OW13LongLook.class]) { OWViewWindowWatch(); return; }
        sViewWindow.hidden = YES;
        sViewWindow = nil;
    });
}

static void OWShowAbove(void (^show)(UIWindow *)) {
    UIWindowScene *scene = sSheet.window.windowScene;
    for (UIScene *other in UIApplication.sharedApplication.connectedScenes)
        if (!scene && [other isKindOfClass:UIWindowScene.class]) scene = (UIWindowScene *)other;
    if (!scene) return;
    BOOL watching = sViewWindow != nil;
    sViewWindow.hidden = YES;
    sViewWindow = [[UIWindow alloc] initWithWindowScene:scene];
    sViewWindow.frame = UIScreen.mainScreen.bounds;
    sViewWindow.windowLevel = UIWindowLevelAlert + 100;
    sViewWindow.backgroundColor = UIColor.clearColor;
    sViewWindow.hidden = NO;
    show(sViewWindow);
    if (!watching) OWViewWindowWatch();
}

static __weak UIViewController *sSystemLook; // развёрнутая карточка, показанная системой

// Разворачиваем средствами системы. Если карточка так и не появилась (так бывает, например, у уведомления
// о записи экрана), показываем её сами: в 13.4.1 «View» разворачивает любое уведомление
static void OWExpand(UIAction *system, UIWindow *window, void (^show)(UIWindow *)) {
    void (^handler)(UIAction *) = nil;
    @try { handler = [(id)system valueForKey:@"handler"]; } @catch (NSException *e) {}
    sSystemLook = nil;
    if (handler) handler(system);
    __weak UIWindow *weakWindow = window;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((handler ? 0.9 : 0) * NSEC_PER_SEC)),
        dispatch_get_main_queue(), ^{
        UIWindow *shown = sSystemLook.viewIfLoaded.window;
        if (shown && !shown.hidden) return;
        UIWindow *own = weakWindow;
        if (own && !own.hidden) show(own);
        else OWShowAbove(show);
    });
}

// система показывает ввод код-пароля и зовёт блок после верного ввода (или сразу, если Face ID/Touch ID уже узнал)
static void OWViewAfterUnlock(NCNotificationGroupList *list, id request, UIAction *system, SEL ask) {
    // содержимое читается до разблокировки, пока карточка ещё на экране
    void (^show)(UIWindow *) = OWPrepareRequest(list, request);
    void (^after)(void) = ^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!system) {
                OWShowAbove(show);
                return;
            }
            UIView *cell = [list _currentCellForNotificationRequest:request];
            // карточка осталась на экране — разворачивает система, иначе показываем её сами
            if ([cell isKindOfClass:UIView.class] && cell.window) OWExpand(system, cell.window, show);
            else OWShowAbove(show);
        });
    };
    NCNotificationStructuredListViewController *controller = sList;
    ((void (*)(id, SEL, void (^)(void)))[controller methodForSelector:ask])(controller, ask, after);
}

%hook NCNotificationGroupList
// убранная карточка больше не держит под собой надпись
- (void)removeNotificationRequest:(id)request {
    UIView *cell = request ? [self _currentCellForNotificationRequest:request] : nil;
    if ([cell isKindOfClass:UIView.class])
        objc_setAssociatedObject(cell, &kOWLeavingKey, @(CACurrentMediaTime()), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
    OWOlderSoon();
}

// свайп вправо: «Open»
- (BOOL)shouldShowDefaultActionForNotificationListCell:(id)cell {
    id request = [self _requestForListCell:cell];
    if (OWIsQuiet(request)) return NO;
    if (%orig) return YES;
    return request && OWAsk(request, @"defaultAction") && [self _allowPanningForRequest:request];
}
- (id)defaultActionForNotificationListCell:(id)cell {
    id request = [self _requestForListCell:cell];
    if (request && OWAsk(request, @"defaultAction")) return [self _openActionForRequest:request];
    return %orig;
}

// «View»: сообщения и приложения с действиями разворачивает система, остальное — мы в виде iOS 13.
// На экране блокировки сначала спрашивается код-пароль, а после него «View» срабатывает.
- (id)_presentLongLookActionWithViewTitleForRequest:(id)request {
    UIAction *original = %orig;
    if (![original isKindOfClass:UIAction.class]) return original;
    BOOL expands = OWSystemExpands(request);
    SEL ask = NSSelectorFromString(@"_requestAuthenticationAndPerformBlock:");
    __weak NCNotificationGroupList *weakSelf = self;
    return [UIAction actionWithTitle:original.title image:nil identifier:original.identifier handler:^(UIAction *action) {
        NCNotificationGroupList *list = weakSelf;
        if (!list) return;
        if (OWReallyLocked() && [sList respondsToSelector:ask]) {
            OWViewAfterUnlock(list, request, expands ? original : nil, ask);
            return;
        }
        UIView *cell = [list _currentCellForNotificationRequest:request];
        UIWindow *window = ([cell isKindOfClass:UIView.class] ? cell.window : nil) ?: sSheet.window;
        void (^show)(UIWindow *) = OWPrepareRequest(list, request);
        if (expands) OWExpand(original, window, show);
        else if (window) show(window);
        else OWShowAbove(show);
    }];
}
%end

%hook NCNotificationLongLookViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    sSystemLook = (id)self;
}
%end

%hook NCNotificationStructuredListViewController
- (void)viewDidLoad {
    %orig;
    sList = self;
    dispatch_async(dispatch_get_main_queue(), ^{ OWQuietSync(NO); });
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    sList = self;
    OWOlderSoon();
}
// действия нашего уведомления выполняем сами: приложения-отправителя у него нет
- (void)notificationListComponent:(id)component requestPermissionToExecuteAction:(id)action
        forNotificationRequest:(id)request withParameters:(id)parameters completion:(id)completion {
    if (!OWIsQuiet(request)) { %orig; return; }
    if (completion) ((void (^)(BOOL))completion)(YES);
}
- (void)notificationListComponent:(id)component requestsExecuteAction:(id)action forNotificationRequest:(id)request
        requestAuthentication:(BOOL)authentication withParameters:(id)parameters completion:(id)completion {
    if (!OWIsQuiet(request)) { %orig; return; }
    OWQuietRun(action);
    if (completion) ((void (^)(BOOL))completion)(YES);
}
%end

%hook NCNotificationMasterList
- (id)_sectionForNotificationRequest:(id)request {
    if (OWIsQuiet(request)) {
        id incoming = OWAsk(self, @"incomingSectionList");
        if (incoming) return incoming;
    }
    return %orig;
}
%end

// идёт анимация удаления: только на это время часть чисел списка меняется
static NSInteger sOWRemoving;

%hook NCNotificationListView
- (void)layoutSubviews {
    %orig;
    OWOlderSoon();
}
// в iOS 13 карточки у нижнего края просто уезжают при прокрутке, а не уменьшаются, подкатываясь друг под друга
- (BOOL)supportsBottomViewsRollUnder { return NO; }
- (BOOL)shouldBottomViewsRollUnder { return NO; }
- (BOOL)_shouldRollUnderView:(id)view withHeight:(CGFloat)height layoutOffset:(CGFloat)offset { return NO; }
// убранная кнопкой или приложением карточка в 13.4.1 сжимается до 0,3 и поднимается на 20 пт
- (void)_performRemovalAnimationForView:(id)view isHorizontallyDisplaced:(BOOL)displaced {
    if (!displaced) sOWRemoving++;
    %orig;
    if (!displaced) sOWRemoving--;
}
%end

// Движение списка с числами из UserNotificationsUIKit iOS 13.4.1 (там они вписаны прямо в код):
// перестроение и удаление — пружина 145/22, появление — из масштаба 0,3 и прозрачности 0,2 пружиной 70/12,
// раскрытие истории — 145 + 25·скорость и 24 + 2·скорость
%hook NCListAnimationSettings
- (double)animationScale { return 0.3; }
- (double)animationScaleWhileGrouping { return sOWRemoving ? 0.3 : %orig; }
- (double)animationTranslation { return sOWRemoving ? 20 : %orig; }
- (double)animationTension { return 145; }
- (double)animationFriction { return 22; }
- (double)animationTensionVelocityFactor { return 0; }
- (double)animationFrictionVelocityFactor { return 0; }
- (double)insertionTension { return 70; }
- (double)insertionFriction { return 12; }
- (double)animationInsertionStartAlpha { return 0.2; }
- (double)revealHintingAnimationTension { return 145; }
- (double)revealHintingAnimationTensionVelocityFactor { return 25; }
- (double)revealHintingAnimationFriction { return 24; }
- (double)revealHintingAnimationFrictionVelocityFactor { return 2; }
%end

%hook CSCoverSheetView
- (void)didMoveToWindow {
    %orig;
    sSheet = self;
}
- (void)layoutSubviews {
    %orig;
    sSheet = self;
    OWOlderWatch();
    OWOlderSoon();
}
%end

%hook CSCombinedListViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    OWOlderWatch();
    dispatch_async(dispatch_get_main_queue(), ^{
        OWQuietSync(YES);
        OWOlderSoon();
    });
}
- (void)viewDidAppear:(BOOL)animated { %orig; OWOlderWatch(); OWOlderSoon(); }
- (void)_updateActiveDNDState:(id)state {
    %orig;
    BOOL quiet = OWActive(state);
    dispatch_async(dispatch_get_main_queue(), ^{ OWQuietState(quiet); });
}
// сюда приходит каждое изменение, в том числе выключение
- (void)stateService:(id)service didReceiveDoNotDisturbStateUpdate:(id)update {
    %orig;
    id state = OWAsk(update, @"state");
    if (!state) return;
    BOOL quiet = OWActive(state);
    dispatch_async(dispatch_get_main_queue(), ^{ OWQuietState(quiet); });
}
- (void)notificationStructuredListViewController:(id)controller requestsClearingNotificationRequests:(id)requests {
    %orig;
    OWQuietCleared(requests);
}
- (void)notificationStructuredListViewController:(id)controller
        requestsClearingFromIncomingSectionNotificationRequests:(id)requests {
    NSArray *others = OWWithoutQuiet(requests);
    if (others == requests) { %orig; return; }
    if (others.count) %orig(controller, others);
}
// значка фокусирования внизу экрана в iOS 13 нет — вместо него карточка в списке
- (void)focusActivityViewChangedToVisible:(BOOL)visible {
    %orig(NO);
}
%end

%hook CSFocusActivityIndicator
- (void)setAlpha:(CGFloat)alpha { %orig(0); }
- (void)didMoveToWindow { %orig; self.alpha = 0; }
- (void)layoutSubviews { %orig; self.alpha = 0; }
%end

%end

%ctor {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
    if (!OWFeatureOn(@"shade")) return;
    dlopen("/System/Library/PrivateFrameworks/DoNotDisturb.framework/DoNotDisturb", RTLD_NOW);
    %init(OWShade);
    for (NSString *name in @[@"com.apple.springboard.lockstate", @"com.apple.springboard.hasBlankedScreen"])
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, OWQuietScreen,
            (__bridge CFStringRef)name, NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
}
