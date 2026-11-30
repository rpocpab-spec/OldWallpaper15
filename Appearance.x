// «Экран и яркость» как в iOS 13: старые миниатюры оформления, без «Размер текста» и «Жирный шрифт»
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <CoreText/CoreText.h>

static NSString *const kOWAppearance = @"/var/jb/Library/OldWallpaper15/Appearance";

@interface DBSDeviceAppearanceOptionView : UIView
- (id)_previewImageView;
- (UILabel *)_timeLabel;
- (UIView *)_checkmarkView;
- (unsigned long long)appearanceOption;
@end

static UIImage *OWThemeImage(BOOL dark) {
    static UIImage *light, *night;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        light = [UIImage imageWithContentsOfFile:[kOWAppearance stringByAppendingPathComponent:@"Light@2x.png"]];
        night = [UIImage imageWithContentsOfFile:[kOWAppearance stringByAppendingPathComponent:@"Dark@2x.png"]];
    });
    return dark ? night : light;
}

static void OWFindOptions(UIView *view, NSMutableArray *found) {
    if ([view isKindOfClass:NSClassFromString(@"DBSDeviceAppearanceOptionView")]) {
        [found addObject:view];
        return;
    }
    for (UIView *sub in view.subviews) OWFindOptions(sub, found);
}

// Левая миниатюра — светлая, правая — тёмная
static void OWDressOptions(UIView *option) {
    UIView *cell = option.superview;
    while (cell && ![cell isKindOfClass:UITableViewCell.class]) cell = cell.superview;
    if (!cell) return;
    NSMutableArray *options = [NSMutableArray array];
    OWFindOptions(cell, options);
    if (options.count != 2) return;
    CGFloat first = [options[0] convertPoint:CGPointZero toView:cell].x;
    CGFloat second = [options[1] convertPoint:CGPointZero toView:cell].x;
    if (first == second) return;
    for (NSInteger i = 0; i < 2; i++) {
        DBSDeviceAppearanceOptionView *view = options[i];
        if (![view respondsToSelector:@selector(_previewImageView)]) continue;
        UIImageView *preview = [view _previewImageView];
        if (![preview isKindOfClass:UIImageView.class]) continue;
        BOOL dark = i == 0 ? first > second : second > first;
        UIImage *image = OWThemeImage(dark);
        if (!image || preview.image == image) continue;
        preview.contentMode = UIViewContentModeScaleAspectFit;
        preview.layer.cornerRadius = 0;
        preview.layer.borderWidth = 0;
        preview.image = image;
    }
}

static BOOL OWUnwanted(id specifier) {
    NSMutableArray *words = [NSMutableArray array];
    for (NSString *selector in @[@"identifier", @"name"]) {
        if (![specifier respondsToSelector:NSSelectorFromString(selector)]) continue;
        id value = [specifier valueForKey:selector];
        if ([value isKindOfClass:NSString.class]) [words addObject:value];
    }
    NSSet *unwanted = [NSSet setWithObjects:@"TEXTSIZE", @"BOLDTEXT", @"РАЗМЕРТЕКСТА", @"ЖИРНЫЙШРИФТ", nil];
    for (NSString *word in words) {
        NSString *plain = [[word stringByReplacingOccurrencesOfString:@"_" withString:@""]
            stringByReplacingOccurrencesOfString:@" " withString:@""].uppercaseString;
        if ([unwanted containsObject:plain]) return YES;
    }
    return NO;
}

static BOOL OWIsGroup(id specifier) {
    return [specifier respondsToSelector:NSSelectorFromString(@"cellType")] && [[specifier valueForKey:@"cellType"] integerValue] == 0;
}

// Убирает строки и опустевший после них раздел
static void OWFilter(id specifiers) {
    if (![specifiers isKindOfClass:NSMutableArray.class]) return;
    NSMutableArray *list = specifiers;
    NSMutableArray *groups = [NSMutableArray array];
    id group = nil;
    NSMutableArray *removed = [NSMutableArray array];
    for (id specifier in list) {
        if (OWIsGroup(specifier)) group = specifier;
        else if (OWUnwanted(specifier)) {
            [removed addObject:specifier];
            if (group) [groups addObject:group];
        }
    }
    if (!removed.count) return;
    [list removeObjectsInArray:removed];
    for (id empty in groups) {
        NSUInteger at = [list indexOfObjectIdenticalTo:empty];
        if (at == NSNotFound) continue;
        if (at + 1 == list.count || OWIsGroup(list[at + 1])) [list removeObjectAtIndex:at];
    }
}

// ---------- Время и галочка под миниатюрами, как в iOS 13 ----------
static char kOWCheckKey;

