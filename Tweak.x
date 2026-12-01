// OldWallpaper15: экран «Обои» в стиле iOS 15 внутри приложения «Настройки».
#import <UIKit/UIKit.h>
#import <PhotosUI/PhotosUI.h>
#import <Photos/Photos.h>
#import <CoreText/CoreText.h>
#import <dlfcn.h>
#import <AVFoundation/AVFoundation.h>
#import "OW.h"

#define OWLog(fmt, ...) NSLog(@"[OldWallpaper15] " fmt, ##__VA_ARGS__)

static NSString *const kStillsDir = @"/var/jb/Library/OldWallpaper15/Stills";

static NSString *const kLiveDir = @"/var/jb/Library/OldWallpaper15/Live";

// Картинки, которые читает SpringBoard
static NSString *const kSharedDir = @"/var/mobile/Library/OldWallpaper15";

// ---------- Служебные функции ----------
static NSString *OWPreviewPath(NSInteger location) {
    return [kSharedDir stringByAppendingPathComponent:location == 1 ? @"Lock.jpg" : @"Home.jpg"];
}

static BOOL OWDarkNow(void) { return UIScreen.mainScreen.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark; }

// Картинка для миниатюры с учётом оформления
static UIImage *OWCurrent(NSInteger location) {
    UIImage *image = nil;
    if (OWDarkNow()) image = [UIImage imageWithContentsOfFile:[kSharedDir
        stringByAppendingPathComponent:location == 1 ? @"LockDark.jpg" : @"HomeDark.jpg"]];
    return image ?: [UIImage imageWithContentsOfFile:OWPreviewPath(location)];
}

// Обои из прошивки: главные файлы без «~» в имени
static NSArray *OWFiles(NSString *dir) {
    NSMutableArray *found = [NSMutableArray array];
    NSArray *all = [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil];
    for (NSString *n in [all sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
        if (![n containsString:@"~"] && [@[@"jpg", @"jpeg", @"png", @"heic"] containsObject:n.pathExtension.lowercaseString])
            [found addObject:[dir stringByAppendingPathComponent:n]];
    }
    return found;
}

// Соседний файл с припиской: 01.heic -> 01~dark.heic
static NSString *OWSibling(NSString *path, NSString *suffix) {
    NSString *dir = path.stringByDeletingLastPathComponent;
    NSString *prefix = [path.lastPathComponent.stringByDeletingPathExtension stringByAppendingFormat:@"~%@.", suffix];
    for (NSString *n in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil])
        if ([n hasPrefix:prefix]) return [dir stringByAppendingPathComponent:n];
    return nil;
}

static UIImageView *OWFill(NSString *path, CGRect frame) {
    UIImageView *v = [[UIImageView alloc] initWithFrame:frame];
    v.image = [UIImage imageWithContentsOfFile:path];
    v.contentMode = UIViewContentModeScaleAspectFill;
    v.clipsToBounds = YES;
    return v;
}

// Плитка: у пары слева светлый вариант, справа тёмный, в углу значок
static UIView *OWTile(NSString *path, CGRect frame) {
    UIImageView *v = OWFill(OWSibling(path, @"thumb") ?: path, frame);
    NSString *dark = OWSibling(path, @"darkthumb") ?: OWSibling(path, @"dark");
    if (!dark) return v;
    CGSize size = frame.size;
    UIImageView *night = OWFill(dark, CGRectMake(0, 0, size.width, size.height));
    CALayer *mask = [CALayer layer];
    mask.backgroundColor = UIColor.blackColor.CGColor;
    mask.frame = CGRectMake(size.width / 2, 0, size.width / 2, size.height);
    night.layer.mask = mask;
    [v addSubview:night];
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightRegular];
    UIImageView *badge = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"circle.lefthalf.filled" withConfiguration:config]];
    badge.tintColor = UIColor.whiteColor;
    badge.center = CGPointMake(size.width - 20, size.height - 19);
    [v addSubview:badge];
    return v;
}

static void OWNotify(CFStringRef name) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), name, NULL, NULL, YES);
}

static void OWAlert(UIViewController *host, NSString *title, NSString *message) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:message
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [host presentViewController:a animated:YES completion:nil];
}

// ---------- Язык, картинки и накладки ----------
static NSString *L(NSString *en, NSString *ru) {
    return [NSLocale.preferredLanguages.firstObject hasPrefix:@"ru"] ? ru : en;
}

// Собственные градиенты и «пузыри» (картинки Apple в твик не входят)
static UIImage *OWArt(NSInteger index, BOOL bubbles, CGSize size) {
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGFloat hue = fmod(0.58 + index * 0.113, 1.0);
        UIColor *top = [UIColor colorWithHue:hue saturation:0.75 brightness:bubbles ? 0.25 : 0.95 alpha:1];
        UIColor *bottom = [UIColor colorWithHue:fmod(hue + 0.18, 1.0) saturation:0.9 brightness:bubbles ? 0.08 : 0.35 alpha:1];
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        NSArray *colors = @[(__bridge id)top.CGColor, (__bridge id)bottom.CGColor];
        CGGradientRef g = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
        CGContextDrawLinearGradient(ctx.CGContext, g, CGPointZero, CGPointMake(size.width, size.height), 0);
        CGGradientRelease(g);
        CGColorSpaceRelease(space);
        if (!bubbles) return;
        for (NSInteger i = 0; i < 14; i++) {
            CGFloat d = size.width * (0.12 + (i * 37 % 23) / 70.0);
            CGFloat x = (i * 61 % 97) / 97.0 * size.width - d / 2;
            CGFloat y = (i * 43 % 89) / 89.0 * size.height - d / 2;
            [[UIColor colorWithHue:fmod(hue + (i % 4) * 0.05, 1.0) saturation:0.7 brightness:1 alpha:0.35] setFill];
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(x, y, d, d)] fill];
        }
    }];
}

static UILabel *OWLabel(NSString *text, UIFont *font, CGRect frame) {
    UILabel *l = [[UILabel alloc] initWithFrame:frame];
    l.text = text;
    l.font = font;
    l.textColor = UIColor.whiteColor;
    l.textAlignment = NSTextAlignmentCenter;
    return l;
}

// ---------- Часы как у LockScreenRestore ----------
// Размеры и шрифт взяты из LockScreenRestore (MIT License, Copyright (c) 2026 aronsz26).
static CGFloat OWClockFactor(void) {
    for (NSString *path in @[@"/var/jb/var/mobile/Library/Preferences/com.aronsz26.lockscreenrestore.plist",
                             @"/var/mobile/Library/Preferences/com.aronsz26.lockscreenrestore.plist"]) {
        NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:path];
        if (!prefs) continue;
        id value = prefs[@"clockSize"];
        if ([value isKindOfClass:NSNumber.class]) return MIN(MAX([value doubleValue], 0.7), 1.5);
        break;
    }
    return 1.0;
}

static UIFont *OWWeightFont(CGFloat size, CGFloat weight) {
    UIFont *base = [UIFont systemFontOfSize:size];
    UIFontDescriptor *d = [base.fontDescriptor fontDescriptorByAddingAttributes:@{
        (__bridge NSString *)kCTFontVariationAttribute: @{ @((uint32_t)0x77676874): @(weight) },
    }];
    return [UIFont fontWithDescriptor:d size:size];
}

static UIFont *OWClockFont(CGFloat size) {
    CFStringRef *grade = (CFStringRef *)dlsym(RTLD_DEFAULT, "kCTFontGradeTrait");
    CFStringRef *design = (CFStringRef *)dlsym(RTLD_DEFAULT, "kCTFontUIFontDesignTrait");
    CFStringRef *soft = (CFStringRef *)dlsym(RTLD_DEFAULT, "kCTFontUIFontDesignSoft");
    CTFontRef base = (grade && design && soft) ? CTFontCreateUIFontForLanguage((CTFontUIFontType)140, size, NULL) : NULL;
    if (!base) return OWWeightFont(size, 170);
    NSDictionary *attributes = @{ (__bridge NSString *)kCTFontTraitsAttribute: @{
        (__bridge NSString *)*grade: @2,
        (__bridge NSString *)*design: (__bridge NSString *)*soft,
    } };
    CTFontDescriptorRef d = CTFontDescriptorCreateWithAttributes((__bridge CFDictionaryRef)attributes);
    CTFontRef font = CTFontCreateCopyWithAttributes(base, 0.0, NULL, d);
    CFRelease(d);
    CFRelease(base);
    return (__bridge_transfer UIFont *)font;
}

// Подпись, базовая линия которой лежит на заданной высоте
static UILabel *OWBaselineLabel(NSString *text, UIFont *font, CGFloat baseline, CGFloat width) {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0, baseline - font.ascender, width, font.lineHeight)];
    l.text = text;
    l.font = font;
    l.textColor = UIColor.whiteColor;
    l.textAlignment = NSTextAlignmentCenter;
    return l;
}

