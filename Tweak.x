// OldWallpaper15: экран «Обои» в стиле iOS 15 внутри приложения «Настройки».
#import <UIKit/UIKit.h>
#import <PhotosUI/PhotosUI.h>
#import <dlfcn.h>

#define OWLog(fmt, ...) NSLog(@"[OldWallpaper15] " fmt, ##__VA_ARGS__)

static NSString *const kStillsDir = @"/var/jb/Library/OldWallpaper15/Stills";

// ---------- Приватные интерфейсы (проверяются во время работы) ----------
@interface SBSUIWallpaperPreviewViewController : UIViewController
- (instancetype)initWithImage:(UIImage *)image video:(id)video variant:(NSInteger)variant
                      options:(id)options disableSegmentedControl:(BOOL)a
                enableButtons:(BOOL)b disableContents:(BOOL)c;
- (void)setWallpaperForLocations:(NSInteger)locations completionHandler:(void (^)(void))completion;
@end

// ---------- Служебные функции ----------
static NSString *OWPreviewPath(NSInteger location) {
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    NSString *name = location == 1 ? @"ow15-lock.jpg" : @"ow15-home.jpg";
    return [caches stringByAppendingPathComponent:name];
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

// Часы экрана блокировки или значки экрана «Домой» поверх картинки
static UIView *OWOverlay(BOOL lock, CGSize size) {
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, size.width, size.height)];
    v.userInteractionEnabled = NO;
    CGFloat k = size.width / 375.0;
    if (lock) {
        NSDateFormatter *f = [NSDateFormatter new];
        f.timeStyle = NSDateFormatterShortStyle;
        NSString *time = [[f stringFromDate:NSDate.date] componentsSeparatedByCharactersInSet:NSCharacterSet.letterCharacterSet].firstObject;
        f.timeStyle = NSDateFormatterNoStyle;
        [f setLocalizedDateFormatFromTemplate:@"EEEEdMMMM"];
        [v addSubview:OWLabel(time, [UIFont systemFontOfSize:82 * k weight:UIFontWeightThin], CGRectMake(0, 38 * k, size.width, 96 * k))];
        [v addSubview:OWLabel([f stringFromDate:NSDate.date], [UIFont systemFontOfSize:22 * k], CGRectMake(0, 132 * k, size.width, 28 * k))];
        return v;
    }
    for (NSInteger i = 0; i < 24; i++) {
        UIView *icon = [[UIView alloc] initWithFrame:CGRectMake((27 + (i % 4) * 87) * k, (28 + (i / 4) * 88) * k, 60 * k, 60 * k)];
        icon.backgroundColor = [UIColor colorWithWhite:1 alpha:0.45];
        icon.layer.cornerRadius = 13 * k;
        [v addSubview:icon];
    }
    UIView *dock = [[UIView alloc] initWithFrame:CGRectMake(0, size.height - 96 * k, size.width, 96 * k)];
    dock.backgroundColor = [UIColor colorWithWhite:1 alpha:0.25];
    [v addSubview:dock];
    for (NSInteger i = 0; i < 4; i++) {
        UIView *icon = [[UIView alloc] initWithFrame:CGRectMake((27 + i * 87) * k, 18 * k, 60 * k, 60 * k)];
        icon.backgroundColor = [UIColor colorWithWhite:1 alpha:0.6];
        icon.layer.cornerRadius = 13 * k;
        [dock addSubview:icon];
    }
    return v;
}

// ---------- Настоящие «пузыри» Apple ----------
// Способ запуска взят из LockScreenRestore (MIT License, Copyright (c) 2026 aronsz26),
// https://github.com/Sini921/LockScreenRestore — текст лицензии см. в LICENSE-LockScreenRestore.
@interface PBUIWallpaperConfiguration : NSObject
- (instancetype)initWithVariant:(long long)variant type:(long long)type;
- (void)setProceduralWallpaperInfo:(NSDictionary *)info;
@end
@interface PBUIBokehWallpaperView : UIView
- (instancetype)initWithFrame:(CGRect)frame configuration:(id)configuration variant:(long long)variant
                   cacheGroup:(id)group delegate:(id)delegate options:(unsigned long long)options;
- (void)setAnimationEnabled:(BOOL)enabled;
- (void)setWallpaperAnimationEnabled:(BOOL)enabled;
@end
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

