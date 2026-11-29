// Уведомления в виде iOS 12/13. Размеры сняты с iPhone 5s, шрифты сверены с прошивкой iOS 13.7.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <notify.h>

BOOL OWUILocked(void);
NSString *OWShadeReport(void);
BOOL OWIsQuiet(id request);
extern NSString *const OWQuietText;

@interface NCNotificationShortLookView : UIView
- (NSString *)primaryText;
- (NSString *)primarySubtitleText;
- (NSString *)secondaryText;
- (NSString *)summaryText;
- (NSString *)footerText;
- (NSDate *)date;
- (UIImage *)prominentIcon;
- (UIImage *)subordinateIcon;
- (UIImage *)thumbnail;
- (UIView *)backgroundMaterialView;
- (UIView *)notificationContentView;
- (BOOL)isNotificationContentViewHidden;
- (BOOL)isHighlighted;
@end

@interface NCNotificationListSectionRevealHintView : UIView
@end
@interface NCNotificationListHeaderTitleView : UIView
@end
@interface NCNotificationListCell : UIView
@end
@interface NCNotificationGroupList : NSObject
@end
@interface SBLockScreenManager : NSObject
@end
@interface PLPlatterActionButton : UIControl
- (UILabel *)titleLabel;
@end
@interface PLPlatterActionButtonsView : UIView
- (UIView *)clippingView;
- (UIStackView *)buttonsStackView;
@end

static const CGFloat kRadius = 13;
static const CGFloat kInset = 12;
static const CGFloat kHeader = 38;
static const CGFloat kLine = 19;
static const CGFloat kBottom = 11;
static const CGFloat kThumb = 40;
static char kCardKey, kLineKey;

static id OWGet(id target, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (![target respondsToSelector:selector]) return nil;
    IMP imp = [target methodForSelector:selector];
    return ((id (*)(id, SEL))imp)(target, selector);
}

static id OWRequest(UIView *view) {
    UIResponder *next = view.nextResponder;
    while (next && ![next respondsToSelector:NSSelectorFromString(@"notificationRequest")]) next = next.nextResponder;
    return OWGet(next, @"notificationRequest");
}

static NSString *OWAppName(UIView *view) {
    id request = OWRequest(view);
    id content = OWGet(request, @"content");
    NSString *name = OWGet(content, @"header");
    if (!name.length) name = OWGet(content, @"defaultHeader");
    return name;
}

static NSString *OWAge(NSDate *date) {
    if (![date isKindOfClass:NSDate.class]) return @"";
    NSTimeInterval age = -date.timeIntervalSinceNow;
    if (age < 60 && age > -60) return @"now";
    NSCalendar *calendar = NSCalendar.currentCalendar;
    if (age > 0 && age < 3600) return [NSString stringWithFormat:@"%dm ago", (int)(age / 60)];
    if (age > 0 && [calendar isDateInToday:date]) return [NSString stringWithFormat:@"%dh ago", (int)(age / 3600)];
    NSDateFormatter *format = [NSDateFormatter new];
    format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US"];
    format.timeStyle = NSDateFormatterShortStyle;
    format.dateStyle = NSDateFormatterMediumStyle;
    format.doesRelativeDateFormatting = YES;
    return [format stringFromDate:date];
}

static NSAttributedString *OWText(NSString *text, UIFont *font, UIColor *color) {
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.minimumLineHeight = kLine;
    style.maximumLineHeight = kLine;
    style.lineBreakMode = NSLineBreakByWordWrapping;
    return [[NSAttributedString alloc] initWithString:text ?: @"" attributes:@{
        NSFontAttributeName: font, NSForegroundColorAttributeName: color, NSParagraphStyleAttributeName: style}];
}

@interface OW13Card : UIView
@property (nonatomic, weak) NCNotificationShortLookView *look;
- (void)refresh;
- (CGFloat)heightForWidth:(CGFloat)width;
@end

static NSHashTable *sCards;