static void OWAddClock(UIView *parent, CGFloat k) {
    CGSize screen = UIScreen.mainScreen.bounds.size;
    CGFloat height = MAX(screen.width, screen.height);
    BOOL faceID = height >= 812;
    CGFloat base = height <= 667 ? 70 : (height == 736 ? 86 : (height <= 844 ? 80 : 90));
    CGFloat factor = OWClockFactor();
    CGFloat size = round(base * factor);
    CGFloat minimum = faceID ? 175 : (height >= 736 ? 154 : 140);
    CGFloat timeY = MAX(minimum, (faceID ? 92 : 68) + size);

    // Рисуем в натуральную величину и уменьшаем целиком, чтобы цифры совпадали с настоящими
    UIView *page = [[UIView alloc] initWithFrame:CGRectMake(0, 0, screen.width, screen.height)];
    NSDateFormatter *f = [NSDateFormatter new];
    [f setLocalizedDateFormatFromTemplate:@"jmm"];
    f.AMSymbol = @"";
    f.PMSymbol = @"";
    NSString *time = [[f stringFromDate:NSDate.date] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    [f setLocalizedDateFormatFromTemplate:@"EEEEMMMMd"];
    CGFloat dateSize = round([[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody] scaledValueForValue:22] * 2) / 2;
    [page addSubview:OWBaselineLabel(time, OWClockFont(size), timeY, screen.width)];
    [page addSubview:OWBaselineLabel([f stringFromDate:NSDate.date], OWWeightFont(dateSize, 400),
                                     timeY + 36 * factor, screen.width)];
    page.transform = CGAffineTransformMakeScale(k, k);
    page.center = CGPointMake(screen.width * k / 2, screen.height * k / 2);
    [parent addSubview:page];
}

// Часы экрана блокировки или значки экрана «Домой» поверх картинки
static UIView *OWOverlay(BOOL lock, CGSize size) {
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, size.width, size.height)];
    v.userInteractionEnabled = NO;
    if (lock) {
        OWAddClock(v, size.width / UIScreen.mainScreen.bounds.size.width);
        return v;
    }
    return OWHomeOverlay(size);
}

// ---------- Настоящие «пузыри» Apple ----------
// Способ запуска взят из LockScreenRestore (MIT License, Copyright (c) 2026 aronsz26),
// https://github.com/Sini921/LockScreenRestore — текст лицензии см. в LICENSE-LockScreenRestore.
@interface NSObject (OWBokeh)
+ (NSArray *)presetWallpaperOptions;
@end

static NSString *owBokehStatus = nil;

static NSBundle *OWProcBundle(void) {
    static NSBundle *bundle;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/PrivateFrameworks/PaperBoardUI.framework/PaperBoardUI", RTLD_NOW);
        bundle = [NSBundle bundleWithPath:@"/System/Library/ProceduralWallpaper/ProceduralWallpapers.bundle"];
        [bundle load];
    });
    return bundle;
}

static NSArray *OWBokehPresets(void) {
    NSBundle *bundle = OWProcBundle();
    Class bokeh = [bundle classNamed:@"Bokeh"];
    NSMutableArray *result = [NSMutableArray array];
    @try {
        if ([bokeh respondsToSelector:@selector(presetWallpaperOptions)]) {
            for (id preset in [(id)bokeh presetWallpaperOptions]) {
                if ([preset isKindOfClass:NSDictionary.class] &&
                    [((NSDictionary *)preset)[@"bokehVariant"] isKindOfClass:NSString.class]) [result addObject:preset];
            }
        }
    } @catch (NSException *e) {
        OWLog(@"presets failed: %@", e);
    }
    owBokehStatus = [NSString stringWithFormat:@"bundle=%d class=%d presets=%lu view=%d", bundle != nil, bokeh != nil,
                     (unsigned long)result.count, NSClassFromString(@"PBUIBokehWallpaperView") != nil];
    if (!result.count && bundle) {
        for (NSString *v in @[@"newblue", @"newgreen", @"newyellow", @"neworange", @"newred", @"newpurple", @"newmixedcolors"])
            [result addObject:@{@"bokehVariant": v}];
    }
    return result;
}

static UIImage *OWBokehThumb(NSDictionary *preset) {
    NSString *name = preset[@"thumbnailImageName"] ?: preset[@"kSBUIMagicWallpaperThumbnailNameKey"];
    if (![name isKindOfClass:NSString.class]) return nil;
    return [UIImage imageNamed:name inBundle:OWProcBundle() compatibleWithTraitCollection:nil];
}

// плитка «Dynamic»: iOS 13.4.1 берёт для неё первые динамические обои своего списка
// (разноцветные пузыри на тёмном фоне); картинка вынута из прошивки при сборке
static UIImage *OWDynamicTile(void) {
    return [UIImage imageWithContentsOfFile:@"/var/jb/Library/OldWallpaper15/Dynamic/tile.png"]
        ?: OWBokehThumb(OWBokehPresets().firstObject);
}

// ---------- Предпросмотр: перемещение, масштаб, «Установить» ----------
// ---------- Плашка «Установка обоев…», как SBSUIProgressHUD из iOS 13.4.1 ----------
@interface NSObject (OWBackdrop)
- (instancetype)initWithPrivateStyle:(long long)style;
- (void)_setContinuousCornerRadius:(CGFloat)radius;
@end

