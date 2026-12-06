// Уведомления в виде iOS 12/13. Размеры взяты из прошивки iOS 13.4.1 (NCNotificationContentView,
// PLPlatterHeaderContentView) и сверены со снимками iPhone 5s.
#import <UIKit/UIKit.h>
#import "OWFeatures.h"
#import <objc/runtime.h>
#import <notify.h>
#include <dlfcn.h>
#import <substrate.h>

BOOL OWUILocked(void);
NSString *OWShadeReport(void);
BOOL OWIsQuiet(id request);
extern NSString *const OWQuietText;
BOOL OWOwnOlder(void);
BOOL OWReallyLocked(void);
void OWOlderHold(NSTimeInterval seconds);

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
@interface NCNotificationViewController : UIViewController
@end
@interface PLExpandedPlatterPresentationController : UIPresentationController
@end
@interface NCNotificationStructuredListViewController : UIViewController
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
static const CGFloat kInset = 12;          // отступ платформы 10 и поле содержимого 2
static const CGFloat kRight = 15;          // отступ 10 и поле 5
static const CGFloat kIconTop = 30;        // начало текста под значком приложения: 10 + 20
static const CGFloat kNoIconTop = 25;      // без значка — по базовой линии названия
static const CGFloat kFirstLine = 23;      // до базовой линии первой строки
static const CGFloat kLine = 19;           // шаг строк
static const CGFloat kFooterLine = 24;     // до строки «3 more messages»
static const CGFloat kBottom = 15;         // 5 + 10 под последней строкой
static const CGFloat kThumb = 35;
static char kCardKey;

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
    style.lineBreakMode = NSLineBreakByWordWrapping;
    return [[NSAttributedString alloc] initWithString:text ?: @"" attributes:@{
        NSFontAttributeName: font, NSForegroundColorAttributeName: color, NSParagraphStyleAttributeName: style}];
}

// 13.4.1, PLPlatterView и кнопки при смахивании: подложка по рецепту 1 — «platters» в светлой теме и
// «plattersDark» в тёмной. В CoreMaterial iOS 17.4.1 оба рецепта совпадают с 13.4.1, поэтому берутся оттуда.
static NSString *OWRecipe(BOOL dark) { return dark ? @"plattersDark" : @"platters"; }