static UIView *OWMakeBokeh(NSString *variant, CGRect frame) {
    NSBundle *bundle = OWProcBundle();
    Class configClass = NSClassFromString(@"PBUIWallpaperConfiguration");
    Class viewClass = NSClassFromString(@"PBUIBokehWallpaperView");
    BOOL a = [configClass instancesRespondToSelector:@selector(initWithVariant:type:)];
    BOOL b = [configClass instancesRespondToSelector:@selector(setProceduralWallpaperInfo:)];
    BOOL c = [viewClass instancesRespondToSelector:@selector(initWithFrame:configuration:variant:cacheGroup:delegate:options:)];
    if (!bundle || !a || !b || !c) {
        owBokehStatus = [NSString stringWithFormat:@"bundle=%d config=%d info=%d view=%d", bundle != nil, a, b, c];
        return nil;
    }
    @try {
        PBUIWallpaperConfiguration *config = [(PBUIWallpaperConfiguration *)[configClass alloc] initWithVariant:0 type:2];
        [config setProceduralWallpaperInfo:@{
            @"kSBUIMagicWallpaperIdentifierKey": @"Bokeh",
            @"kSBUIMagicWallpaperPresetOptionsKey": @{@"bokehVariant": variant},
        }];
        PBUIBokehWallpaperView *view = [(PBUIBokehWallpaperView *)[viewClass alloc] initWithFrame:frame
            configuration:config variant:0 cacheGroup:@"OldWallpaper15" delegate:nil options:0];
        if ([view respondsToSelector:@selector(setAnimationEnabled:)]) [view setAnimationEnabled:YES];
        else if ([view respondsToSelector:@selector(setWallpaperAnimationEnabled:)]) [view setWallpaperAnimationEnabled:YES];
        if (!view) owBokehStatus = @"view=nil";
        return view;
    } @catch (NSException *e) {
        owBokehStatus = e.description;
        return nil;
    }
}

// ---------- Предпросмотр: перемещение, масштаб, «Установить» ----------
@interface OWPreviewController : UIViewController <UIScrollViewDelegate>
@property (nonatomic, strong) UIImage *image;
@property (nonatomic, strong) UIScrollView *scroll;
@property (nonatomic, strong) UIImageView *imageView;
@property (nonatomic, strong) id applier;   // удерживаем объект Apple до завершения
@property (nonatomic, strong) UIButton *setButton;
@property (nonatomic, copy) NSString *bokeh;          // имя варианта Dynamic
@property (nonatomic, strong) UIView *liveView;       // анимированный вид Apple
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
    [self.view addSubview:self.scroll];

    self.imageView = [[UIImageView alloc] initWithImage:self.image];
    [self.scroll addSubview:self.imageView];

    if (self.bokeh) {
        self.liveView = OWMakeBokeh(self.bokeh, UIScreen.mainScreen.bounds);
        if (self.liveView) {
            self.scroll.hidden = YES;
            [self.view addSubview:self.liveView];
        }
    }

    [self.view addSubview:OWOverlay(YES, UIScreen.mainScreen.bounds.size)];

    UIVisualEffectView *bar = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:bar];
    UIButton *cancel = [self buttonWithTitle:L(@"Cancel", @"Отменить") action:@selector(cancel)];
    self.setButton = [self buttonWithTitle:L(@"Set", @"Установить") action:@selector(chooseLocation)];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[cancel, self.setButton]];
    row.distribution = UIStackViewDistributionFillEqually;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [bar.contentView addSubview:row];
    UIView *line = [UIView new];
    line.backgroundColor = [UIColor colorWithWhite:1 alpha:0.25];
    line.translatesAutoresizingMaskIntoConstraints = NO;
    [bar.contentView addSubview:line];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [bar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [bar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [bar.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [bar.topAnchor constraintEqualToAnchor:g.bottomAnchor constant:-56],
        [row.leadingAnchor constraintEqualToAnchor:bar.contentView.leadingAnchor],
        [row.trailingAnchor constraintEqualToAnchor:bar.contentView.trailingAnchor],
        [row.topAnchor constraintEqualToAnchor:bar.contentView.topAnchor],
        [row.heightAnchor constraintEqualToConstant:56],
        [line.centerXAnchor constraintEqualToAnchor:bar.contentView.centerXAnchor],
        [line.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [line.widthAnchor constraintEqualToConstant:0.5],
        [line.heightAnchor constraintEqualToConstant:36],
    ]];
}

- (UIButton *)buttonWithTitle:(NSString *)title action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:18];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.liveView.frame = self.view.bounds;
    CGSize box = self.view.bounds.size;
    if (CGSizeEqualToSize(self.scroll.frame.size, box) && self.scroll.contentSize.width > 0) return;
    CGSize img = self.image.size;
    if (img.width <= 0 || img.height <= 0) return;
    self.scroll.frame = self.view.bounds;
    self.scroll.zoomScale = 1.0;
    CGFloat k = MAX(box.width / img.width, box.height / img.height);
    CGSize fill = CGSizeMake(img.width * k, img.height * k);
    self.imageView.frame = CGRectMake(0, 0, fill.width, fill.height);
    self.scroll.contentSize = fill;
    self.scroll.contentOffset = CGPointMake((fill.width - box.width) / 2, (fill.height - box.height) / 2);
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.bokeh && !self.liveView && !self.presentedViewController)
        OWAlert(self, @"Пузыри Apple не запустились", owBokehStatus);
}

- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView { return self.imageView; }
- (BOOL)prefersStatusBarHidden { return YES; }
- (void)cancel { [self dismissViewControllerAnimated:YES completion:nil]; }

- (UIImage *)croppedImage {
    CGSize size = self.view.bounds.size;
    CGPoint off = self.scroll.contentOffset;
    CGSize shown = self.imageView.frame.size;
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat];
    f.scale = UIScreen.mainScreen.scale;
    f.opaque = YES;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:size format:f];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        if (self.liveView) {
            [self.liveView drawViewHierarchyInRect:self.liveView.bounds afterScreenUpdates:NO];
            return;
        }
        [self.image drawInRect:CGRectMake(-off.x, -off.y, shown.width, shown.height)];
    }];
}

- (void)chooseLocation {
    NSString *note = self.liveView ? @"Анимацию пока установить нельзя: будет установлен неподвижный кадр." : nil;
    UIAlertController *s = [UIAlertController alertControllerWithTitle:nil message:note
                                                        preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *titles = @[L(@"Set Lock Screen", @"Экран блокировки"), L(@"Set Home Screen", @"Экран «Домой»"), L(@"Set Both", @"Оба экрана")];
    for (NSInteger i = 0; i < 3; i++) {
        [s addAction:[UIAlertAction actionWithTitle:titles[i] style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) { [self apply:i + 1]; }]];
    }
    [s addAction:[UIAlertAction actionWithTitle:L(@"Apple Preview (test)", @"Предпросмотр Apple (тест)")
                                          style:UIAlertActionStyleDefault
                                        handler:^(UIAlertAction *a) { [self showApplePreview]; }]];
    [s addAction:[UIAlertAction actionWithTitle:L(@"Cancel", @"Отменить") style:UIAlertActionStyleCancel handler:nil]];
    s.popoverPresentationController.sourceView = self.setButton;
    [self presentViewController:s animated:YES completion:nil];
}

// Системное окно Apple; открывается листом, чтобы его можно было смахнуть вниз
- (void)showApplePreview {
    dlopen("/System/Library/PrivateFrameworks/SpringBoardUIServices.framework/SpringBoardUIServices", RTLD_NOW);
    Class cls = NSClassFromString(@"SBSUIWallpaperPreviewViewController");
    SEL initSel = @selector(initWithImage:video:variant:options:disableSegmentedControl:enableButtons:disableContents:);
    if (![cls instancesRespondToSelector:initSel]) {
        OWAlert(self, @"Ошибка", @"Системного предпросмотра нет.");
        return;
    }
    @try {
        SBSUIWallpaperPreviewViewController *p =
            [(SBSUIWallpaperPreviewViewController *)[cls alloc] initWithImage:[self croppedImage] video:nil variant:0 options:nil
                disableSegmentedControl:NO enableButtons:YES disableContents:NO];
        p.modalPresentationStyle = UIModalPresentationPageSheet;
        [self presentViewController:p animated:YES completion:nil];
    } @catch (NSException *e) {
        OWAlert(self, @"Ошибка", e.reason ?: e.name);
    }
}