static UIView *OWShowSettingHUD(UIView *host) {
    UIView *hud = [UIView new];
    BOOL dark = host.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    UIView *backdrop = nil;
    Class cls = NSClassFromString(@"_UIBackdropView");
    if ([cls instancesRespondToSelector:@selector(initWithPrivateStyle:)])
        backdrop = [(id)[cls alloc] initWithPrivateStyle:dark ? 2030 : 2020];
    if (!backdrop)
        backdrop = [[UIVisualEffectView alloc]
            initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    if ([backdrop respondsToSelector:@selector(_setContinuousCornerRadius:)]) [(id)backdrop _setContinuousCornerRadius:7];
    else backdrop.layer.cornerRadius = 7;
    backdrop.clipsToBounds = YES;
    UILabel *label = [UILabel new];
    label.backgroundColor = UIColor.clearColor;
    label.textColor = UIColor.secondaryLabelColor;
    label.font = [UIFont boldSystemFontOfSize:16];
    label.numberOfLines = 0;
    label.text = L(@"Setting Wallpaper…", @"Установка обоев…");
    UIActivityIndicatorView *spinner =
        [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    for (UIView *view in @[hud, backdrop, label, spinner]) view.translatesAutoresizingMaskIntoConstraints = NO;
    [hud addSubview:backdrop];
    [hud addSubview:label];
    [hud addSubview:spinner];
    [host addSubview:hud];
    [spinner startAnimating];
    [NSLayoutConstraint activateConstraints:@[
        [backdrop.trailingAnchor constraintEqualToAnchor:hud.trailingAnchor],
        [backdrop.leadingAnchor constraintEqualToAnchor:hud.leadingAnchor],
        [backdrop.topAnchor constraintEqualToAnchor:hud.topAnchor],
        [backdrop.bottomAnchor constraintEqualToAnchor:hud.bottomAnchor],
        [spinner.leadingAnchor constraintEqualToAnchor:hud.leadingAnchor constant:15],
        [spinner.centerYAnchor constraintEqualToAnchor:hud.centerYAnchor],
        [label.leadingAnchor constraintEqualToAnchor:spinner.trailingAnchor constant:5],
        [label.trailingAnchor constraintEqualToAnchor:hud.trailingAnchor constant:-15],
        [label.centerYAnchor constraintEqualToAnchor:hud.centerYAnchor],
        [label.topAnchor constraintEqualToAnchor:hud.topAnchor constant:15],
        [label.bottomAnchor constraintEqualToAnchor:hud.bottomAnchor constant:-15],
        [hud.centerXAnchor constraintEqualToAnchor:host.centerXAnchor],
        [hud.centerYAnchor constraintEqualToAnchor:host.centerYAnchor],
        [hud.leadingAnchor constraintGreaterThanOrEqualToSystemSpacingAfterAnchor:host.leadingAnchor multiplier:1],
        [host.trailingAnchor constraintGreaterThanOrEqualToSystemSpacingAfterAnchor:hud.trailingAnchor multiplier:1],
    ]];
    return hud;
}

@interface OWPreviewController : UIViewController <UIScrollViewDelegate>
@property (nonatomic, strong) UIImage *image;
@property (nonatomic, strong) UIScrollView *scroll;
@property (nonatomic, strong) UIImageView *imageView;
@property (nonatomic, strong) id applier;   // удерживаем объект Apple до завершения
@property (nonatomic, strong) UIButton *setButton;
@property (nonatomic, copy) NSDictionary *bokeh;      // цвета варианта Dynamic
@property (nonatomic, strong) UIView *liveView;       // анимированный вид Apple
@property (nonatomic, strong) UIImage *darkImage;     // тёмный вариант пары
@property (nonatomic, copy) NSString *videoPath;      // ролик Live-обоев
@property (nonatomic, strong) OWMovieView *movie;
@property (nonatomic, strong) UIView *stage;          // слой с картинкой: на нём перспектива
@property (nonatomic, assign) BOOL perspective;
@property (nonatomic, assign) BOOL fixed;             // обои из прошивки: сдвигать и увеличивать нельзя
@property (nonatomic, assign) BOOL natural;           // картинка с запасом: показывать в её родном размере
@property (nonatomic, strong) UIView *zoomer;         // приближение своего фото в режиме перспективы
@property (nonatomic, assign) NSInteger location;     // 0: новые обои, 1 или 2: просмотр установленных
@property (nonatomic, strong) UIButton *cancelButton;
@property (nonatomic, strong) UIButton *modeButton;   // круглая кнопка перспективы
@property (nonatomic, strong) UIButton *liveButton;   // у Live-обоев левее неё: включить и отключить Live
@property (nonatomic, strong) UILabel *stateLabel;    // «Live Photo: On», «Perspective Zoom: Off» над кнопками
@property (nonatomic, assign) BOOL still;             // Live-обои выключены: ставится снимок
@property (nonatomic, strong) NSArray<UILabel *> *hints;
@property (nonatomic, assign) NSInteger hintTurn;
@property (nonatomic, assign) BOOL hinted;
@property (nonatomic, strong) UIView *settingHUD;    // плашка на время установки
@end

@implementation OWPreviewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;

    self.scroll = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    self.scroll.delegate = self;
    self.scroll.maximumZoomScale = 4.0;
    self.scroll.showsVerticalScrollIndicator = NO;
    self.scroll.showsHorizontalScrollIndicator = NO;
    self.scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    self.scroll.userInteractionEnabled = !self.fixed;
    self.stage = [[UIView alloc] initWithFrame:self.view.bounds];
    // Объёмный поворот перспективы должен оставаться внутри плоского слоя, позади часов и кнопок:
    // иначе повёрнутая картинка «прорезает» всё, что лежит над ней
    UIView *flat = [[UIView alloc] initWithFrame:self.view.bounds];
    flat.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    flat.clipsToBounds = YES;
    flat.layer.zPosition = -1000;
    [self.view addSubview:flat];
    [flat addSubview:self.stage];
    self.zoomer = [[UIView alloc] initWithFrame:self.view.bounds];
    [self.stage addSubview:self.zoomer];
    [self.zoomer addSubview:self.scroll];
    self.scroll.clipsToBounds = NO;   // запас картинки за краями экрана нужен для перспективы

    self.imageView = [[UIImageView alloc] initWithImage:(self.darkImage && OWDarkNow()) ? self.darkImage : self.image];
    [self.scroll addSubview:self.imageView];

    if (self.bokeh) {
        self.liveView = [[OWBubblesView alloc] initWithFrame:UIScreen.mainScreen.bounds spec:self.bokeh];
        ((OWBubblesView *)self.liveView).home = self.location == 2;
        if (self.liveView) {
            self.scroll.hidden = YES;
            [self.view addSubview:self.liveView];
        }
    }

    if (self.videoPath) {
        self.scroll.userInteractionEnabled = NO;
        self.movie = [[OWMovieView alloc] initWithFrame:self.view.bounds path:self.videoPath];
        // внутри слоя перспективы: выключенные Live-обои двигаются как обычный снимок
        [self.zoomer addSubview:self.movie];
        [self.view addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(play:)]];
    }

    CGSize full = UIScreen.mainScreen.bounds.size;
    // предпросмотр экрана «Домой» показывает только обои, без значков
    if (self.location != 2) [self.view addSubview:OWOverlay(YES, full)];
    [self addButtons];
    if (self.perspective) OWSetPerspective(self.stage, YES, self.location == 2);
}

// Кнопки как в iOS 13.4.1 (SBSUIWallpaperPreviewView): овальные, на размытии, шрифт Subheadline bold
- (UIButton *)pillWithAction:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.clipsToBounds = YES;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleRegular]];
    blur.userInteractionEnabled = NO;
    blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [b insertSubview:blur atIndex:0];
    b.titleLabel.font = [UIFont fontWithDescriptor:[[UIFontDescriptor preferredFontDescriptorWithTextStyle:UIFontTextStyleSubheadline]
        fontDescriptorWithSymbolicTraits:UIFontDescriptorTraitBold] size:0];
    [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    b.tintColor = UIColor.whiteColor;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:b];
    return b;
}

- (void)addButtons {
    self.cancelButton = [self pillWithAction:@selector(cancel)];
    [self.cancelButton setTitle:L(@"Cancel", @"Отменить") forState:UIControlStateNormal];
    self.setButton = [self pillWithAction:@selector(chooseLocation)];
    [self.setButton setTitle:L(@"Set", @"Установить") forState:UIControlStateNormal];
    // посередине: перспектива, у Live — ещё и включение движения; у Dynamic кнопок нет
    if (self.bokeh) return;
    if (self.videoPath) self.liveButton = [self pillWithAction:@selector(toggleLive)];
    self.modeButton = [self pillWithAction:@selector(togglePerspective)];
    [self updateModeButtons];
}

// Подсказки как в iOS 13.4.1: название режима — в 10 pt над кнопками, а инструкция Live —
// по центру экрана (вторая строка в середине, первая над ней). Держатся 4 секунды.
- (UILabel *)hintLabel:(UIFont *)font {
    UILabel *l = OWLabel(@"", font, CGRectZero);
    l.alpha = 0;
    l.adjustsFontSizeToFitWidth = YES;
    l.layer.shadowOpacity = 0.35;
    l.layer.shadowRadius = 4;
    l.layer.shadowOffset = CGSizeZero;
    [self.view addSubview:l];
    return l;
}

- (void)showState:(NSString *)state instructions:(BOOL)instructions {
    if (!self.hints) {
        CGFloat size = round([[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody] scaledValueForValue:22] * 2) / 2;
        UIFont *font = [UIFont systemFontOfSize:size];
        self.hints = @[[self hintLabel:font], [self hintLabel:font]];
        self.hints[0].text = L(@"Press on the screen to see", @"Нажмите на экран, чтобы");
        self.hints[1].text = L(@"this wallpaper animate.", @"увидеть анимацию этих обоев.");
        self.stateLabel = [self hintLabel:self.setButton.titleLabel.font];
    }
    self.stateLabel.text = state;
    [self layoutHints];
    NSInteger turn = ++self.hintTurn;
    for (UILabel *l in [self.hints arrayByAddingObject:self.stateLabel]) { [l.layer removeAllAnimations]; l.alpha = 0; }
    [UIView animateWithDuration:0.25 animations:^{
        for (UILabel *l in self.hints) l.alpha = instructions ? 1 : 0;
        self.stateLabel.alpha = 1;
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.hintTurn == turn) [self hideHint];
    });
}

- (void)hideHint {
    self.hintTurn++;
    [UIView animateWithDuration:0.25 animations:^{
        for (UILabel *l in self.hints) l.alpha = 0;
        self.stateLabel.alpha = 0;
    }];
}

- (void)layoutHints {
    if (!self.hints) return;
    CGSize box = self.view.bounds.size;
    CGFloat height = ceil(self.hints[1].font.lineHeight);
    CGFloat y = round((box.height - height) / 2);
    self.hints[0].frame = CGRectMake(15, y - height, box.width - 30, height);
    self.hints[1].frame = CGRectMake(15, y, box.width - 30, height);
    CGRect button = self.setButton.frame;
    self.stateLabel.frame = CGRectMake(15, button.origin.y - button.size.height - 10, box.width - 30, button.size.height);
}

- (NSString *)liveState {
    return self.still ? L(@"Live Photo: Off", @"Live Photo: выкл.") : L(@"Live Photo: On", @"Live Photo: вкл.");
}

- (NSString *)perspectiveState {
    return self.perspective ? L(@"Perspective Zoom: On", @"Перспектива: вкл.") : L(@"Perspective Zoom: Off", @"Перспектива: выкл.");
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.hinted || self.bokeh) return;
    self.hinted = YES;
    if (self.videoPath && !self.still) [self showState:[self liveState] instructions:YES];
    else if (self.perspective) [self showState:[self perspectiveState] instructions:NO];
}