@implementation OW13Card {
    UIVisualEffectView *_blur;
    UIImageView *_icon, *_thumb;
    UILabel *_app, *_when, *_title, *_subtitle, *_body, *_footer;
    UIView *_shade, *_grabber;
    UIImageView *_moon;
    BOOL _dark;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.clipsToBounds = YES;
        self.layer.cornerRadius = kRadius;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        _blur = [[UIVisualEffectView alloc] initWithEffect:
            [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial]];
        [self addSubview:_blur];
        _icon = [UIImageView new];
        _icon.contentMode = UIViewContentModeScaleAspectFit;
        _icon.clipsToBounds = YES;
        _icon.layer.cornerRadius = 4.5;
        _thumb = [UIImageView new];
        _thumb.contentMode = UIViewContentModeScaleAspectFill;
        _thumb.clipsToBounds = YES;
        _thumb.layer.cornerRadius = 4;
        _app = [UILabel new];
        _when = [UILabel new];
        _when.textAlignment = NSTextAlignmentRight;
        _title = [UILabel new];
        _subtitle = [UILabel new];
        _body = [UILabel new];
        _body.numberOfLines = 4;
        _footer = [UILabel new];
        for (UIView *view in @[_icon, _thumb, _app, _when, _title, _subtitle, _body, _footer])
            [_blur.contentView addSubview:view];
        _shade = [UIView new];
        _shade.backgroundColor = [UIColor colorWithWhite:0 alpha:0.12];
        _shade.hidden = YES;
        [_blur.contentView addSubview:_shade];
        // полоска снизу у всплывающего уведомления
        _grabber = [UIView new];
        _grabber.backgroundColor = [UIColor.labelColor colorWithAlphaComponent:0.22];
        _grabber.layer.cornerRadius = 1.75;
        _grabber.hidden = YES;
        [_blur.contentView addSubview:_grabber];
        _moon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"moon.fill"]];
        _moon.contentMode = UIViewContentModeScaleAspectFit;
        _moon.tintColor = UIColor.whiteColor;
        _moon.hidden = YES;
        [_blur.contentView addSubview:_moon];
    }
    return self;
}

// уведомление «Do Not Disturb» выглядит по-своему: тёмная карточка с луной
- (BOOL)isQuiet {
    return [self.look.secondaryText isEqualToString:OWQuietText] || OWIsQuiet(OWRequest(self.look));
}

- (NSString *)footerString {
    NSString *text = self.look.summaryText;
    if (!text.length) text = self.look.footerText;
    return text;
}

- (CGFloat)textWidth:(CGFloat)width {
    CGFloat thumb = self.look.thumbnail ? kThumb + 8 : 0;
    return MAX(40, width - 2 * kInset - thumb);
}

