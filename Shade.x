// Шторка уведомлений как в iOS 13: «Open», «View», «No Older Notifications» и карточка «Do Not Disturb».
// Устройство классов проверено по прошивке iOS 17.4.1.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>

BOOL OWUILocked(void);

@interface NCNotificationGroupList : NSObject
- (id)_requestForListCell:(id)cell;
- (id)_currentCellForNotificationRequest:(id)request;
- (BOOL)_allowPanningForRequest:(id)request;
- (UIAction *)_openActionForRequest:(id)request;
- (void)_performAction:(id)action forNotificationRequest:(id)request withCompletion:(id)completion;
@end
@interface CSCombinedListViewController : UIViewController
- (void)forceNotificationHistoryRevealed:(BOOL)revealed animated:(BOOL)animated;
@end
@interface CSNotificationAdjunctListViewController : UIViewController
- (UIStackView *)_stackView;
- (void)_didUpdateDisplay;
@end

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
          body:(NSString *)body actions:(NSArray<NSString *> *)titles handlers:(NSArray<void (^)(void)> *)handlers;
@end

@implementation OW13LongLook {
    NSArray<void (^)(void)> *_handlers;
    UIView *_content;
}

+ (void)showIn:(UIWindow *)window icon:(UIImage *)icon app:(NSString *)app title:(NSString *)title
          body:(NSString *)body actions:(NSArray<NSString *> *)titles handlers:(NSArray<void (^)(void)> *)handlers {
    if (!window) return;
    for (UIView *old in window.subviews) if ([old isKindOfClass:self]) [old removeFromSuperview];
    OW13LongLook *view = [[self alloc] initWithFrame:window.bounds];
    view->_handlers = [handlers copy];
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

    UIVisualEffectView *circle = OWMaterial(UIBlurEffectStyleSystemThickMaterial, 17);
    circle.frame = CGRectMake(size.width - 55, top - 43, 34, 34);
    UIButton *cross = [UIButton buttonWithType:UIButtonTypeSystem];
    cross.frame = circle.bounds;
    [cross setImage:[UIImage systemImageNamed:@"xmark"] forState:UIControlStateNormal];
    cross.tintColor = UIColor.labelColor;
    [cross addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [circle.contentView addSubview:cross];
    [self addSubview:circle];
}

- (void)close {
    [UIView animateWithDuration:0.2 animations:^{ self.alpha = 0; }
        completion:^(BOOL finished) { [self removeFromSuperview]; }];
}

- (void)run:(UIButton *)button {
    void (^handler)(void) = button.tag < (NSInteger)_handlers.count ? _handlers[button.tag] : nil;
    [self close];
    if (handler) handler();
}
@end

static UIView *OWFindView(UIView *view, Class wanted) {
    if ([view isKindOfClass:wanted]) return view;
    for (UIView *sub in view.subviews) {
        UIView *found = OWFindView(sub, wanted);
        if (found) return found;
    }
    return nil;
}

static void OWShowRequest(NCNotificationGroupList *list, id request) {
    UIView *cell = [list _currentCellForNotificationRequest:request];
    if (![cell isKindOfClass:UIView.class] || !cell.window) return;
    UIView *look = OWFindView(cell, NSClassFromString(@"NCNotificationShortLookView"));
    id content = OWAsk(request, @"content");
    NSString *app = OWAsk(content, @"header") ?: OWAsk(content, @"defaultHeader");
    NSString *title = OWAsk(look, @"primaryText");
    NSString *body = OWAsk(look, @"secondaryText");
    UIImage *icon = OWAsk(look, @"subordinateIcon") ?: OWAsk(look, @"prominentIcon");
    NSMutableArray *titles = [NSMutableArray array];
    NSMutableArray *handlers = [NSMutableArray array];
    NSArray *actions = OWAsk(request, @"defaultEnvironmentActions");
    for (id action in [actions isKindOfClass:NSArray.class] ? actions : @[]) {
        NSString *name = OWAsk(action, @"title");
        // действиям с вводом текста нужно поле ввода, их оставляем системному разворачиванию
        SEL behavior = NSSelectorFromString(@"behavior");
        if (![name isKindOfClass:NSString.class] || !name.length) continue;
        if ([action respondsToSelector:behavior]
            && ((NSUInteger (*)(id, SEL))[action methodForSelector:behavior])(action, behavior) == 1) continue;
        [titles addObject:name];
        [handlers addObject:^{
            [list _performAction:action forNotificationRequest:request withCompletion:^(BOOL done) {}];
        }];
    }
    [OW13LongLook showIn:cell.window icon:icon app:app title:title body:body actions:titles handlers:handlers];
}

// ---------- Карточка «Do Not Disturb» ----------
static NSString *const kOWQuiet = @"Calls and notifications will be silenced while your iPhone is locked.";
static BOOL sQuiet, sQuietCleared;
static __weak CSNotificationAdjunctListViewController *sAdjunct;

static void OWQuietUpdate(void);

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

@interface OW13Quiet : UIView <UIScrollViewDelegate>
@end

@implementation OW13Quiet {
    UIScrollView *_scroll;
    UIVisualEffectView *_card, *_buttons;
    UILabel *_head, *_text;
    UIImageView *_moon;
    UIView *_split;
    UIButton *_view, *_clear;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        _scroll = [UIScrollView new];
        _scroll.showsHorizontalScrollIndicator = NO;
        _scroll.alwaysBounceHorizontal = YES;
        _scroll.scrollsToTop = NO;
        _scroll.clipsToBounds = NO;
        _scroll.delegate = self;
        [self addSubview:_scroll];
        _card = OWMaterial(UIBlurEffectStyleSystemThinMaterialDark, 13);
        _head = OWLabel(@"DO NOT DISTURB", 13, [UIColor colorWithWhite:1 alpha:0.5]);
        _text = OWLabel(kOWQuiet, 15, UIColor.whiteColor);
        _moon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"moon.fill"]];
        _moon.contentMode = UIViewContentModeScaleAspectFit;
        _moon.tintColor = UIColor.whiteColor;
        for (UIView *view in @[_head, _text, _moon]) [_card.contentView addSubview:view];
        [_card addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)]];
        [_scroll addSubview:_card];
        _buttons = OWMaterial(UIBlurEffectStyleSystemThinMaterialDark, 13);
        _view = [self button:@"View" action:@selector(open)];
        _clear = [self button:@"Clear" action:@selector(clear)];
        _split = [UIView new];
        _split.backgroundColor = [UIColor colorWithWhite:1 alpha:0.35];
        [_buttons.contentView addSubview:_split];
        [_scroll addSubview:_buttons];
    }
    return self;
}