- (void)showMode:(UIButton *)button symbol:(NSString *)name on:(BOOL)on {
    if (!on) name = [name stringByAppendingString:@".slash"];
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration
        configurationWithFont:[UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline]];
    UIImage *symbol = [UIImage systemImageNamed:name withConfiguration:config];
    [button setImage:[symbol imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
    [button bringSubviewToFront:button.imageView];
}

- (void)updateModeButtons {
    if (self.liveButton) [self showMode:self.liveButton symbol:@"livephoto" on:!self.still];
    [self showMode:self.modeButton symbol:@"rectangle.and.arrow.up.right.and.arrow.down.left" on:self.perspective];
}

- (void)applyPerspective {
    [UIView animateWithDuration:0.35 animations:^{
        OWSetPerspective(self.stage, self.perspective, self.location == 2);
        [self refreshZoom];
    }];
}

// Live и перспектива в iOS 13 вместе не работают: включение одного выключает другое
- (void)toggleLive {
    self.still = !self.still;
    if (self.still) [self.movie rewind];
    else if (self.perspective) { self.perspective = NO; [self applyPerspective]; }
    [self updateModeButtons];
    [self showState:[self liveState] instructions:!self.still];
}

- (void)togglePerspective {
    self.perspective = !self.perspective;
    if (self.perspective && self.videoPath && !self.still) {
        self.still = YES;
        [self.movie rewind];
    }
    [self updateModeButtons];
    [self showState:[self perspectiveState] instructions:NO];
    [self applyPerspective];
}

// Высота — 1.8 кегля, но не меньше 34; ширина — длинная подпись плюс высота;
// по бокам 35 pt, снизу не ниже безопасной области и не ближе 35 pt к краю
- (void)layoutButtons {
    CGSize box = self.view.bounds.size;
    CGFloat height = MAX(self.setButton.titleLabel.font.pointSize * 1.8, 34);
    CGFloat width = MAX(self.cancelButton.titleLabel.intrinsicContentSize.width,
                        self.setButton.titleLabel.intrinsicContentSize.width) + height;
    CGFloat bottom = MIN(CGRectGetMaxY(self.view.safeAreaLayoutGuide.layoutFrame), box.height - 35);
    CGFloat y = bottom - height;
    self.cancelButton.frame = CGRectMake(35, y, width, height);
    self.setButton.frame = CGRectMake(box.width - 35 - width, y, width, height);
    if (self.liveButton) {
        // две круглые кнопки — с равными промежутками между «Cancel» и «Set»
        CGFloat gap = (self.setButton.frame.origin.x - CGRectGetMaxX(self.cancelButton.frame) - 2 * height) / 3;
        self.liveButton.frame = CGRectMake(CGRectGetMaxX(self.cancelButton.frame) + gap, y, height, height);
        self.modeButton.frame = CGRectMake(CGRectGetMaxX(self.liveButton.frame) + gap, y, height, height);
    } else {
        self.modeButton.frame = CGRectMake((box.width - height) / 2, y, height, height);
    }
    for (UIButton *b in @[self.cancelButton, self.setButton]) b.layer.cornerRadius = height / 2;
    self.liveButton.layer.cornerRadius = height / 2;
    self.modeButton.layer.cornerRadius = height / 2;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutButtons];
    [self layoutHints];
    self.liveView.frame = self.view.bounds;
    self.movie.frame = self.view.bounds;
    CGSize box = self.view.bounds.size;
    self.stage.bounds = self.view.bounds;
    self.stage.center = CGPointMake(box.width / 2, box.height / 2);
    self.zoomer.bounds = self.view.bounds;
    self.zoomer.center = self.stage.center;
    if (CGSizeEqualToSize(self.scroll.frame.size, box) && self.scroll.contentSize.width > 0) return;
    CGSize img = self.image.size;
    if (img.width <= 0 || img.height <= 0) return;
    self.scroll.frame = self.view.bounds;
    self.scroll.zoomScale = 1.0;
    CGFloat k = MAX(box.width / img.width, box.height / img.height);
    // обои из прошивки всегда в родном размере, как в iOS 13: одинаково в Still и Perspective
    if ((self.fixed || self.natural) && !self.videoPath) k = MAX(k, self.image.scale / UIScreen.mainScreen.scale);
    CGSize fill = CGSizeMake(img.width * k, img.height * k);
    self.imageView.frame = CGRectMake(0, 0, fill.width, fill.height);
    self.scroll.contentSize = fill;
    self.scroll.contentOffset = CGPointMake((fill.width - box.width) / 2, (fill.height - box.height) / 2);
    [self refreshZoom];
}

// Как в iOS: своё фото приближается, только если за краями экрана не хватает запаса 26×64 точки
- (CGFloat)coverZoom {
    CGSize box = self.view.bounds.size;
    // у Live-обоев картинка ровно по экрану: запас даёт только приближение
    if (self.videoPath) return MAX((box.width / 2 + 26) / (box.width / 2), (box.height / 2 + 64) / (box.height / 2));
    if (self.fixed) return 1;
    CGRect shown = self.imageView.frame;
    CGFloat left = MIN(MAX(self.scroll.contentOffset.x, 0), MAX(shown.size.width - box.width, 0));
    CGFloat top = MIN(MAX(self.scroll.contentOffset.y, 0), MAX(shown.size.height - box.height, 0));
    CGFloat x = MIN(box.width / 2 + left, shown.size.width - left - box.width / 2);
    CGFloat y = MIN(box.height / 2 + top, shown.size.height - top - box.height / 2);
    if (x <= 1 || y <= 1) return 1;
    return MAX(1, MAX((box.width / 2 + 26) / x, (box.height / 2 + 64) / y));
}

- (void)refreshZoom {
    BOOL on = self.perspective && !NSProcessInfo.processInfo.lowPowerModeEnabled;
    CGFloat zoom = on ? [self coverZoom] : 1;
    self.zoomer.transform = CGAffineTransformMakeScale(zoom, zoom);
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView { [self refreshZoom]; }
- (void)scrollViewDidZoom:(UIScrollView *)scrollView { [self refreshZoom]; }


- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView { return self.imageView; }
- (BOOL)prefersStatusBarHidden { return YES; }
- (void)cancel { [self dismissViewControllerAnimated:YES completion:nil]; }

// Live-обои оживают при удержании пальца
- (void)play:(UILongPressGestureRecognizer *)press {
    if (self.still) return;
    if (press.state == UIGestureRecognizerStateBegan) { [self hideHint]; [self.movie start]; }
    else if (press.state != UIGestureRecognizerStateChanged) [self.movie rewind];
}

- (UIImage *)croppedImage:(UIImage *)source {
    CGSize size = self.view.bounds.size;
    CGPoint off = self.scroll.contentOffset;
    CGSize shown = self.imageView.frame.size;
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat];
    f.scale = UIScreen.mainScreen.scale;
    f.opaque = YES;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:size format:f];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [source drawInRect:CGRectMake(-off.x, -off.y, shown.width, shown.height)];
    }];
}

- (void)chooseLocation {
    UIAlertController *s = [UIAlertController alertControllerWithTitle:nil message:nil
                                                        preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *titles = @[L(@"Set Lock Screen", @"Экран блокировки"), L(@"Set Home Screen", @"Экран «Домой»"), L(@"Set Both", @"Оба экрана")];
    for (NSInteger i = 0; i < 3; i++) {
        [s addAction:[UIAlertAction actionWithTitle:titles[i] style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) { [self apply:i + 1]; }]];
    }
    [s addAction:[UIAlertAction actionWithTitle:L(@"Cancel", @"Отменить") style:UIAlertActionStyleCancel handler:nil]];
    s.popoverPresentationController.sourceView = self.setButton;
    [self presentViewController:s animated:YES completion:nil];
}

// Картинка с запасом по краям, которую двигает перспектива. Обои из прошивки — целиком в родном размере.
- (UIImage *)canvasImage:(UIImage *)source {
    CGSize box = self.view.bounds.size;
    CGPoint off = self.scroll.contentOffset;
    CGSize shown = self.imageView.frame.size;
    CGSize canvas = self.fixed ? shown : CGSizeMake(box.width + 52, box.height + 128);
    CGFloat zoom = [self coverZoom];
    CGRect rect = self.fixed ? CGRectMake(0, 0, shown.width, shown.height)
        : CGRectMake(canvas.width / 2 - zoom * (off.x + box.width / 2), canvas.height / 2 - zoom * (off.y + box.height / 2),
                     zoom * shown.width, zoom * shown.height);
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat];
    f.scale = UIScreen.mainScreen.scale;
    f.opaque = YES;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:canvas format:f];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) { [source drawInRect:rect]; }];
}