@interface OW13Check : UIView
@property (nonatomic) BOOL on;
@end

@implementation OW13Check
// круг 22 pt; как на iOS 13, кольцо тонкое и цвета tertiaryLabel, форма галочки снята со скриншота
- (void)drawRect:(CGRect)rect {
    CGPoint c = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    CGRect circle = CGRectMake(c.x - 11, c.y - 11, 22, 22);
    if (!self.on) {
        UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(circle, 0.5, 0.5)];
        ring.lineWidth = 1;
        [UIColor.tertiaryLabelColor setStroke];
        [ring stroke];
        return;
    }
    [UIColor.systemBlueColor setFill];
    [[UIBezierPath bezierPathWithOvalInRect:circle] fill];
    UIBezierPath *mark = [UIBezierPath bezierPath];
    [mark moveToPoint:CGPointMake(c.x - 6.4, c.y + 0.6)];
    [mark addLineToPoint:CGPointMake(c.x - 2.85, c.y + 3.8)];
    [mark addLineToPoint:CGPointMake(c.x + 5.4, c.y - 4.1)];
    mark.lineWidth = 1.35;
    // галочка того же цвета, что и фон строки
    [UIColor.secondarySystemGroupedBackgroundColor setStroke];
    [mark stroke];
}
@end

// часы на миниатюре, как в iOS 13.4.1: 13 pt, начертание Light с системной «градацией» 4
static UIFont *OWTimeFont(void) {
    static UIFont *font;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIFont *light = [UIFont systemFontOfSize:13 weight:UIFontWeightLight];
        CTFontRef (*grade)(CTFontRef, int) =
            (CTFontRef (*)(CTFontRef, int))dlsym(RTLD_DEFAULT, "CTFontCreateCopyOfSystemUIFontWithGrade");
        CTFontRef graded = grade ? grade((__bridge CTFontRef)light, 4) : NULL;
        font = graded ? (UIFont *)CFBridgingRelease(graded) : light;
    });
    return font;
}

// на iOS 13 левая миниатюра с подписью и кружком стоит на 1 pt правее, правая — на 2 pt
static void OWShiftOption(UIView *view) {
    UIView *cell = view.superview;
    while (cell && ![cell isKindOfClass:UITableViewCell.class]) cell = cell.superview;
    if (!cell) return;
    CGFloat x = [view.superview convertPoint:view.center toView:cell].x;
    view.transform = CGAffineTransformMakeTranslation(x > cell.bounds.size.width / 2 ? 2 : 1, 0);
}