- (UIButton *)button:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.titleLabel.font = [UIFont systemFontOfSize:15];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [_buttons.contentView addSubview:button];
    return button;
}

// список виджетов над уведомлениями спрашивает это у каждой своей строки
- (id)contentHost { return nil; }
- (void)setSizeToMimic:(CGSize)size {}
- (CGSize)sizeToMimic { return self.bounds.size; }

- (CGFloat)shift { return 144 + 8; }

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width, height = self.bounds.size.height;
    _scroll.frame = self.bounds;
    _scroll.contentSize = CGSizeMake(width + [self shift], height);
    _card.frame = CGRectMake(0, 0, width, height);
    _head.frame = CGRectMake(12, 11, width - 76, 18);
    _text.frame = CGRectMake(12, 36, width - 76, 56);
    _moon.frame = CGRectMake(width - 44, height / 2 - 9, 24, 24);
    _buttons.frame = CGRectMake(width + 8, 0, 144, height);
    _view.frame = CGRectMake(0, 0, 72, height);
    _clear.frame = CGRectMake(72, 0, 72, height);
    _split.frame = CGRectMake(72, 0, 1 / UIScreen.mainScreen.scale, height);
    _buttons.alpha = MIN(1, MAX(0, _scroll.contentOffset.x / [self shift]));
}

- (void)scrollViewDidScroll:(UIScrollView *)scroll {
    _buttons.alpha = MIN(1, MAX(0, scroll.contentOffset.x / [self shift]));
}

- (void)scrollViewWillEndDragging:(UIScrollView *)scroll withVelocity:(CGPoint)velocity
              targetContentOffset:(inout CGPoint *)target {
    BOOL open = velocity.x > 0.2 || (velocity.x > -0.2 && scroll.contentOffset.x > [self shift] / 2);
    target->x = open ? [self shift] : 0;
}

- (void)held:(UILongPressGestureRecognizer *)press {
    if (press.state == UIGestureRecognizerStateBegan) [self open];
}

- (void)open {
    [_scroll setContentOffset:CGPointZero animated:YES];
    [OW13LongLook showIn:self.window icon:nil app:@"Do Not Disturb" title:nil body:kOWQuiet
        actions:@[@"Turn Off"] handlers:@[^{ OWQuietOff(); }]];
}

- (void)clear {
    sQuietCleared = YES;
    OWQuietUpdate();
}
@end

static OW13Quiet *sCard;