// 1 = блокировка, 2 = «Домой», 3 = оба. Картинку на экран выводит часть твика в SpringBoard.
- (void)apply:(NSInteger)locations {
    if (self.settingHUD) return;
    self.settingHUD = OWShowSettingHUD(self.view);
    self.view.userInteractionEnabled = NO;
    // сохранение начинается, когда плашка уже на экране
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self store:locations];
    });
}

- (void)hideSettingHUD {
    [self.settingHUD removeFromSuperview];
    self.settingHUD = nil;
    self.view.userInteractionEnabled = YES;
}

- (void)store:(NSInteger)locations {
    NSData *jpg = UIImageJPEGRepresentation([self croppedImage:self.image], 0.95);
    NSData *night = self.darkImage ? UIImageJPEGRepresentation([self croppedImage:self.darkImage], 0.95) : nil;
    // большая картинка нужна перспективе, а для обоев из прошивки — и повторному предпросмотру
    BOOL roomy = !self.bokeh && !self.videoPath && (self.fixed || self.perspective);
    NSData *big = roomy ? UIImageJPEGRepresentation([self canvasImage:self.image], 0.95) : nil;
    NSData *bigNight = roomy && self.darkImage ? UIImageJPEGRepresentation([self canvasImage:self.darkImage], 0.95) : nil;
    NSError *error = nil;
    BOOL ok = jpg && [NSFileManager.defaultManager createDirectoryAtPath:kSharedDir withIntermediateDirectories:YES
                                                              attributes:nil error:&error];
    if (ok && (locations & 1)) ok = [jpg writeToFile:OWPreviewPath(1) options:NSDataWritingAtomic error:&error];
    if (ok && (locations & 2)) ok = [jpg writeToFile:OWPreviewPath(2) options:NSDataWritingAtomic error:&error];
    if (!ok) {
        [self hideSettingHUD];
        OWAlert(self, L(@"Error", @"Ошибка"), error.localizedDescription ?: @"Не удалось сохранить картинку.");
        return;
    }
    for (NSInteger loc = 1; loc <= 2; loc++) {
        if (!(locations & loc)) continue;
        NSString *dark = [kSharedDir stringByAppendingPathComponent:loc == 1 ? @"LockDark.jpg" : @"HomeDark.jpg"];
        if (night) [night writeToFile:dark atomically:YES];
        else [NSFileManager.defaultManager removeItemAtPath:dark error:nil];
        NSArray *extra = @[@[loc == 1 ? @"Lock.full.jpg" : @"Home.full.jpg", big ?: (id)NSNull.null],
                           @[loc == 1 ? @"LockDark.full.jpg" : @"HomeDark.full.jpg", bigNight ?: (id)NSNull.null],
                           @[loc == 1 ? @"Lock.fixed" : @"Home.fixed", self.fixed ? NSData.data : (id)NSNull.null]];
        for (NSArray *pair in extra) {
            NSString *path = [kSharedDir stringByAppendingPathComponent:pair[0]];
            if ([pair[1] isKindOfClass:NSData.class]) [(NSData *)pair[1] writeToFile:path atomically:YES];
            else [NSFileManager.defaultManager removeItemAtPath:path error:nil];
        }
        NSString *video = [kSharedDir stringByAppendingPathComponent:loc == 1 ? @"Lock.live" : @"Home.live"];
        if (self.videoPath && !self.still) [self.videoPath writeToFile:video atomically:YES encoding:NSUTF8StringEncoding error:nil];
        else [NSFileManager.defaultManager removeItemAtPath:video error:nil];
        // ролик запоминается и при выключенном Live: в предпросмотре его можно включить снова
        NSString *source = [kSharedDir stringByAppendingPathComponent:loc == 1 ? @"Lock.livesource" : @"Home.livesource"];
        if (self.videoPath) [self.videoPath writeToFile:source atomically:YES encoding:NSUTF8StringEncoding error:nil];
        else [NSFileManager.defaultManager removeItemAtPath:source error:nil];
        NSString *mark = [kSharedDir stringByAppendingPathComponent:loc == 1 ? @"Lock.bokeh" : @"Home.bokeh"];
        if (self.bokeh) [self.bokeh writeToFile:mark atomically:YES];
        else [NSFileManager.defaultManager removeItemAtPath:mark error:nil];
        NSString *tilt = [kSharedDir stringByAppendingPathComponent:loc == 1 ? @"Lock.perspective" : @"Home.perspective"];
        if (self.perspective) [NSData.data writeToFile:tilt atomically:YES];
        else [NSFileManager.defaultManager removeItemAtPath:tilt error:nil];
    }
    OWNotify(CFSTR("com.local.oldwallpaper15/wallpaper"));
    // обои, открытые из миниатюры и установленные повторно, просто закрываются обратно
    if (self.location) {
        [self dismissViewControllerAnimated:YES completion:nil];
        return;
    }
    // новые обои: экран темнеет и открывается домашний — это делает SpringBoard,
    // а окно предпросмотра убирается, когда экран уже чёрный
    OWNotify(CFSTR("com.local.oldwallpaper15/gohome"));
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self dismissViewControllerAnimated:NO completion:nil];
    });
}
@end

// ---------- Разметка WallpaperSettings из iOS 13.4.1 ----------
static CGFloat OWGap(void) { return UIScreen.mainScreen.scale > 2 ? 9.0 : 8.5; }

// Миниатюры «Dynamic / Stills / Live»: поля по 15 pt, три в ряд с шагом 8, пропорции экрана
static CGSize OWCanonicalSize(CGFloat width) {
    CGSize screen = UIScreen.mainScreen.bounds.size;
    CGFloat w = (width - 30 - 2 * 8) / 3;
    CGFloat h = w * MAX(screen.width, screen.height) / MIN(screen.width, screen.height);
    return CGSizeMake(floor(w), floor(h));
}

// Ячейка сетки обоев: чуть выше миниатюры, потому что промежуток здесь 8.5
static CGSize OWGridSize(CGFloat width) {
    CGFloat scale = UIScreen.mainScreen.scale;
    CGSize base = OWCanonicalSize(width);
    CGFloat w = (width - 30 - 2 * OWGap()) / 3;
    return CGSizeMake(floor(w * scale) / scale, floor(base.height * w / base.width * scale) / scale);
}

static void OWBorder(UIView *view) {
    view.layer.borderWidth = 1.0 / UIScreen.mainScreen.scale;
    view.layer.borderColor = UIColor.tertiaryLabelColor.CGColor;
}

static void OWPresentPreview(UIViewController *host, UIImage *image) {
    if (!image) {
        OWAlert(host, L(@"Error", @"Ошибка"), L(@"Could not open the image.", @"Не удалось открыть изображение."));
        return;
    }
    if (host.presentedViewController) return;
    OWPreviewController *p = [OWPreviewController new];
    p.image = image;
    p.modalPresentationStyle = UIModalPresentationFullScreen;
    [host presentViewController:p animated:YES completion:nil];
}

// ---------- Сетка: Dynamic / Stills / Live ----------
@interface OWGridController : UICollectionViewController
@property (nonatomic, assign) NSInteger kind;
@property (nonatomic, strong) NSArray *items;
@end

@implementation OWGridController

- (instancetype)initWithKind:(NSInteger)kind {
    UICollectionViewFlowLayout *layout = [UICollectionViewFlowLayout new];
    layout.itemSize = OWGridSize(UIScreen.mainScreen.bounds.size.width);
    layout.minimumInteritemSpacing = OWGap();
    layout.minimumLineSpacing = OWGap();
    layout.sectionInset = UIEdgeInsetsMake(15, 15, 15, 15);
    if ((self = [super initWithCollectionViewLayout:layout])) _kind = kind;
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    OWBarStyle(self);
    self.title = @[L(@"Dynamic", @"Динамические"), L(@"Stills", @"Снимки"), @"Live"][self.kind];
    self.collectionView.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.collectionView.alwaysBounceVertical = YES;
    [self.collectionView registerClass:UICollectionViewCell.class forCellWithReuseIdentifier:@"ow"];
    NSMutableArray *found = [NSMutableArray array];
    if (self.kind != 0) [found addObjectsFromArray:OWFiles(self.kind == 1 ? kStillsDir : kLiveDir)];
    if (self.kind == 0) [found addObjectsFromArray:OWBokehPresets()];
    if (self.kind != 2 && !found.count)
        for (NSInteger i = 0; i < 9; i++) [found addObject:@(i)];
    self.items = found;
    if (!found.count) {
        UILabel *empty = [UILabel new];
        empty.text = L(@"No Live wallpapers", @"Нет Live-обоев");
        empty.textColor = UIColor.secondaryLabelColor;
        empty.textAlignment = NSTextAlignmentCenter;
        self.collectionView.backgroundView = empty;
    }
}