static UIView *OWPlatterMaterial(BOOL dark) {
    Class cls = NSClassFromString(@"MTMaterialView");
    SEL make = NSSelectorFromString(@"materialViewWithRecipeNamed:");
    if (![cls respondsToSelector:make]) return nil;
    UIView *view = ((id (*)(id, SEL, id))[cls methodForSelector:make])(cls, make, OWRecipe(dark));
    view.userInteractionEnabled = NO;
    return view;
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
    UIView *_material;
    BOOL _materialDark;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.clipsToBounds = YES;
        self.layer.cornerRadius = kRadius;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        // эффекта у самого контейнера нет: фон рисует системный материал под ним
        _blur = [[UIVisualEffectView alloc] initWithEffect:nil];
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
        // 13.4.1, NCNotificationGrabberView: чёрный 15 % в обеих темах, торцы круглые
        _grabber.backgroundColor = [UIColor colorWithWhite:0 alpha:0.15];
        _grabber.layer.cornerRadius = 1.5;
        _grabber.hidden = YES;
        [_blur.contentView addSubview:_grabber];
        // как в 13.4.1: DoNotDisturbKit задаёт значок moon.fill, а UserNotificationsUIKit берёт его размером
        // стиля Title 3 (20 pt), крупного масштаба, и кладёт по центру квадрата 35×35
        UIImageSymbolConfiguration *size = [UIImageSymbolConfiguration configurationWithPointSize:20
            weight:UIImageSymbolWeightUnspecified scale:UIImageSymbolScaleLarge];
        NSBundle *glyphs = [NSBundle bundleWithPath:@"/var/jb/Library/OldWallpaper15/Status/Glyphs13.bundle"];
        UIImage *moon = glyphs ? [UIImage imageNamed:@"moon.fill" inBundle:glyphs withConfiguration:size] : nil;
        if (!moon) moon = [UIImage systemImageNamed:@"moon.fill" withConfiguration:size];
        _moon = [[UIImageView alloc] initWithImage:[moon imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]];
        _moon.contentMode = UIViewContentModeCenter;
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

// у «Do Not Disturb» вместо вложения луна того же размера
- (CGFloat)textWidth:(CGFloat)width {
    CGFloat thumb = (self.look.thumbnail || [self isQuiet]) ? kThumb + kRight : 0;
    return MAX(40, width - kInset - kRight - thumb);
}

- (NSString *)bodyString {
    return [self isQuiet] ? OWQuietText : self.look.secondaryText;
}

- (NSInteger)bodyLines:(CGFloat)width {
    NSString *text = [self bodyString];
    if (!text.length) return 0;
    UIFont *font = [UIFont systemFontOfSize:15];
    CGRect box = [OWText(text, font, UIColor.labelColor)
        boundingRectWithSize:CGSizeMake([self textWidth:width], CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin context:nil];
    return (NSInteger)MIN(4, MAX(1, round(box.size.height / font.lineHeight)));
}

- (BOOL)showsTitle { return ![self isQuiet] && self.look.primaryText.length > 0; }
- (BOOL)showsSubtitle { return ![self isQuiet] && self.look.primarySubtitleText.length > 0; }
- (BOOL)showsFooter { return ![self isQuiet] && [self footerString].length > 0; }

- (CGFloat)textTop {
    BOOL icon = ![self isQuiet] && (self.look.subordinateIcon || self.look.prominentIcon);
    return icon ? kIconTop : kNoIconTop;
}

// высота считается так же, как в iOS 13
- (CGFloat)heightForWidth:(CGFloat)width {
    CGFloat height = [self textTop];
    if ([self showsTitle]) height += kFirstLine;
    if ([self showsSubtitle]) height += [self showsTitle] ? kLine : kFirstLine;
    NSInteger lines = [self bodyLines:width];
    if (lines) {
        height += lines * kLine;
        if (![self showsTitle] && ![self showsSubtitle]) height += kFirstLine - kLine;
    }
    if (self.look.thumbnail) height = MAX(height, [self textTop] + kThumb);
    if ([self showsFooter]) height += kFooterLine;
    return height + kBottom;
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
    _body.attributedText = OWText([self bodyString], [UIFont systemFontOfSize:15], text);
    _body.lineBreakMode = NSLineBreakByTruncatingTail;
    _footer.font = [UIFont systemFontOfSize:13];
    _footer.textColor = dim;
    _footer.text = [self footerString];
    _shade.hidden = !look.isHighlighted;
    // у карточек, лежащих под верхней в стопке, текста не видно
    _blur.contentView.alpha = look.isNotificationContentViewHidden ? 0 : 1;
    BOOL quiet = [self isQuiet];
    // «Do Not Disturb» тёмная всегда, остальные карточки следуют теме
    if (quiet != _dark) {
        _dark = quiet;
        self.overrideUserInterfaceStyle = quiet ? UIUserInterfaceStyleDark : UIUserInterfaceStyleUnspecified;
    }
    BOOL dark = quiet || look.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    if (!_material || dark != _materialDark) {
        [_material removeFromSuperview];
        _material = OWPlatterMaterial(dark);
        _materialDark = dark;
        if (_material) [self insertSubview:_material atIndex:0];
        _material.frame = self.bounds;
    }
    ((UIView *)OWGet(look, @"backgroundMaterialView")).alpha = 0;
    if (!_material && !_blur.effect)
        _blur.effect = [UIBlurEffect effectWithStyle:dark ? UIBlurEffectStyleSystemThinMaterialDark
            : UIBlurEffectStyleSystemThinMaterial];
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

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    if (previous.userInterfaceStyle != self.traitCollection.userInterfaceStyle) [self refresh];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self setNeedsLayout];
}

// ставит надпись так, чтобы базовая линия первой строки оказалась на заданной высоте
static void OWPlace(UILabel *label, CGFloat baseline, CGFloat width, NSInteger lines) {
    NSAttributedString *text = label.attributedText;
    UIFont *font = text.length ? [text attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] : nil;
    if (!font) font = [UIFont systemFontOfSize:15];
    label.frame = CGRectMake(kInset, baseline - font.ascender, width, ceil(lines * font.lineHeight));
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width, height = self.bounds.size.height;
    _material.frame = self.bounds;
    _blur.frame = self.bounds;
    _shade.frame = self.bounds;
    _grabber.hidden = ![NSStringFromClass([self.window class]) containsString:@"Banner"];
    _grabber.frame = CGRectMake(width / 2 - 17.5, height - 7, 35, 3);
    _icon.frame = CGRectMake(10, 10, 20, 20);
    BOOL quiet = [self isQuiet];
    CGFloat nameX = (_icon.image && !quiet) ? 38 : kInset;
    CGFloat whenWidth = quiet ? 0 : ceil([_when sizeThatFits:CGSizeMake(width, 20)].width);
    _when.frame = CGRectMake(width - kRight - whenWidth, 11, whenWidth, 18);
    _app.frame = CGRectMake(nameX, 11, MAX(0, width - kRight - whenWidth - 8 - nameX), 18);

    CGFloat textWidth = [self textWidth:width];
    CGFloat y = [self textTop];
    BOOL first = YES;
    _title.hidden = ![self showsTitle];
    if (!_title.hidden) {
        OWPlace(_title, y + kFirstLine, textWidth, 1);
        y += kFirstLine;
        first = NO;
    }
    _subtitle.hidden = ![self showsSubtitle];
    if (!_subtitle.hidden) {
        y += first ? kFirstLine : kLine;
        OWPlace(_subtitle, y, textWidth, 1);
        first = NO;
    }
    NSInteger lines = [self bodyLines:width];
    _body.hidden = lines == 0;
    if (lines) {
        CGFloat baseline = y + (first ? kFirstLine : kLine);
        OWPlace(_body, baseline, textWidth, lines);
    }
    _thumb.hidden = quiet || self.look.thumbnail == nil;
    _thumb.frame = CGRectMake(width - kRight - kThumb, [self textTop] + 8, kThumb, kThumb);
    _footer.hidden = ![self showsFooter];
    if (!_footer.hidden) {
        UIFont *font = _footer.font;
        _footer.frame = CGRectMake(kInset, height - kBottom - font.ascender, textWidth, ceil(font.lineHeight));
    }
    // 13.4.1: -[NCNotificationContentView _frameForThumbnailInRect:withContentViewInsets:] — квадрат
    // 35×35, на карточке левый край в 50 pt от правого, верх совпадает с верхом содержимого
    // (-[PLTitledPlatterView _mainContentFrame]: базовая линия заголовка); по высоте значок
    // центрируется, только если строка в карточке одна
    if (quiet) _moon.frame = CGRectMake(width - 50, [self textTop], 35, 35);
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

// 13.4.1, PLPlatterView: радиус платформы 13 pt. Круглее она быть не должна нигде: ни у самой
// карточки, ни у слоёв вокруг неё, которые iOS 17 скругляет по-своему.
static void OWClampOne(UIView *view) {
    if (view.layer.cornerRadius > kRadius + 0.5 && view.bounds.size.width > 250) view.layer.cornerRadius = kRadius;
}
static void OWClamp(UIView *view, NSInteger depth) {
    OWClampOne(view);
    if (depth <= 0) return;
    for (UIView *sub in view.subviews) OWClamp(sub, depth - 1);
}

static void OWDress(NCNotificationShortLookView *look) {
    OWClamp(look, 6);
    UIView *up = look.superview;
    for (NSInteger i = 0; up && i < 6 && ![up isKindOfClass:UIScrollView.class]; up = up.superview, i++) OWClampOne(up);
    OW13Card *card = OWCard(look, YES);
    if (card.superview != look) [look addSubview:card];
    card.frame = look.bounds;
    // родные фон и содержимое прячем, жесты и нажатия остаются системными.
    // Прозрачность содержимого не трогаем: по ней iOS 17 отвечает в isNotificationContentViewHidden,
    // и карточка прятала бы свой текст вместе с ним.
    // подложку показывает или прячет -refresh
    ((UIView *)OWGet(look, @"notificationContentView")).hidden = YES;
    if (look.subviews.lastObject != card) [look bringSubviewToFront:card];
    [card refresh];
}

static void OWCellGone(UIView *cell);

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
- (CGFloat)_cornerRadius { return kRadius; }
- (CGFloat)_continuousCornerRadius { return kRadius; }
%end

// края сложенных в стопку уведомлений и карточки приложений под списком — тот же радиус
%hook NCNotificationListStackDimmingOverlayView
- (id)initWithFrame:(CGRect)frame cornerRadius:(CGFloat)radius { return %orig(frame, kRadius); }
%end

%hook NCNotificationListSupplementaryHostingView
- (void)_setContinuousCornerRadius:(CGFloat)radius { %orig(kRadius); }
%end

// ---------- Кнопки при смахивании: общий блок с зазорами ----------
// у тёмной карточки «Do Not Disturb» кнопки тоже тёмные
static void OWCellStyle(UIView *cell) {
    id request = OWGet(OWGet(cell, @"contentViewController"), @"notificationRequest");
    UIUserInterfaceStyle style = OWIsQuiet(request) ? UIUserInterfaceStyleDark : UIUserInterfaceStyleUnspecified;
    if (cell.overrideUserInterfaceStyle != style) cell.overrideUserInterfaceStyle = style;
}

%hook NCNotificationListCell
- (CGFloat)buttonsCornerRadiusForSwipeInteraction:(id)interaction {
    return kRadius;
}
// ячейки переиспользуются, поэтому стиль каждый раз задаём заново
- (void)layoutSubviews {
    %orig;
    OWCellStyle(self);
    OWCellGone(self);
}
%end

%hook PLPlatterActionButtonsView
- (void)layoutSubviews {
    %orig;
    UIStackView *stack = self.buttonsStackView;
    if (!stack) return;
    UIView *cell = self.superview;
    while (cell && ![NSStringFromClass([cell class]) isEqualToString:@"NCNotificationListCell"]) cell = cell.superview;
    if (cell) OWCellStyle(cell);
    // 13.4.1 (NCNotificationListCellActionButtonsView): между кнопками не линия, а пустой зазор в 1 pt
    if (stack.spacing != 1) {
        stack.spacing = 1;
        [stack layoutIfNeeded];
    }
    UIView *clip = self.clippingView ?: stack;
    clip.layer.cornerRadius = kRadius;
    clip.layer.cornerCurve = kCACornerCurveContinuous;
    clip.layer.masksToBounds = YES;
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
    // 13.4.1: шрифт подписи — Subheadline, то есть меняется вместе с размером текста в настройках
    UIFont *font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline
        compatibleWithTraitCollection:self.traitCollection];
    if (![self.titleLabel.font isEqual:font]) self.titleLabel.font = font;
    // та же подложка, что у самих уведомлений (13.4.1, NCNotificationListCellActionButton)
    UIView *back = OWGet(self, @"backgroundView");
    SEL name = NSSelectorFromString(@"recipeName"), set = NSSelectorFromString(@"setRecipeName:");
    if (![back respondsToSelector:name] || ![back respondsToSelector:set]) return;
    NSString *wanted = OWRecipe(self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    if (![((id (*)(id, SEL))[back methodForSelector:name])(back, name) isEqual:wanted])
        ((void (*)(id, SEL, id))[back methodForSelector:set])(back, set, wanted);
}
%end

// ---------- Кнопка «View» при смахивании, как в iOS 13 ----------
// В iOS 17 она есть в списке действий между «Options» и «Clear», но обычно выключена.
%hook NCNotificationGroupList
- (BOOL)_shouldShowViewActionForRequest:(id)request {
    return YES;
}
%end

// ---------- Поля списка по бокам, как в iOS 13 ----------
%hook NCNotificationStructuredListViewController
- (CGFloat)insetHorizontalMarginForNotificationListComponent:(id)component {
    return 8;
}
%end

// ---------- Заголовок группы ----------
%hook NCNotificationListHeaderTitleView
- (UIFont *)_labelFont {
    return [UIFont systemFontOfSize:22];
}
%end

%end

// ---------- Удаление из «View», как в iOS 13.4.1 ----------
// Действие, убирающее уведомление, закрывает развёрнутую карточку «к краю»
// (PLViewControllerEdgeAnimator): окно уезжает за нижний край, уменьшаясь до 0,9, размытие под ним
// гаснет, а список перестраивается только после этого. Удаляемой строки под размытием не видно.
static CFTimeInterval sGoneAt, sHideUntil;
static NSString *sGoneID;
static NSHashTable *sCells;
static char kGoneKey;
static NSString *sViewExit = @"-";

static void OWCellGone(UIView *cell) {
    [sCells addObject:cell];
    id request = OWGet(OWGet(cell, @"contentViewController"), @"notificationRequest");
    id identifier = OWGet(request, @"notificationIdentifier");
    BOOL gone = sGoneID && CACurrentMediaTime() < sHideUntil && [identifier isEqual:sGoneID];
    BOOL was = objc_getAssociatedObject(cell, &kGoneKey) != nil;
    if (gone == was) return;
    cell.layer.mask = gone ? [CALayer layer] : nil;
    objc_setAssociatedObject(cell, &kGoneKey, gone ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void OWCellsCheck(void) {
    for (UIView *cell in sCells.allObjects) OWCellGone(cell);
}

// карточка уходит из «View»: строка прячется, а надпись ждёт конца ухода
void OWRemoveStart(NSString *identifier) {
    if (![identifier isKindOfClass:NSString.class]) return;
    sGoneID = identifier;
    sHideUntil = CACurrentMediaTime() + 2.5;
    OWCellsCheck();
    OWOlderHold(0.55);
    // если уведомление всё же осталось, строка возвращается
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        OWCellsCheck();
    });
}

static BOOL OWViewLeaving(void) {
    return sGoneAt && CACurrentMediaTime() - sGoneAt < 1.5;
}

static void OWRemoving(id controller) {
    id identifier = OWGet(OWGet(controller, @"notificationRequest"), @"notificationIdentifier");
    if (![identifier isKindOfClass:NSString.class]) return;
    sGoneID = identifier;
    sGoneAt = CACurrentMediaTime();
}

// пружина ухода из 13.4.1: масса 2, жёсткость 300. Затухание там задано 300, но Core Animation
// тех версий не пропускала больше критического (2·√(2·300))
static void *(*sOldEdgeAnimator)(id, SEL);

static void *OWEdgeAnimator(id self, SEL _cmd) {
    if (!OWViewLeaving()) return sOldEdgeAnimator(self, _cmd);
    sViewExit = @"edge";
    UISpringTimingParameters *spring = [[UISpringTimingParameters alloc] initWithMass:2 stiffness:300
        damping:2 * sqrt(600) initialVelocity:CGVectorMake(0, 0)];
    UIViewPropertyAnimator *animator = [[UIViewPropertyAnimator alloc] initWithDuration:0 timingParameters:spring];
    return (void *)CFBridgingRetain(animator);
}

%group OWRemoval

// типы аргументов и результата не используются, поэтому передаются как есть
%hook NCNotificationViewController
- (uintptr_t)_executeClearAction:(void *)argument {
    OWRemoving(self);
    return %orig;
}
- (uintptr_t)_askDelegateToExecuteAction:(id)action withParameters:(void *)parameters animated:(uintptr_t)animated {
    SEL destructive = NSSelectorFromString(@"isDestructiveAction");
    NSString *title = OWGet(action, @"title");
    BOOL removes = [title isEqual:@"Turn Off"] || [title isEqual:@"Delete"] || [title isEqual:@"Clear"];
    if (!removes && [action respondsToSelector:destructive])
        removes = ((BOOL (*)(id, SEL))[action methodForSelector:destructive])(action, destructive);
    if (removes) OWRemoving(self);
    return %orig;
}
%end

// тип перехода 1 — «к краю», как выбирает 13.4.1 после такого действия
%hook NCNotificationLongLookViewController
- (long long)viewControllerTransitionTypeForTransitionDelegate:(id)delegate {
    long long type = %orig;
    return OWViewLeaving() ? 1 : type;
}
%end

%hook PLExpandedPlatterTransitioningDelegate
- (id)animationControllerForDismissedController:(id)controller {
    id animator = %orig;
    if (OWViewLeaving()) sViewExit = NSStringFromClass([animator class]) ?: @"none";
    return animator;
}
%end

%hook PLExpandedPlatterPresentationController
- (void)dismissalTransitionWillBegin {
    if (OWViewLeaving()) OWRemoveStart(sGoneID);
    %orig;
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

// isUILocked отвечает «да» и для полностью открытой шторки на разблокированном телефоне, а iOS 17 при этом
// ещё и присылает lockcomplete. Настоящую блокировку выдаёт погасший экран; заканчивается она
// первым ответом «нет» при включённом экране.
static BOOL sReallyLocked = YES;
static CFTimeInterval sLockedAt;
static NSUInteger sBlanks;
static int sBlankToken = NOTIFY_TOKEN_INVALID;

static BOOL OWBlanked(void) {
    uint64_t state = 0;
    if (sBlankToken == NOTIFY_TOKEN_INVALID || notify_get_state(sBlankToken, &state) != NOTIFY_STATUS_OK) return NO;
    return state != 0;
}

// сразу после нажатия кнопки блокировки экран ещё горит, а isUILocked может отвечать «нет»
static void OWLockedNow(void) {
    sReallyLocked = YES;
    sLockedAt = CACurrentMediaTime();
}

BOOL OWReallyLocked(void) {
    if (!OWUILocked() && !OWBlanked() && CACurrentMediaTime() - sLockedAt > 1.5) sReallyLocked = NO;
    return sReallyLocked;
}

// Прячем только надпись: видимостью самого вида управляет система.
static void OWHint(UIView *hint) {
    [sHints addObject:hint];
    UIView *label = OWGet(hint, @"revealHintTitle");
    if (![label isKindOfClass:UIView.class]) return;
    // в шторке вместо системной надписи стоит своя, на месте как в iOS 13
    BOOL hide = OWReallyLocked() || OWOwnOlder();
    if (label.hidden != hide) label.hidden = hide;
}

static void OWHints(void) {
    for (UIView *hint in sHints.allObjects) OWHint(hint);
}

%group OWHintGroup

%hook SBLockScreenManager
// настоящая блокировка: при быстром выключении и включении экран может не успеть погаснуть
- (void)lockUIFromSource:(int)source withOptions:(id)options {
    OWLockedNow();
    %orig;
    OWHints();
}
- (void)lockUIFromSource:(int)source withOptions:(id)options completion:(id)completion {
    OWLockedNow();
    %orig;
    OWHints();
}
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
    [out appendFormat:@"lock: real=%d blanks=%lu\n", OWReallyLocked(), (unsigned long)sBlanks];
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
    [out appendFormat:@"view exit: %@\n", sViewExit];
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
    if (!OWFeatureOn(@"notifications")) return;
    sCards = [NSHashTable weakObjectsHashTable];
    sHints = [NSHashTable weakObjectsHashTable];
    sCells = [NSHashTable weakObjectsHashTable];
    dlopen("/System/Library/PrivateFrameworks/PlatterKit.framework/PlatterKit", RTLD_NOW);
    %init(OWNotifications);
    %init(OWRemoval);
    Class edge = NSClassFromString(@"PLViewControllerEdgeAnimator");
    SEL make = NSSelectorFromString(@"_newPropertyAnimator");
    if ([edge instancesRespondToSelector:make])
        MSHookMessageEx(edge, make, (IMP)OWEdgeAnimator, (IMP *)&sOldEdgeAnimator);
    %init(OWHintGroup);
    // после блокировки и разблокировки заново решаем, показывать ли надпись
    notify_register_dispatch("com.apple.springboard.lockstate", &sLockToken, dispatch_get_main_queue(), ^(int t) {
        dispatch_async(dispatch_get_main_queue(), ^{ OWHints(); });
    });
    notify_register_dispatch("com.apple.springboard.hasBlankedScreen", &sBlankToken, dispatch_get_main_queue(), ^(int t) {
        if (OWBlanked()) {
            OWLockedNow();
            sBlanks++;
        }
        OWHints();
    });
    // «now» со временем превращается в «5m ago»
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSTimer scheduledTimerWithTimeInterval:30 repeats:YES block:^(NSTimer *timer) {
            for (OW13Card *card in sCards.allObjects) if (card.window) [card refresh];
        }];
    });
}