// 1 = блокировка, 2 = «Домой», 3 = оба
- (void)apply:(NSInteger)locations {
    dlopen("/System/Library/PrivateFrameworks/SpringBoardUIServices.framework/SpringBoardUIServices", RTLD_NOW);
    Class cls = NSClassFromString(@"SBSUIWallpaperPreviewViewController");
    SEL initSel = @selector(initWithImage:video:variant:options:disableSegmentedControl:enableButtons:disableContents:);
    SEL setSel = @selector(setWallpaperForLocations:completionHandler:);
    BOOL hasInit = [cls instancesRespondToSelector:initSel];
    BOOL hasSet = [cls instancesRespondToSelector:setSel];
    OWLog(@"class=%@ init=%d set=%d", cls, hasInit, hasSet);
    if (!cls || !hasInit || !hasSet) {
        OWAlert(self, L(@"Not Supported", @"Не поддерживается"),
                [NSString stringWithFormat:@"Нет нужного API.\nclass=%d init=%d set=%d", cls != nil, hasInit, hasSet]);
        return;
    }

    UIImage *result = [self croppedImage];
    __block BOOL finished = NO;
    self.setButton.enabled = NO;
    @try {
        SBSUIWallpaperPreviewViewController *p =
            [(SBSUIWallpaperPreviewViewController *)[cls alloc] initWithImage:result video:nil variant:0 options:nil
                disableSegmentedControl:NO enableButtons:NO disableContents:NO];
        self.applier = p;
        [p loadViewIfNeeded];
        [p setWallpaperForLocations:locations completionHandler:^{
            dispatch_async(dispatch_get_main_queue(), ^{
                finished = YES;
                NSData *jpg = UIImageJPEGRepresentation(result, 0.85);
                if (locations & 1) [jpg writeToFile:OWPreviewPath(1) atomically:YES];
                if (locations & 2) [jpg writeToFile:OWPreviewPath(2) atomically:YES];
                [self dismissViewControllerAnimated:YES completion:nil];
            });
        }];
    } @catch (NSException *e) {
        finished = YES;
        self.setButton.enabled = YES;
        OWLog(@"apply failed: %@", e);
        OWAlert(self, @"Ошибка", e.reason ?: e.name);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (finished || !self.view.window) return;
        self.setButton.enabled = YES;
        OWAlert(self, L(@"No Response", @"Нет ответа"), @"Система не подтвердила установку обоев за 8 секунд.");
    });
}
@end

// ---------- Сетка: Dynamic / Stills / Live ----------
@interface OWGridController : UICollectionViewController
@property (nonatomic, assign) NSInteger kind;
@property (nonatomic, strong) NSArray *items;
@end

@implementation OWGridController

- (instancetype)initWithKind:(NSInteger)kind {
    UICollectionViewFlowLayout *layout = [UICollectionViewFlowLayout new];
    CGSize screen = UIScreen.mainScreen.bounds.size;
    CGFloat w = floor((screen.width - 32) / 3);
    layout.itemSize = CGSizeMake(w, floor(w * screen.height / screen.width));
    layout.minimumInteritemSpacing = 8;
    layout.minimumLineSpacing = 8;
    layout.sectionInset = UIEdgeInsetsMake(8, 8, 8, 8);
    if ((self = [super initWithCollectionViewLayout:layout])) _kind = kind;
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @[L(@"Dynamic", @"Динамические"), L(@"Stills", @"Снимки"), @"Live"][self.kind];
    self.collectionView.backgroundColor = UIColor.systemBackgroundColor;
    [self.collectionView registerClass:UICollectionViewCell.class forCellWithReuseIdentifier:@"ow"];
    NSMutableArray *found = [NSMutableArray array];
    if (self.kind == 1) {
        NSArray *all = [NSFileManager.defaultManager contentsOfDirectoryAtPath:kStillsDir error:nil];
        for (NSString *n in [all sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
            if ([@[@"jpg", @"jpeg", @"png", @"heic"] containsObject:n.pathExtension.lowercaseString])
                [found addObject:[kStillsDir stringByAppendingPathComponent:n]];
        }
    }
    if (self.kind == 0) [found addObjectsFromArray:OWBokehPresets()];
    if (self.kind == 1 || (self.kind == 0 && !found.count))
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
    UIImageView *v = [[UIImageView alloc] initWithImage:[self imageForItem:self.items[ip.item] size:cell.bounds.size]];
    v.contentMode = UIViewContentModeScaleAspectFill;
    v.clipsToBounds = YES;
    cell.backgroundView = v;
    return cell;
}

- (void)collectionView:(UICollectionView *)c didSelectItemAtIndexPath:(NSIndexPath *)ip {
    UIImage *image = [self imageForItem:self.items[ip.item] size:UIScreen.mainScreen.bounds.size];
    if (!image) return;
    OWPreviewController *p = [OWPreviewController new];
    p.image = image;
    id item = self.items[ip.item];
    if ([item isKindOfClass:NSDictionary.class]) p.bokeh = ((NSDictionary *)item)[@"bokehVariant"];
    p.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:p animated:YES completion:nil];
}
@end

// ---------- «Выбрать новые обои» ----------
@interface OWChooserController : UITableViewController <PHPickerViewControllerDelegate>
@end

@implementation OWChooserController