- (UIImage *)imageForItem:(id)item size:(CGSize)size {
    if ([item isKindOfClass:NSString.class]) return [UIImage imageWithContentsOfFile:item];
    if ([item isKindOfClass:NSDictionary.class])
        return OWBokehThumb(item) ?: OWArt([self.items indexOfObject:item], YES, size);
    return OWArt([item integerValue], self.kind == 0, size);
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.kind == 0 && ![self.items.firstObject isKindOfClass:NSDictionary.class] && !self.presentedViewController)
        OWAlert(self, @"Пузыри Apple недоступны", owBokehStatus);
}

- (NSInteger)collectionView:(UICollectionView *)c numberOfItemsInSection:(NSInteger)s { return self.items.count; }

- (UICollectionViewCell *)collectionView:(UICollectionView *)c cellForItemAtIndexPath:(NSIndexPath *)ip {
    UICollectionViewCell *cell = [c dequeueReusableCellWithReuseIdentifier:@"ow" forIndexPath:ip];
    id item = self.items[ip.item];
    UIView *v;
    if ([item isKindOfClass:NSString.class]) {
        v = OWTile(item, cell.bounds);
    } else {
        v = [[UIImageView alloc] initWithImage:[self imageForItem:item size:cell.bounds.size]];
        v.contentMode = UIViewContentModeScaleAspectFill;
        v.clipsToBounds = YES;
    }
    OWBorder(v);
    cell.backgroundView = v;
    return cell;
}

- (void)collectionView:(UICollectionView *)c didSelectItemAtIndexPath:(NSIndexPath *)ip {
    UIImage *image = [self imageForItem:self.items[ip.item] size:UIScreen.mainScreen.bounds.size];
    if (!image) return;
    OWPreviewController *p = [OWPreviewController new];
    p.image = image;
    id item = self.items[ip.item];
    if ([item isKindOfClass:NSDictionary.class]) p.bokeh = OWBubbleSpec(image, item[@"bokehVariant"]);
    if ([item isKindOfClass:NSString.class]) {
        p.fixed = YES;
        NSString *dark = OWSibling(item, @"dark");
        if (dark) p.darkImage = [UIImage imageWithContentsOfFile:dark];
        if (self.kind == 2) p.videoPath = [[(NSString *)item stringByDeletingPathExtension] stringByAppendingPathExtension:@"m4v"];
    }
    p.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:p animated:YES completion:nil];
}
@end

// ---------- Фотоальбом: сетка снимков ----------
// Стопка альбома как в iOS 13: обложка и над ней края ещё двух снимков (отступы по 2 pt)
static UIImage *OWStack(NSArray *shots, CGSize size) {
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGRect layers[3] = {
            CGRectMake(0, 4, size.width, size.height - 4),
            CGRectMake(2, 2, size.width - 4, 1.5),
            CGRectMake(4, 0, size.width - 8, 1.5),
        };
        for (NSInteger i = 2; i >= 0; i--) {
            CGRect box = layers[i];
            [(i == 2 ? UIColor.systemGray4Color : UIColor.systemGray3Color) setFill];
            UIRectFill(box);
            UIImage *image = (NSUInteger)i < shots.count ? shots[i] : nil;
            if (![image isKindOfClass:UIImage.class]) continue;
            CGSize own = image.size;
            if (own.width <= 0 || own.height <= 0) continue;
            CGContextSaveGState(ctx.CGContext);
            CGContextClipToRect(ctx.CGContext, box);
            // у задних слоёв виден верхний край снимка, обложка — середина
            CGFloat side = box.size.width;
            CGFloat k = MAX(side / own.width, side / own.height);
            CGSize d = CGSizeMake(own.width * k, own.height * k);
            [image drawInRect:CGRectMake(CGRectGetMidX(box) - d.width / 2,
                box.origin.y + (side - d.height) / 2, d.width, d.height)];
            CGContextRestoreGState(ctx.CGContext);
        }
    }];
}

@interface OWAlbumController : UICollectionViewController
@property (nonatomic, strong) PHFetchResult<PHAsset *> *assets;
@property (nonatomic, assign) BOOL scrolled;
@end

@implementation OWAlbumController

- (instancetype)initWithAssets:(PHFetchResult<PHAsset *> *)assets {
    UICollectionViewFlowLayout *layout = [UICollectionViewFlowLayout new];
    CGFloat w = floor((UIScreen.mainScreen.bounds.size.width - 3) / 4);
    layout.itemSize = CGSizeMake(w, w);
    layout.minimumInteritemSpacing = 1;
    layout.minimumLineSpacing = 1;
    if ((self = [super initWithCollectionViewLayout:layout])) _assets = assets;
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    OWBarStyle(self);
    self.collectionView.backgroundColor = UIColor.systemBackgroundColor;
    self.collectionView.alwaysBounceVertical = YES;
    [self.collectionView registerClass:UICollectionViewCell.class forCellWithReuseIdentifier:@"owa"];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.scrolled || !self.assets.count || self.collectionView.bounds.size.height <= 0) return;
    self.scrolled = YES;
    [self.collectionView layoutIfNeeded];
    [self.collectionView scrollToItemAtIndexPath:[NSIndexPath indexPathForItem:self.assets.count - 1 inSection:0]
                                atScrollPosition:UICollectionViewScrollPositionBottom animated:NO];
}

- (NSInteger)collectionView:(UICollectionView *)c numberOfItemsInSection:(NSInteger)s { return self.assets.count; }

- (UICollectionViewCell *)collectionView:(UICollectionView *)c cellForItemAtIndexPath:(NSIndexPath *)ip {
    UICollectionViewCell *cell = [c dequeueReusableCellWithReuseIdentifier:@"owa" forIndexPath:ip];
    UIImageView *v = [UIImageView new];
    v.contentMode = UIViewContentModeScaleAspectFill;
    v.clipsToBounds = YES;
    v.backgroundColor = UIColor.secondarySystemFillColor;
    cell.backgroundView = v;
    CGFloat side = cell.bounds.size.width * UIScreen.mainScreen.scale;
    [PHImageManager.defaultManager requestImageForAsset:self.assets[ip.item] targetSize:CGSizeMake(side, side)
        contentMode:PHImageContentModeAspectFill options:nil
        resultHandler:^(UIImage *image, NSDictionary *info) { if (image) v.image = image; }];
    return cell;
}

- (void)collectionView:(UICollectionView *)c didSelectItemAtIndexPath:(NSIndexPath *)ip {
    PHImageRequestOptions *options = [PHImageRequestOptions new];
    options.networkAccessAllowed = YES;
    options.deliveryMode = PHImageRequestOptionsDeliveryModeHighQualityFormat;
    CGSize screen = UIScreen.mainScreen.bounds.size;
    CGFloat k = UIScreen.mainScreen.scale * 1.5;
    __weak OWAlbumController *weakSelf = self;
    [PHImageManager.defaultManager requestImageForAsset:self.assets[ip.item]
        targetSize:CGSizeMake(screen.width * k, screen.height * k) contentMode:PHImageContentModeAspectFill options:options
        resultHandler:^(UIImage *image, NSDictionary *info) {
            dispatch_async(dispatch_get_main_queue(), ^{
                OWAlbumController *me = weakSelf;
                if (me.view.window) OWPresentPreview(me, image);
            });
        }];
}
@end

// ---------- «Выбрать новые обои» ----------
// строка альбома: положения сняты со скриншота iOS 13. Свои подписи: iOS 17 раскладывает
// стандартные заново и сдвигала их с заданных мест
@interface OWAlbumCell : UITableViewCell
@property (nonatomic, strong) UIImageView *coverView;
@property (nonatomic, strong) UILabel *albumLabel;
@property (nonatomic, strong) UILabel *countLabel;
@end

@implementation OWAlbumCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if (!(self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier])) return nil;
    _coverView = [UIImageView new];
    _albumLabel = [UILabel new];
    _countLabel = [UILabel new];
    // в прошивке iOS 13.4.1 обе подписи — Subheadline, 15 pt
    _albumLabel.font = _countLabel.font = [UIFont systemFontOfSize:15];
    _albumLabel.textColor = UIColor.labelColor;
    _countLabel.textColor = UIColor.secondaryLabelColor;
    for (UIView *view in @[_coverView, _albumLabel, _countLabel]) [self.contentView addSubview:view];
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat middle = self.contentView.bounds.size.height / 2;
    CGFloat width = self.contentView.bounds.size.width - 109;
    _coverView.frame = CGRectMake(15, middle - 37, 70, 74);
    // базовые линии: на 2,5 pt выше середины и на 18 pt ниже неё
    _albumLabel.frame = CGRectMake(101, middle - 16.5, width, 18);
    _countLabel.frame = CGRectMake(101, middle + 4, width, 18);
}
@end

