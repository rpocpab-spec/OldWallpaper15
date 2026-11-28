// OldWallpaper15: экран «Обои» в стиле iOS 15 внутри приложения «Настройки».
#import <UIKit/UIKit.h>
#import <PhotosUI/PhotosUI.h>
#import <dlfcn.h>

#define OWLog(fmt, ...) NSLog(@"[OldWallpaper15] " fmt, ##__VA_ARGS__)

static NSString *const kStillsDir = @"/var/jb/Library/OldWallpaper15/Stills";

// ---------- Приватные интерфейсы (проверяются во время работы) ----------
@interface PSSpecifier : NSObject
@property (nonatomic, retain) NSString *identifier;
@end

@interface PSListController : UIViewController
- (NSInteger)indexForIndexPath:(NSIndexPath *)indexPath;
- (PSSpecifier *)specifierAtIndex:(NSInteger)index;
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath;
@end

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

// ---------- Предпросмотр: перемещение, масштаб, «Установить» ----------
@interface OWPreviewController : UIViewController <UIScrollViewDelegate>
@property (nonatomic, strong) UIImage *image;
@property (nonatomic, strong) UIScrollView *scroll;
@property (nonatomic, strong) UIImageView *imageView;
@property (nonatomic, strong) id applier;   // удерживаем объект Apple до завершения
@property (nonatomic, strong) UIButton *setButton;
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

    UIButton *cancel = [self buttonWithTitle:@"Отменить" action:@selector(cancel)];
    self.setButton = [self buttonWithTitle:@"Установить" action:@selector(chooseLocation)];
    UIStackView *bar = [[UIStackView alloc] initWithArrangedSubviews:@[cancel, self.setButton]];
    bar.distribution = UIStackViewDistributionFillEqually;
    bar.spacing = 16;
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:bar];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [bar.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:16],
        [bar.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16],
        [bar.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-16],
        [bar.heightAnchor constraintEqualToConstant:44],
    ]];
}

- (UIButton *)buttonWithTitle:(NSString *)title action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    b.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
    b.layer.cornerRadius = 12;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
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
        [self.image drawInRect:CGRectMake(-off.x, -off.y, shown.width, shown.height)];
    }];
}

- (void)chooseLocation {
    UIAlertController *s = [UIAlertController alertControllerWithTitle:nil message:nil
                                                        preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *titles = @[@"Экран блокировки", @"Экран «Домой»", @"Оба экрана"];
    for (NSInteger i = 0; i < 3; i++) {
        [s addAction:[UIAlertAction actionWithTitle:titles[i] style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) { [self apply:i + 1]; }]];
    }
    [s addAction:[UIAlertAction actionWithTitle:@"Отменить" style:UIAlertActionStyleCancel handler:nil]];
    s.popoverPresentationController.sourceView = self.setButton;
    [self presentViewController:s animated:YES completion:nil];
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
        OWAlert(self, @"Не поддерживается",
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
        OWAlert(self, @"Нет ответа", @"Система не подтвердила установку обоев за 8 секунд.");
    });
}
@end

// ---------- «Выбрать новые обои» ----------
@interface OWChooserController : UITableViewController <PHPickerViewControllerDelegate>
@property (nonatomic, strong) NSArray<NSString *> *stills;
@end

@implementation OWChooserController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Выбор";
    NSMutableArray *found = [NSMutableArray array];
    NSArray *all = [NSFileManager.defaultManager contentsOfDirectoryAtPath:kStillsDir error:nil];
    for (NSString *n in [all sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
        if ([@[@"jpg", @"jpeg", @"png", @"heic"] containsObject:n.pathExtension.lowercaseString]) [found addObject:n];
    }
    self.stills = found;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? self.stills.count : 1; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return s == 0 ? @"Снимки" : @"Фото"; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0 && !self.stills.count) return [@"Положите картинки в " stringByAppendingString:kStillsDir];
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.textLabel.text = ip.section == 0 ? self.stills[ip.row].stringByDeletingPathExtension : @"Все фото";
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}

- (void)showImage:(UIImage *)image {
    if (!image) { OWAlert(self, @"Ошибка", @"Не удалось открыть изображение."); return; }
    OWPreviewController *p = [OWPreviewController new];
    p.image = image;
    p.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0) {
        NSString *path = [kStillsDir stringByAppendingPathComponent:self.stills[ip.row]];
        [self showImage:[UIImage imageWithContentsOfFile:path]];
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
            dispatch_async(dispatch_get_main_queue(), ^{ [self showImage:(UIImage *)obj]; });
        }];
    }];
}
@end

// ---------- Главный экран «Обои» ----------
@interface OWRootController : UITableViewController
@end

@implementation OWRootController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Обои"; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self.tableView reloadData]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 2; }
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)ip { return ip.row == 0 ? 44 : 290; }

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (ip.row == 0) {
        c.textLabel.text = @"Выбрать новые обои";
        c.textLabel.textColor = c.tintColor;
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    NSMutableArray *views = [NSMutableArray array];
    for (NSInteger loc = 1; loc <= 2; loc++) {
        UIImageView *v = [[UIImageView alloc] initWithImage:[UIImage imageWithContentsOfFile:OWPreviewPath(loc)]];
        v.contentMode = UIViewContentModeScaleAspectFill;
        v.clipsToBounds = YES;
        v.layer.cornerRadius = 14;
        v.backgroundColor = UIColor.systemGray4Color;
        [v.widthAnchor constraintEqualToConstant:146].active = YES;
        [v.heightAnchor constraintEqualToConstant:260].active = YES;
        [views addObject:v];
    }
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:views];
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [c.contentView addSubview:stack];
    [stack.centerXAnchor constraintEqualToAnchor:c.contentView.centerXAnchor].active = YES;
    [stack.centerYAnchor constraintEqualToAnchor:c.contentView.centerYAnchor].active = YES;
    return c;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.row == 0) [self.navigationController pushViewController:[OWChooserController new] animated:YES];
}
@end

// ---------- Подмена пункта «Обои» ----------
%hook PSListController

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self respondsToSelector:@selector(indexForIndexPath:)] &&
        [self respondsToSelector:@selector(specifierAtIndex:)]) {
        NSInteger index = [self indexForIndexPath:indexPath];
        PSSpecifier *spec = index >= 0 && index != NSNotFound ? [self specifierAtIndex:index] : nil;
        NSString *ident = spec.identifier;
        OWLog(@"selected %@ in %@", ident, NSStringFromClass([self class]));
        if (ident && [ident caseInsensitiveCompare:@"Wallpaper"] == NSOrderedSame && self.navigationController) {
            [tableView deselectRowAtIndexPath:indexPath animated:YES];
            [self.navigationController pushViewController:[OWRootController new] animated:YES];
            return;
        }
    }
    %orig;
}

%end