static void OWStyleOption(DBSDeviceAppearanceOptionView *view) {
    OWShiftOption(view);
    if ([view respondsToSelector:@selector(_timeLabel)]) {
        UILabel *time = [view _timeLabel];
        UIFont *font = OWTimeFont();
        if (![time.font isEqual:font]) time.font = font;
        // на iOS 13 время пишется с нулём впереди и стоит на этой высоте
        if (![time.text isEqualToString:@"09:41"]) time.text = @"09:41";
        time.transform = CGAffineTransformMakeTranslation(0, -1);
    }
    if (![view respondsToSelector:@selector(_checkmarkView)] || ![view respondsToSelector:@selector(appearanceOption)]) return;
    UIView *original = [view _checkmarkView];
    if (!original) return;
    [original.superview layoutIfNeeded];
    if (original.bounds.size.width <= 0) return;
    OW13Check *check = objc_getAssociatedObject(view, &kOWCheckKey);
    if (!check) {
        check = [OW13Check new];
        check.opaque = NO;
        check.backgroundColor = UIColor.clearColor;
        check.userInteractionEnabled = NO;
        objc_setAssociatedObject(view, &kOWCheckKey, check, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (check.superview != view) [view addSubview:check];
    original.alpha = 0;
    CGRect box = [original convertRect:original.bounds toView:view];
    // кружок на iOS 13 на 2 pt выше
    check.frame = CGRectMake(CGRectGetMidX(box) - 12, CGRectGetMidY(box) - 14, 24, 24);
    check.on = view.traitCollection.userInterfaceStyle == (view.appearanceOption == 1 ? 2 : 1);
    [check setNeedsDisplay];
}

%group OWDisplay

%hook DBSDeviceAppearanceOptionView
- (void)layoutSubviews {
    %orig;
    OWDressOptions(self);
    OWStyleOption(self);
}
- (void)_updateViewForCurrentInterfaceStyle:(long long)style {
    %orig;
    OWDressOptions(self);
    OWStyleOption(self);
}
%end

// значок яркости из iOS 13 вместо нового символа
static UIImage *OWSunImage(UIImage *current) {
    if (!current.isSymbolImage) return nil;
    NSString *text = current.description;
    NSString *name = [text containsString:@"sun.min"] ? @"LessBright" : [text containsString:@"sun.max"] ? @"MoreBright" : nil;
    if (!name) return nil;
    UIImage *old = [UIImage imageWithContentsOfFile:[kOWAppearance stringByAppendingPathComponent:
        [name stringByAppendingString:@"@2x.png"]]];
    // серый в обеих темах, каким бы ни был цвет самой картинки
    return [old imageWithTintColor:UIColor.systemGrayColor renderingMode:UIImageRenderingModeAlwaysOriginal];
}

// на iOS 13 полоска ползунка вдвое уже, чем на iOS 17
%hook UISlider
- (void)layoutSubviews {
    UIImage *less = OWSunImage(self.minimumValueImage), *more = OWSunImage(self.maximumValueImage);
    if (less) self.minimumValueImage = less;
    if (more) self.maximumValueImage = more;
    %orig;
}
- (CGRect)trackRectForBounds:(CGRect)bounds {
    CGRect track = %orig;
    return CGRectMake(track.origin.x, CGRectGetMidY(track) - 1, track.size.width, 2);
}
%end

%hook DBSSettingsController
// ячейка с миниатюрами на iOS 13 на 4 pt ниже, чем получается на iOS 17
- (double)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)path {
    double height = %orig;
    if (path.section == 0 && path.row == 0) return height > 150 ? height - 4 : 211;
    return height;
}
- (id)specifiers {
    id specifiers = %orig;
    OWFilter(specifiers);
    return specifiers;
}
%end

%end

// ---------- Главный список настроек, как в iOS 13.4.1 ----------
// Названия сверены с Settings.plist из PreferencesUI прошивки 13.4.1. Строки не удаляются из списка,
// а сжимаются до нуля: так не сбивается нумерация, которую ведёт сама система.
@interface PSUIPrefsListController : UIViewController
- (id)specifierAtIndexPath:(NSIndexPath *)path;
@end

static NSString *OWRootName(id specifier) {
    if (![specifier respondsToSelector:NSSelectorFromString(@"name")]) return nil;
    id name = [specifier valueForKey:@"name"];
    return [name isKindOfClass:NSString.class] ? name : nil;
}

static BOOL OWRootAbsent(id specifier) {
    static NSSet *absent;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        absent = [NSSet setWithObjects:@"StandBy", @"Home Screen & App Library", @"Exposure Notifications",
            @"Режим ожидания", @"Экран «Домой» и библиотека приложений", @"Уведомления о контакте", nil];
    });
    NSString *name = OWRootName(specifier);
    return name && [absent containsObject:name];
}

static void OWRootRename(id specifier) {
    static NSDictionary *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        BOOL russian = [NSLocale.preferredLanguages.firstObject hasPrefix:@"ru"];
        names = @{@"Focus": @"Do Not Disturb", @"Privacy & Security": @"Privacy", @"Siri": @"Siri & Search",
            @"App Store": russian ? @"iTunes Store и App Store" : @"iTunes & App Store",
            @"Passwords": @"Passwords & Accounts",
            @"Фокусирование": @"Не беспокоить", @"Конфиденциальность и безопасность": @"Конфиденциальность",
            @"Пароли": @"Пароли и учетные записи"};
    });
    NSString *name = OWRootName(specifier);
    NSString *old = name ? names[name] : nil;
    if (old) [specifier setValue:old forKey:@"name"];
}

%group OWRoot

%hook PSUIPrefsListController
- (double)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)path {
    double height = %orig;
    return OWRootAbsent([self specifierAtIndexPath:path]) ? 0.0 : height;
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    id specifier = [self specifierAtIndexPath:path];
    OWRootRename(specifier);
    UITableViewCell *cell = %orig;
    // ячейки переиспользуются, поэтому видимость задаётся каждый раз
    cell.hidden = OWRootAbsent(specifier);
    return cell;
}
%end

%end

%ctor {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.Preferences"]) return;
    dlopen("/System/Library/PrivateFrameworks/Settings/PreferencesUI.framework/PreferencesUI", RTLD_NOW);
    dlopen("/System/Library/PrivateFrameworks/PreferencesUI.framework/PreferencesUI", RTLD_NOW);
    if (NSClassFromString(@"PSUIPrefsListController")) {
        %init(OWRoot);
    }
    // страница подгружается настройками позже, поэтому загружаем её библиотеку заранее
    if (!dlopen("/System/Library/PrivateFrameworks/Settings/DisplayAndBrightnessSettings.framework/DisplayAndBrightnessSettings", RTLD_NOW)) return;
    %init(OWDisplay);
}