@interface OWChooserController : UITableViewController <PHPickerViewControllerDelegate>
@property (nonatomic, strong) NSArray<NSDictionary *> *albums;
@end

@implementation OWChooserController

- (instancetype)init { return [super initWithStyle:UITableViewStyleGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = L(@"Choose", @"Выбор");
    OWBarStyle(self);
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.sectionHeaderTopPadding = 0;
    // без пустой полосы над «Dynamic / Stills / Live»
    self.tableView.tableHeaderView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, CGFLOAT_MIN)];
    self.tableView.backgroundColor = UIColor.systemGroupedBackgroundColor;
    PHAuthorizationStatus status = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelReadWrite];
    if (status == PHAuthorizationStatusAuthorized || status == PHAuthorizationStatusLimited) {
        [self loadAlbums];
    } else if (status == PHAuthorizationStatusNotDetermined &&
               [NSBundle.mainBundle objectForInfoDictionaryKey:@"NSPhotoLibraryUsageDescription"]) {
        // без этой строки в Info.plist запрос доступа завершил бы «Настройки» аварийно
        __weak OWChooserController *weakSelf = self;
        [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelReadWrite handler:^(PHAuthorizationStatus result) {
            if (result != PHAuthorizationStatusAuthorized && result != PHAuthorizationStatusLimited) return;
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf loadAlbums]; });
        }];
    }
}

- (void)addCollections:(PHFetchResult<PHAssetCollection *> *)collections keepEmpty:(BOOL)keep to:(NSMutableArray *)list {
    PHFetchOptions *options = [PHFetchOptions new];
    options.predicate = [NSPredicate predicateWithFormat:@"mediaType == %d", (int)PHAssetMediaTypeImage];
    for (PHAssetCollection *collection in collections) {
        PHFetchResult *assets = [PHAsset fetchAssetsInAssetCollection:collection options:options];
        if (!assets.count && !keep) continue;
        [list addObject:@{@"title": collection.localizedTitle ?: @"", @"assets": assets}];
    }
}

- (void)loadAlbums {
    NSMutableArray *list = [NSMutableArray array];
    [self addCollections:[PHAssetCollection fetchAssetCollectionsWithType:PHAssetCollectionTypeSmartAlbum
        subtype:PHAssetCollectionSubtypeSmartAlbumUserLibrary options:nil] keepEmpty:YES to:list];
    [self addCollections:[PHAssetCollection fetchAssetCollectionsWithType:PHAssetCollectionTypeSmartAlbum
        subtype:PHAssetCollectionSubtypeSmartAlbumFavorites options:nil] keepEmpty:NO to:list];
    [self addCollections:[PHAssetCollection fetchAssetCollectionsWithType:PHAssetCollectionTypeAlbum
        subtype:PHAssetCollectionSubtypeAny options:nil] keepEmpty:NO to:list];
    self.albums = list;
    [self.tableView reloadData];
}

// одна секция: между категориями и альбомами в iOS 13 нет промежутка
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return 1 + MAX((NSInteger)self.albums.count, 1);
}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)ip {
    // категории: 15 pt сверху, подпись и отступ до первого альбома; строка альбома — 90 pt
    return ip.row == 0 ? OWCanonicalSize(UIScreen.mainScreen.bounds.size.width).height + 54.5 : 90;
}
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s { return CGFLOAT_MIN; }
- (CGFloat)tableView:(UITableView *)t heightForFooterInSection:(NSInteger)s {
    return self.albums.count ? CGFLOAT_MIN : UITableViewAutomaticDimension;
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (self.albums.count) return nil;
    return [NSString stringWithFormat:@"Список альбомов недоступен (статус доступа: %ld).",
            (long)[PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelReadWrite]];
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    Class kind = ip.row ? OWAlbumCell.class : UITableViewCell.class;
    UITableViewCell *c = [(UITableViewCell *)[kind alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.backgroundColor = UIColor.systemGroupedBackgroundColor;
    if (ip.row > 0) {
        OWAlbumCell *row = (OWAlbumCell *)c;
        row.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        CGSize box = CGSizeMake(70, 74);   // обложка 70×70 и края стопки
        row.coverView.image = OWStack(nil, box);
        if (!self.albums.count) {
            row.albumLabel.text = L(@"All Photos", @"Все фото");
            return c;
        }
        NSDictionary *album = self.albums[ip.row - 1];
        PHFetchResult<PHAsset *> *assets = album[@"assets"];
        row.albumLabel.text = album[@"title"];
        row.countLabel.text = [NSString stringWithFormat:@"%lu", (unsigned long)assets.count];
        // три последних снимка: обложка и два слоя под ней
        NSMutableArray *shots = [NSMutableArray arrayWithObjects:NSNull.null, NSNull.null, NSNull.null, nil];
        __weak OWAlbumCell *weakCell = row;
        for (NSUInteger i = 0; i < MIN((NSUInteger)3, assets.count); i++) {
            [PHImageManager.defaultManager requestImageForAsset:assets[assets.count - 1 - i]
                targetSize:CGSizeMake(210, 210) contentMode:PHImageContentModeAspectFill options:nil
                resultHandler:^(UIImage *image, NSDictionary *info) {
                    if (!image) return;
                    shots[i] = image;
                    weakCell.coverView.image = OWStack(shots, box);
                }];
        }
        return c;
    }
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    NSArray *names = @[L(@"Dynamic", @"Динамические"), L(@"Stills", @"Снимки"), @"Live"];
    CGSize size = OWCanonicalSize(UIScreen.mainScreen.bounds.size.width);
    for (NSInteger i = 0; i < 3; i++) {
        CGFloat x = 15 + i * (size.width + OWGap());
        UIImage *tile = i == 0 ? OWDynamicTile() : nil;
        UIImageView *v = [[UIImageView alloc] initWithFrame:CGRectMake(x, 15, size.width, size.height)];
        NSString *first = i ? OWFiles(i == 1 ? kStillsDir : kLiveDir).firstObject : nil;
        if (first) tile = [UIImage imageWithContentsOfFile:OWSibling(first, @"thumb") ?: first];
        v.image = tile ?: OWArt(i == 0 ? 2 : i * 3, i == 0, size);
        v.contentMode = UIViewContentModeScaleAspectFill;
        v.clipsToBounds = YES;
        OWBorder(v);
        [c.contentView addSubview:v];
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = v.frame;
        b.tag = i;
        b.accessibilityLabel = names[i];
        [b addTarget:self action:@selector(openKind:) forControlEvents:UIControlEventTouchUpInside];
        [c.contentView addSubview:b];
        // как в iOS 13.4.1: 15 pt, под миниатюрой с системным отступом 8 pt
        UILabel *l = OWLabel(names[i], [UIFont systemFontOfSize:15], CGRectMake(x, size.height + 23, size.width, 18));
        l.textColor = UIColor.labelColor;
        l.textAlignment = NSTextAlignmentLeft;   // по левому краю миниатюры
        l.adjustsFontSizeToFitWidth = YES;
        [c.contentView addSubview:l];
    }
    return c;
}

- (void)openKind:(UIButton *)sender {
    [self.navigationController pushViewController:[[OWGridController alloc] initWithKind:sender.tag] animated:YES];
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.row == 0) return;
    if (self.albums.count) {
        NSDictionary *album = self.albums[ip.row - 1];
        OWAlbumController *grid = [[OWAlbumController alloc] initWithAssets:album[@"assets"]];
        grid.title = album[@"title"];
        [self.navigationController pushViewController:grid animated:YES];
        return;
    }
    PHPickerConfiguration *cfg = [PHPickerConfiguration new];
    cfg.filter = [PHPickerFilter imagesFilter];
    cfg.selectionLimit = 1;
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:cfg];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    NSItemProvider *item = results.firstObject.itemProvider;
    [picker dismissViewControllerAnimated:YES completion:^{
        if (![item canLoadObjectOfClass:UIImage.class]) return;
        [item loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> obj, NSError *err) {
            dispatch_async(dispatch_get_main_queue(), ^{ OWPresentPreview(self, (UIImage *)obj); });
        }];
    }];
}
@end

// ---------- Главный экран «Обои» (вид iOS 13) ----------
@interface OWRootController : UITableViewController
@end

@implementation OWRootController