- (instancetype)init { return [super initWithStyle:UITableViewStyleGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = L(@"Choose", @"Выбор"); }

- (CGFloat)tileWidth { return floor((UIScreen.mainScreen.bounds.size.width - 64) / 3); }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 1; }
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)ip {
    return ip.section == 0 ? floor([self tileWidth] * 667 / 375) + 56 : 76;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (ip.section == 1) {
        c.textLabel.text = L(@"All Photos", @"Все фото");
        c.imageView.image = OWArt(5, NO, CGSizeMake(60, 60));   // квадратная миниатюра альбома
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    NSArray *names = @[L(@"Dynamic", @"Динамические"), L(@"Stills", @"Снимки"), @"Live"];
    CGFloat w = [self tileWidth], h = floor(w * 667 / 375);
    for (NSInteger i = 0; i < 3; i++) {
        CGFloat x = 16 + i * (w + 16);
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(x, 16, w, h);
        b.tag = i;
        UIImage *tile = i == 0 ? OWBokehThumb(OWBokehPresets().firstObject) : nil;
        [b setBackgroundImage:tile ?: OWArt(i == 0 ? 2 : i * 3, i == 0, CGSizeMake(w, h)) forState:UIControlStateNormal];
        [b addTarget:self action:@selector(openKind:) forControlEvents:UIControlEventTouchUpInside];
        [c.contentView addSubview:b];
        UILabel *l = OWLabel(names[i], [UIFont systemFontOfSize:17], CGRectMake(x - 8, h + 24, w + 16, 22));
        l.textColor = UIColor.labelColor;
        [c.contentView addSubview:l];
    }
    return c;
}

- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return s == 1 ? L(@"Photos", @"Фото") : nil;
}

- (void)openKind:(UIButton *)sender {
    [self.navigationController pushViewController:[[OWGridController alloc] initWithKind:sender.tag] animated:YES];
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section != 1) return;
    PHPickerConfiguration *cfg = [PHPickerConfiguration new];
    cfg.filter = [PHPickerFilter imagesFilter];
    cfg.selectionLimit = 1;
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:cfg];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)showImage:(UIImage *)image {
    if (!image) { OWAlert(self, L(@"Error", @"Ошибка"), L(@"Could not open the image.", @"Не удалось открыть изображение.")); return; }
    OWPreviewController *p = [OWPreviewController new];
    p.image = image;
    p.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    NSItemProvider *item = results.firstObject.itemProvider;
    [picker dismissViewControllerAnimated:YES completion:^{
        if (![item canLoadObjectOfClass:UIImage.class]) return;
        [item loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> obj, NSError *err) {
            dispatch_async(dispatch_get_main_queue(), ^{ [self showImage:(UIImage *)obj]; });
        }];
    }];
}
@end

// ---------- Главный экран «Обои» ----------
@interface OWRootController : UITableViewController
@end

@implementation OWRootController

- (instancetype)init { return [super initWithStyle:UITableViewStyleGrouped]; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self.tableView reloadData]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? 2 : 1; }
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)ip {
    return ip.section == 0 && ip.row == 1 ? 292 : 44;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (ip.section == 1) {
        c.textLabel.text = L(@"Dark Appearance Dims Wallpaper", @"Затемнять обои в тёмном режиме");
        c.textLabel.adjustsFontSizeToFitWidth = YES;
        UISwitch *toggle = [UISwitch new];
        toggle.enabled = NO;   // пока не реализовано
        c.accessoryView = toggle;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    if (ip.row == 0) {
        c.textLabel.text = L(@"Choose a New Wallpaper", @"Выбрать новые обои");
        c.textLabel.textColor = UIColor.systemBlueColor;
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    CGSize screen = UIScreen.mainScreen.bounds.size;
    CGSize size = CGSizeMake(floor(260 * screen.width / screen.height), 260);
    CGFloat x = floor((screen.width - size.width * 2 - 20) / 2);
    for (NSInteger loc = 1; loc <= 2; loc++) {
        UIImageView *v = [[UIImageView alloc] initWithFrame:CGRectMake(x + (loc - 1) * (size.width + 20), 16, size.width, size.height)];
        v.image = [UIImage imageWithContentsOfFile:OWPreviewPath(loc)];
        v.contentMode = UIViewContentModeScaleAspectFill;
        v.clipsToBounds = YES;
        v.layer.cornerRadius = 0;
        v.backgroundColor = UIColor.systemGray3Color;
        [v addSubview:OWOverlay(loc == 1, size)];
        [c.contentView addSubview:v];
    }
    return c;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0 && ip.row == 0) [self.navigationController pushViewController:[OWChooserController new] animated:YES];
}
@end