- (CGFloat)bodyHeight:(CGFloat)width {
    NSString *text = self.look.secondaryText;
    if (!text.length) return 0;
    CGRect box = [OWText(text, [UIFont systemFontOfSize:15], UIColor.labelColor)
        boundingRectWithSize:CGSizeMake([self textWidth:width], CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin context:nil];
    return MIN(4, MAX(1, round(box.size.height / kLine))) * kLine;
}

- (CGFloat)heightForWidth:(CGFloat)width {
    if ([self isQuiet]) return 101;
    CGFloat text = 0;
    if (self.look.primaryText.length) text += kLine;
    if (self.look.primarySubtitleText.length) text += kLine;
    text += [self bodyHeight:width];
    if (self.look.thumbnail) text = MAX(text, kThumb);
    CGFloat height = kHeader + text + kBottom;
    if ([self footerString].length) height += kLine + 4;
    return height;
}

- (void)refresh {
    NCNotificationShortLookView *look = self.look;
    UIColor *dim = [UIColor.labelColor colorWithAlphaComponent:0.5];
    UIColor *text = UIColor.labelColor;
    _icon.image = look.subordinateIcon ?: look.prominentIcon;
    _thumb.image = look.thumbnail;
    NSString *name = OWAppName(look);
    _app.attributedText = [[NSAttributedString alloc] initWithString:name.localizedUppercaseString ?: @""
        attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:13], NSForegroundColorAttributeName: dim}];
    _when.font = [UIFont systemFontOfSize:13];
    _when.textColor = dim;
    _when.text = OWAge(look.date);
    _title.attributedText = OWText(look.primaryText, [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold], text);
    _title.lineBreakMode = NSLineBreakByTruncatingTail;
    _subtitle.attributedText = OWText(look.primarySubtitleText, [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold], text);
    _subtitle.lineBreakMode = NSLineBreakByTruncatingTail;
    _body.attributedText = OWText(look.secondaryText, [UIFont systemFontOfSize:15], text);
    _body.lineBreakMode = NSLineBreakByTruncatingTail;
    _footer.font = [UIFont systemFontOfSize:13];
    _footer.textColor = dim;
    _footer.text = [self footerString];
    _shade.hidden = !look.isHighlighted;
    // у карточек, лежащих под верхней в стопке, текста не видно
    _blur.contentView.alpha = look.isNotificationContentViewHidden ? 0 : 1;
    BOOL quiet = [self isQuiet];
    if (quiet != _dark) {
        _dark = quiet;
        _blur.effect = [UIBlurEffect effectWithStyle:
            quiet ? UIBlurEffectStyleSystemThinMaterialDark : UIBlurEffectStyleSystemThinMaterial];
    }
    _moon.hidden = !quiet;
    _icon.hidden = quiet;
    _when.hidden = quiet;
    if (quiet) {
        _app.attributedText = [[NSAttributedString alloc] initWithString:@"DO NOT DISTURB" attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:13],
            NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.5]}];
        _body.attributedText = OWText(OWQuietText, [UIFont systemFontOfSize:15], UIColor.whiteColor);
    }
    [self setNeedsLayout];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width;
    _blur.frame = self.bounds;
    _shade.frame = self.bounds;
    _grabber.hidden = ![NSStringFromClass([self.window class]) containsString:@"Banner"];
    _grabber.frame = CGRectMake((width - 36) / 2, self.bounds.size.height - 8.5, 36, 3.5);
    _icon.frame = CGRectMake(10, 10, 20, 20);
    CGFloat nameX = _icon.image ? 38 : kInset;
    CGFloat whenWidth = ceil([_when sizeThatFits:CGSizeMake(width, 20)].width);
    _when.frame = CGRectMake(width - 15 - whenWidth, 11, whenWidth, 18);
    _app.frame = CGRectMake(nameX, 11, MAX(0, width - 15 - whenWidth - 8 - nameX), 18);
    CGFloat textWidth = [self textWidth:width];
    CGFloat y = kHeader;
    _title.hidden = self.look.primaryText.length == 0;
    if (!_title.hidden) { _title.frame = CGRectMake(kInset, y, textWidth, kLine); y += kLine; }
    _subtitle.hidden = self.look.primarySubtitleText.length == 0;
    if (!_subtitle.hidden) { _subtitle.frame = CGRectMake(kInset, y, textWidth, kLine); y += kLine; }
    CGFloat body = [self bodyHeight:width];
    _body.frame = CGRectMake(kInset, y, textWidth, body);
    _thumb.hidden = self.look.thumbnail == nil;
    _thumb.frame = CGRectMake(width - kInset - kThumb, kHeader, kThumb, kThumb);
    _footer.hidden = [self footerString].length == 0;
    _footer.frame = CGRectMake(kInset, self.bounds.size.height - kBottom - kLine + 2, width - 2 * kInset, kLine);
    if ([self isQuiet]) {
        CGFloat height = self.bounds.size.height;
        _title.hidden = _subtitle.hidden = _thumb.hidden = _footer.hidden = YES;
        _app.frame = CGRectMake(kInset, 11, width - 2 * kInset, 18);
        CGSize fit = [_body sizeThatFits:CGSizeMake(width - 76, 3 * kLine)];
        _body.frame = CGRectMake(kInset, 36, width - 76, MIN(3 * kLine, ceil(fit.height)));
        _moon.frame = CGRectMake(width - 44, height / 2 - 9, 24, 24);
    }
}
@end