- (instancetype)init { return [super initWithStyle:UITableViewStyleGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.sectionHeaderTopPadding = 0;
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    OWBarStyle(self.parentViewController ?: self);
    [self.tableView reloadData];
    // SpringBoard обновляет значки для миниатюры «Домой»
    OWNotify(CFSTR("com.local.oldwallpaper15/icons"));
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self.tableView reloadData];
    });
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 3; }
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)ip { return ip.row == 1 ? 292 : 44; }
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s { return 35; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return L(@"Wallpaper", @"Обои"); }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return L(@"When Dark Appearance is on, iPhone will dim your wallpaper depending on your ambient light.\n\nDynamic wallpaper and perspective zoom are disabled when Low Power Mode is on.",
             @"В тёмном оформлении iPhone будет затемнять обои в зависимости от освещения.\n\nДинамические обои и увеличение перспективы отключены в режиме энергосбережения.");
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (ip.row == 0) {
        c.textLabel.text = L(@"Choose a New Wallpaper", @"Выбрать новые обои");
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        c.separatorInset = UIEdgeInsetsMake(0, 16, 0, 0);
        return c;
    }
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    if (ip.row == 2) {
        c.textLabel.text = L(@"Dark Appearance Dims Wallpaper", @"Затемнять обои в тёмном режиме");
        c.textLabel.adjustsFontSizeToFitWidth = YES;
        UISwitch *toggle = [UISwitch new];
        toggle.on = [NSFileManager.defaultManager fileExistsAtPath:[kSharedDir stringByAppendingPathComponent:@"Dim"]];
        [toggle addTarget:self action:@selector(dimChanged:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = toggle;
        return c;
    }
    // полоска под миниатюрами начинается там же, где и над ними
    c.separatorInset = UIEdgeInsetsMake(0, 16, 0, 0);
    CGSize screen = UIScreen.mainScreen.bounds.size;
    CGSize size = CGSizeMake(floor(260 * screen.width / screen.height), 260);
    CGFloat x = floor((screen.width - size.width * 2 - 20) / 2);
    for (NSInteger loc = 1; loc <= 2; loc++) {
        UIImageView *v = [[UIImageView alloc] initWithFrame:CGRectMake(x + (loc - 1) * (size.width + 20), 16, size.width, size.height)];
        v.image = OWCurrent(loc);
        v.contentMode = UIViewContentModeScaleAspectFill;
        v.clipsToBounds = YES;
        v.backgroundColor = UIColor.systemGray3Color;
        v.userInteractionEnabled = YES;
        v.tag = loc;
        [v addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openCurrent:)]];
        // Служебное меню спрятано под долгим нажатием, чтобы экран выглядел как оригинал
        [v addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(tools:)]];
        // Dynamic: миниатюра живая, как на iOS 12–13
        NSString *marker = [kSharedDir stringByAppendingPathComponent:loc == 1 ? @"Lock.bokeh" : @"Home.bokeh"];
        NSDictionary *spec = [NSDictionary dictionaryWithContentsOfFile:marker];
        if (spec) {
            OWBubblesView *bubbles = [[OWBubblesView alloc] initWithFrame:UIScreen.mainScreen.bounds spec:spec];
            bubbles.settled = YES;
            bubbles.home = loc == 2;
            CGFloat k = size.width / screen.width;
            bubbles.transform = CGAffineTransformMakeScale(k, k);
            bubbles.center = CGPointMake(size.width / 2, size.height / 2);
            [v addSubview:bubbles];
        }
        if (OWDarkNow() && [NSFileManager.defaultManager fileExistsAtPath:[kSharedDir stringByAppendingPathComponent:@"Dim"]]) {
            UIView *dim = [[UIView alloc] initWithFrame:v.bounds];
            dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
            [v addSubview:dim];
        }
        [v addSubview:OWOverlay(loc == 1, size)];
        [v addSubview:OWStatusOverlay(size, loc == 2)];
        [c.contentView addSubview:v];
    }
    return c;
}

// Нажатие на миниатюру: предпросмотр установленных обоев этого экрана
- (void)openCurrent:(UITapGestureRecognizer *)tap {
    if (self.presentedViewController) return;
    NSInteger loc = tap.view.tag;
    UIImage *image = [UIImage imageWithContentsOfFile:OWPreviewPath(loc)];
    if (!image) {
        [self.navigationController pushViewController:[OWChooserController new] animated:YES];
        return;
    }
    NSString *base = [kSharedDir stringByAppendingPathComponent:loc == 1 ? @"Lock" : @"Home"];
    OWPreviewController *p = [OWPreviewController new];
    p.location = loc;
    p.image = image;
    p.darkImage = [UIImage imageWithContentsOfFile:[base stringByAppendingString:@"Dark.jpg"]];
    p.bokeh = [NSDictionary dictionaryWithContentsOfFile:[base stringByAppendingPathExtension:@"bokeh"]];
    p.videoPath = [NSString stringWithContentsOfFile:[base stringByAppendingPathExtension:@"live"]
                                            encoding:NSUTF8StringEncoding error:nil];
    p.perspective = [NSFileManager.defaultManager fileExistsAtPath:[base stringByAppendingPathExtension:@"perspective"]];
    if (!p.videoPath) {
        NSString *source = [NSString stringWithContentsOfFile:[base stringByAppendingPathExtension:@"livesource"]
                                                     encoding:NSUTF8StringEncoding error:nil];
        if (source && [NSFileManager.defaultManager fileExistsAtPath:source]) {
            p.videoPath = source;
            p.still = YES;
        }
    }
    UIImage *full = [UIImage imageWithContentsOfFile:[base stringByAppendingString:@".full.jpg"]];
    if (full) {
        p.image = full;
        p.darkImage = [UIImage imageWithContentsOfFile:[base stringByAppendingString:@"Dark.full.jpg"]];
        p.natural = YES;
        p.fixed = [NSFileManager.defaultManager fileExistsAtPath:[base stringByAppendingPathExtension:@"fixed"]];
    }
    p.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    [self.tableView reloadData];
}

- (void)dimChanged:(UISwitch *)toggle {
    NSString *path = [kSharedDir stringByAppendingPathComponent:@"Dim"];
    [NSFileManager.defaultManager createDirectoryAtPath:kSharedDir withIntermediateDirectories:YES attributes:nil error:nil];
    if (toggle.on) [NSData.data writeToFile:path atomically:YES];
    else [NSFileManager.defaultManager removeItemAtPath:path error:nil];
    OWNotify(CFSTR("com.local.oldwallpaper15/wallpaper"));
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self.tableView reloadData];
    });
}

- (void)tools:(UILongPressGestureRecognizer *)press {
    if (press.state != UIGestureRecognizerStateBegan || self.presentedViewController) return;
    UIAlertController *s = [UIAlertController alertControllerWithTitle:@"OldWallpaper13" message:nil
                                                        preferredStyle:UIAlertControllerStyleActionSheet];
    [s addAction:[UIAlertAction actionWithTitle:L(@"Use System Wallpaper", @"Вернуть системные обои")
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self reset]; }]];
    [s addAction:[UIAlertAction actionWithTitle:L(@"Copy Diagnostic Report", @"Скопировать отчёт")
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self copyReport]; }]];
    [s addAction:[UIAlertAction actionWithTitle:L(@"Cancel", @"Отменить") style:UIAlertActionStyleCancel handler:nil]];
    s.popoverPresentationController.sourceView = press.view;
    [self presentViewController:s animated:YES completion:nil];
}

- (void)reset {
    for (NSString *name in @[@"Lock.jpg", @"Home.jpg", @"LockDark.jpg", @"HomeDark.jpg", @"Lock.bokeh", @"Home.bokeh", @"Lock.live", @"Home.live", @"Lock.perspective", @"Home.perspective",
                             @"Lock.livesource", @"Home.livesource", @"Lock.full.jpg", @"Home.full.jpg", @"LockDark.full.jpg", @"HomeDark.full.jpg", @"Lock.fixed", @"Home.fixed"])
        [NSFileManager.defaultManager removeItemAtPath:[kSharedDir stringByAppendingPathComponent:name] error:nil];
    OWNotify(CFSTR("com.local.oldwallpaper15/wallpaper"));
    [self.tableView reloadData];
}

- (void)copyReport {
    NSString *path = [kSharedDir stringByAppendingPathComponent:@"status.txt"];
    [NSFileManager.defaultManager createDirectoryAtPath:kSharedDir withIntermediateDirectories:YES attributes:nil error:nil];
    [NSFileManager.defaultManager removeItemAtPath:path error:nil];
    OWNotify(CFSTR("com.local.oldwallpaper15/report"));
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSString *report = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
        if (report) UIPasteboard.generalPasteboard.string = [NSString stringWithFormat:@"%@\n%@\n%@", OWIconSummary(), owBokehStatus, report];
        OWAlert(self, report ? L(@"Report Copied", @"Отчёт скопирован") : L(@"No Report", @"Нет отчёта"),
                report ? L(@"Paste it into the chat.", @"Вставьте его в чат.")
                       : L(@"SpringBoard did not answer. Respring and try again.", @"SpringBoard не ответил. Сделайте респринг и повторите."));
    });
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.row == 0) [self.navigationController pushViewController:[OWChooserController new] animated:YES];
}
@end