static void OWQuietUpdate(void) {
    CSNotificationAdjunctListViewController *adjunct = sAdjunct;
    if (!adjunct || !adjunct.isViewLoaded) return;
    if (![adjunct respondsToSelector:@selector(_stackView)]) return;
    UIStackView *stack = [adjunct _stackView];
    if (![stack isKindOfClass:UIStackView.class]) return;
    BOOL wanted = sQuiet && !sQuietCleared;
    BOOL shown = sCard.superview == stack;
    if (wanted == shown) return;
    if (wanted) {
        [sCard removeFromSuperview];
        sCard = [[OW13Quiet alloc] initWithFrame:CGRectZero];
        [stack insertArrangedSubview:sCard atIndex:0];
        [NSLayoutConstraint activateConstraints:@[
            [sCard.widthAnchor constraintEqualToAnchor:stack.layoutMarginsGuide.widthAnchor],
            [sCard.heightAnchor constraintEqualToConstant:101]]];
    } else {
        [sCard removeFromSuperview];
        sCard = nil;
    }
    if ([adjunct respondsToSelector:@selector(_didUpdateDisplay)]) [adjunct _didUpdateDisplay];
}

NSString *OWShadeReport(void) {
    return [NSString stringWithFormat:@"shade: quiet=%d cleared=%d adjunct=%d card=%d frame=%@\n", sQuiet, sQuietCleared,
        sAdjunct != nil, sCard.window != nil, NSStringFromCGRect([sCard convertRect:sCard.bounds toView:nil])];
}

// ---------- Надпись «No Older Notifications» сразу видна в шторке ----------
static char kOWForcedKey;

static void OWHistory(CSCombinedListViewController *list) {
    if (![list respondsToSelector:@selector(forceNotificationHistoryRevealed:animated:)]) return;
    BOOL unlocked = !OWUILocked();
    BOOL forced = [objc_getAssociatedObject(list, &kOWForcedKey) boolValue];
    if (!unlocked && !forced) return;
    objc_setAssociatedObject(list, &kOWForcedKey, @(unlocked), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [list forceNotificationHistoryRevealed:unlocked animated:NO];
}

%group OWShade

%hook NCNotificationGroupList
// свайп вправо: «Open»
- (BOOL)shouldShowDefaultActionForNotificationListCell:(id)cell {
    if (%orig) return YES;
    id request = [self _requestForListCell:cell];
    return request && OWAsk(request, @"defaultAction") && [self _allowPanningForRequest:request];
}
- (id)defaultActionForNotificationListCell:(id)cell {
    id request = [self _requestForListCell:cell];
    if (request && OWAsk(request, @"defaultAction")) return [self _openActionForRequest:request];
    return %orig;
}

// «View»: показываем уведомление сами в развёрнутом виде iOS 13
- (id)_presentLongLookActionWithViewTitleForRequest:(id)request {
    UIAction *original = %orig;
    if (![original isKindOfClass:UIAction.class]) return original;
    __weak NCNotificationGroupList *weakSelf = self;
    return [UIAction actionWithTitle:original.title image:nil identifier:original.identifier handler:^(UIAction *action) {
        NCNotificationGroupList *list = weakSelf;
        if (list) OWShowRequest(list, request);
    }];
}
%end

%hook CSCombinedListViewController
- (void)viewWillAppear:(BOOL)animated { %orig; OWHistory(self); }
- (void)viewDidAppear:(BOOL)animated { %orig; OWHistory(self); }
- (void)_updateActiveDNDState:(id)state {
    %orig;
    SEL active = NSSelectorFromString(@"isActive");
    BOOL quiet = state != nil;
    if ([state respondsToSelector:active]) quiet = ((BOOL (*)(id, SEL))[state methodForSelector:active])(state, active);
    if (quiet != sQuiet) sQuietCleared = NO;
    sQuiet = quiet;
    dispatch_async(dispatch_get_main_queue(), ^{ OWQuietUpdate(); });
}
- (BOOL)interpretsViewAsAdjunctContent:(UIView *)view {
    if (sCard && [view isDescendantOfView:sCard]) return YES;
    return %orig;
}
%end

%hook CSNotificationAdjunctListViewController
- (void)viewDidLoad {
    %orig;
    sAdjunct = self;
    dispatch_async(dispatch_get_main_queue(), ^{ OWQuietUpdate(); });
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    sAdjunct = self;
    OWQuietUpdate();
}
- (BOOL)isPresentingContent {
    return %orig || sCard.superview != nil;
}
%end

%end

%ctor {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
    dlopen("/System/Library/PrivateFrameworks/DoNotDisturb.framework/DoNotDisturb", RTLD_NOW);
    %init(OWShade);
}