static OW13Card *OWCard(NCNotificationShortLookView *look, BOOL create) {
    OW13Card *card = objc_getAssociatedObject(look, &kCardKey);
    if (!card && create) {
        card = [[OW13Card alloc] initWithFrame:look.bounds];
        card.look = look;
        objc_setAssociatedObject(look, &kCardKey, card, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [sCards addObject:card];
    }
    return card;
}

static void OWDress(NCNotificationShortLookView *look) {
    OW13Card *card = OWCard(look, YES);
    if (card.superview != look) [look addSubview:card];
    card.frame = look.bounds;
    // родные фон и содержимое прячем, жесты и нажатия остаются системными.
    // Прозрачность содержимого не трогаем: по ней iOS 17 отвечает в isNotificationContentViewHidden,
    // и карточка прятала бы свой текст вместе с ним.
    ((UIView *)OWGet(look, @"backgroundMaterialView")).alpha = 0;
    ((UIView *)OWGet(look, @"notificationContentView")).hidden = YES;
    if (look.subviews.lastObject != card) [look bringSubviewToFront:card];
    [card refresh];
}

%group OWNotifications

%hook NCNotificationShortLookView
- (void)layoutSubviews {
    %orig;
    OWDress(self);
}
- (CGSize)sizeThatFits:(CGSize)size {
    CGSize original = %orig;
    OW13Card *card = OWCard(self, YES);
    return CGSizeMake(original.width, [card heightForWidth:size.width]);
}
- (CGSize)sizeThatFitsContentWithSize:(CGSize)size {
    CGSize original = %orig;
    OW13Card *card = OWCard(self, YES);
    return CGSizeMake(original.width, [card heightForWidth:size.width]);
}
- (void)setNotificationContentViewHidden:(BOOL)hidden {
    %orig;
    [self setNeedsLayout];
}
- (void)setHighlighted:(BOOL)highlighted {
    %orig;
    [self setNeedsLayout];
}
- (void)setPrimaryText:(NSString *)text { %orig; [self setNeedsLayout]; }
- (void)setSecondaryText:(NSString *)text { %orig; [self setNeedsLayout]; }
- (void)setDate:(NSDate *)date { %orig; [self setNeedsLayout]; }
- (void)_setCornerRadius:(CGFloat)radius { %orig(kRadius); }
- (void)_setContinuousCornerRadius:(CGFloat)radius { %orig(kRadius); }
%end

// ---------- Кнопки при смахивании: общий блок с разделителями ----------
%hook NCNotificationListCell
- (CGFloat)buttonsCornerRadiusForSwipeInteraction:(id)interaction {
    return kRadius;
}
%end

%hook PLPlatterActionButtonsView
- (void)layoutSubviews {
    %orig;
    UIStackView *stack = self.buttonsStackView;
    if (!stack) return;
    if (stack.spacing != 0) {
        stack.spacing = 0;
        [stack layoutIfNeeded];
    }
    UIView *clip = self.clippingView ?: stack;
    clip.layer.cornerRadius = kRadius;
    clip.layer.cornerCurve = kCACornerCurveContinuous;
    clip.layer.masksToBounds = YES;
    BOOL vertical = stack.axis == UILayoutConstraintAxisVertical;
    NSUInteger index = 0;
    for (UIView *button in stack.arrangedSubviews) {
        UIView *line = objc_getAssociatedObject(button, &kLineKey);
        if (!line) {
            line = [UIView new];
            line.userInteractionEnabled = NO;
            line.backgroundColor = [UIColor.labelColor colorWithAlphaComponent:0.25];
            line.layer.zPosition = 100;
            objc_setAssociatedObject(button, &kLineKey, line, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [button addSubview:line];
        }
        CGFloat pixel = 1 / UIScreen.mainScreen.scale;
        line.frame = vertical ? CGRectMake(0, 0, button.bounds.size.width, pixel)
            : CGRectMake(0, 0, pixel, button.bounds.size.height);
        line.hidden = index++ == 0;
    }
}
%end

%hook PLPlatterActionButton
- (void)setCornerRadius:(CGFloat)radius {
    %orig(0);
}
- (void)setTitle:(NSString *)title {
    %orig([title isEqualToString:@"Options"] ? @"Manage" : title);
}
- (void)layoutSubviews {
    %orig;
    UIFont *font = [UIFont systemFontOfSize:15];
    if (![self.titleLabel.font isEqual:font]) self.titleLabel.font = font;
}
%end

// ---------- Кнопка «View» при смахивании, как в iOS 13 ----------
// В iOS 17 она есть в списке действий между «Options» и «Clear», но обычно выключена.
%hook NCNotificationGroupList
- (BOOL)_shouldShowViewActionForRequest:(id)request {
    return YES;
}
%end

// ---------- Заголовок группы ----------
%hook NCNotificationListHeaderTitleView
- (UIFont *)_labelFont {
    return [UIFont systemFontOfSize:22];
}
%end

%end

// ---------- «No Older Notifications» только в шторке уведомлений ----------
static NSHashTable *sHints;
static NSInteger sAppearLocked, sAppearUnlocked;

// Менеджер блокировки запоминаем, когда система сама спрашивает у него состояние: так не нужно
// ничего создавать при запуске SpringBoard. Запасной источник — системное уведомление о блокировке.
static __weak id sLockManager;
static int sLockToken = NOTIFY_TOKEN_INVALID;

BOOL OWUILocked(void) {
    id manager = sLockManager;
    SEL selector = NSSelectorFromString(@"isUILocked");
    if ([manager respondsToSelector:selector]) {
        IMP imp = [manager methodForSelector:selector];
        return ((BOOL (*)(id, SEL))imp)(manager, selector);
    }
    uint64_t state = 1;
    if (sLockToken == NOTIFY_TOKEN_INVALID || notify_get_state(sLockToken, &state) != NOTIFY_STATUS_OK) return YES;
    return state != 0;
}

// Прячем только надпись: видимостью самого вида управляет система.
static void OWHint(UIView *hint) {
    [sHints addObject:hint];
    UIView *label = OWGet(hint, @"revealHintTitle");
    if (![label isKindOfClass:UIView.class]) return;
    BOOL hide = OWUILocked();
    if (label.hidden != hide) label.hidden = hide;
}

static void OWHints(void) {
    for (UIView *hint in sHints.allObjects) OWHint(hint);
}

%group OWHintGroup

%hook SBLockScreenManager
- (BOOL)isUILocked {
    sLockManager = self;
    return %orig;
}
%end

%hook NCNotificationListSectionRevealHintView
- (void)layoutSubviews { %orig; OWHint(self); }
- (void)didMoveToWindow { %orig; OWHint(self); }
- (void)setRevealPercentage:(double)percentage { %orig; OWHint(self); }
- (void)setForceRevealed:(BOOL)revealed { %orig; OWHint(self); }
%end

%hook CSCoverSheetViewController
- (void)viewWillAppear:(BOOL)animated { %orig; OWHints(); }
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    OWHints();
    if (OWUILocked()) sAppearLocked++; else sAppearUnlocked++;
}
%end

%end

// ---------- Раздел отчёта (без текста самих уведомлений) ----------
static void OWCountViews(UIView *view, NSCountedSet *classes) {
    NSString *name = NSStringFromClass([view class]);
    if ([name hasPrefix:@"NC"] || [name hasPrefix:@"PL"] || [name containsString:@"Notification"] || [name containsString:@"Platter"])
        [classes addObject:name];
    for (UIView *sub in view.subviews) OWCountViews(sub, classes);
}

NSString *OWNotificationsReport(void) {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"notif: locked=%d coverLocked=%ld coverUnlocked=%ld hints=%lu cards=%lu\n", OWUILocked(),
        (long)sAppearLocked, (long)sAppearUnlocked, (unsigned long)sHints.allObjects.count, (unsigned long)sCards.allObjects.count];
    for (UIView *hint in sHints.allObjects) {
        UIView *label = OWGet(hint, @"revealHintTitle");
        BOOL isView = [label isKindOfClass:UIView.class];
        CGRect frame = isView ? [label convertRect:label.bounds toView:nil] : CGRectZero;
        NSString *hiddenBy = @"";
        for (UIView *up = hint; up; up = up.superview)
            if (up.hidden || up.alpha < 0.01) { hiddenBy = NSStringFromClass([up class]); break; }
        [out appendFormat:@"hint win=%@ label=%d hidden=%d alpha=%.2f frame=%@ hiddenBy=%@\n",
            hint.window ? NSStringFromClass([hint.window class]) : @"-", isView, isView && label.hidden,
            isView ? label.alpha : 0, NSStringFromCGRect(frame), hiddenBy];
    }
    for (OW13Card *card in sCards.allObjects) {
        if (!card.window) continue;
        [out appendFormat:@"card %@ in %@ %.0fx%.0f app=%@\n", NSStringFromClass([card.look class]),
            NSStringFromClass([card.window class]), card.bounds.size.width, card.bounds.size.height, OWAppName(card.look)];
    }
    [out appendString:OWShadeReport()];
    NSCountedSet *classes = [NSCountedSet set];
    SEL all = NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:");
    if ([UIWindow respondsToSelector:all]) {
        IMP imp = [UIWindow methodForSelector:all];
        for (UIView *window in ((NSArray *(*)(id, SEL, BOOL, BOOL))imp)(UIWindow.class, all, YES, NO))
            OWCountViews(window, classes);
    }
    for (NSString *name in classes)
        [out appendFormat:@"%@ x%lu\n", name, (unsigned long)[classes countForObject:name]];
    return out;
}

%ctor {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
    sCards = [NSHashTable weakObjectsHashTable];
    sHints = [NSHashTable weakObjectsHashTable];
    %init(OWNotifications);
    %init(OWHintGroup);
    // после блокировки и разблокировки заново решаем, показывать ли надпись
    notify_register_dispatch("com.apple.springboard.lockstate", &sLockToken, dispatch_get_main_queue(), ^(int t) {
        dispatch_async(dispatch_get_main_queue(), ^{ OWHints(); });
    });
    // «now» со временем превращается в «5m ago»
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSTimer scheduledTimerWithTimeInterval:30 repeats:YES block:^(NSTimer *timer) {
            for (OW13Card *card in sCards.allObjects) if (card.window) [card refresh];
        }];
    });
}
