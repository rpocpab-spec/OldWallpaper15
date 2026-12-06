// Скрытие приложений и ярлыков сайтов с экрана «Домой». Выбор делается только в «Настройках»;
// на самом экране «Домой» ничего не добавляется. Приложения ничего не теряют и не удаляются:
// системе просто сообщается, что их значок не показывается.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>

static NSString *const kOWHideDir = @"/var/mobile/Library/OldWallpaper15";
static NSString *OWHidePath(NSString *name) { return [kOWHideDir stringByAppendingPathComponent:name]; }

static NSString *OWHideIconFile(NSString *identifier) {
    NSString *safe = [identifier stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    return [OWHidePath(@"AppIcons") stringByAppendingPathComponent:[safe stringByAppendingPathExtension:@"png"]];
}

static void OWHidePost(CFStringRef name) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), name, NULL, NULL, YES);
}

static id OWHideAsk(id target, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (![target respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(target, selector);
}

static BOOL OWHideIs(id target, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    return [target respondsToSelector:selector] && ((BOOL (*)(id, SEL))objc_msgSend)(target, selector);
}

// ==================== SpringBoard ====================

static NSSet *sOWHidden;
static BOOL sOWBypass;     // спросить систему так, как будто ничего не скрыто

static void OWHideLoad(void) {
    NSArray *list = [NSArray arrayWithContentsOfFile:OWHidePath(@"Hidden.plist")];
    sOWHidden = list.count ? [NSSet setWithArray:list] : nil;
}

static id OWHideModel(void) {
    id controller = OWHideAsk(NSClassFromString(@"SBIconController"), @"sharedInstance");
    return OWHideAsk(controller, @"model") ?: OWHideAsk(OWHideAsk(controller, @"iconManager"), @"iconModel");
}

static NSArray *OWHideLeafIcons(id model) {
    id icons = OWHideAsk(model, @"leafIcons");
    if ([icons isKindOfClass:NSSet.class]) return [(NSSet *)icons allObjects];
    return [icons isKindOfClass:NSArray.class] ? icons : @[];
}

// список приложений и ярлыков со значками для страницы в «Настройках»
static void OWHideExport(void) {
    id model = OWHideModel();
    SEL ask = NSSelectorFromString(@"isIconVisible:"), draw = NSSelectorFromString(@"iconImageWithInfo:");
    if (![model respondsToSelector:ask]) return;
    [NSFileManager.defaultManager createDirectoryAtPath:OWHidePath(@"AppIcons") withIntermediateDirectories:YES
        attributes:nil error:nil];
    NSMutableArray *out = [NSMutableArray array];
    typedef struct { CGSize size; CGFloat scale; CGFloat continuousCornerRadius; } OWHideInfo;
    OWHideInfo info = { CGSizeMake(60, 60), UIScreen.mainScreen.scale, 13.5 };
    for (id icon in OWHideLeafIcons(model)) {
        @try {
            BOOL web = OWHideIs(icon, @"isBookmarkIcon");
            if (!web && !OWHideIs(icon, @"isApplicationIcon")) continue;
            NSString *identifier = OWHideAsk(icon, @"leafIdentifier");
            // «Настройки» скрыть нельзя: иначе вернуть остальное было бы неоткуда
            if (![identifier isKindOfClass:NSString.class] || [identifier isEqualToString:@"com.apple.Preferences"]) continue;
            sOWBypass = YES;
            BOOL visible = ((BOOL (*)(id, SEL, id))objc_msgSend)(model, ask, icon);
            sOWBypass = NO;
            if (!visible) continue;
            NSString *name = OWHideAsk(icon, @"displayName");
            if (![name isKindOfClass:NSString.class] || !name.length) continue;
            if ([icon respondsToSelector:draw]) {
                UIImage *image = ((UIImage *(*)(id, SEL, OWHideInfo))objc_msgSend)(icon, draw, info);
                if (image) [UIImagePNGRepresentation(image) writeToFile:OWHideIconFile(identifier) atomically:YES];
            }
            [out addObject:@{@"id": identifier, @"name": name, @"web": @(web)}];
        } @catch (NSException *e) {
            sOWBypass = NO;
        }
    }
    if (out.count) [out writeToFile:OWHidePath(@"Apps.plist") atomically:YES];
    OWHidePost(CFSTR("com.local.oldwallpaper15/appsready"));
}

// заставляет экран «Домой» заново спросить о видимости значков
static void OWHideApply(void) {
    OWHideLoad();
    id model = OWHideModel();
    SEL set = NSSelectorFromString(@"setVisibilityOfIconsWithVisibleTags:hiddenTags:");
    if (![model respondsToSelector:set]) return;
    @try {
        id visible = [model valueForKey:@"visibleIconTags"];
        id hidden = [model valueForKey:@"hiddenIconTags"];
        NSMutableSet *changed = [NSMutableSet set];
        for (id tag in (NSSet *)hidden)
            if (![tag isKindOfClass:NSString.class] || ![tag hasPrefix:@"OWRefresh"]) [changed addObject:tag];
        // при тех же наборах система ничего не делает, поэтому добавляется пустая метка
        static NSInteger turn;
        [changed addObject:[NSString stringWithFormat:@"OWRefresh%ld", (long)++turn]];
        ((void (*)(id, SEL, id, id))objc_msgSend)(model, set, visible, changed);
    } @catch (NSException *e) {
        NSLog(@"[OW13] hide: %@", e);
    }
}

// закреплённые приложения: Spotlight не читает /var/mobile/Library/OldWallpaper15, поэтому список кладётся в его настройки
static void OWPinSync(void) {
    NSArray *list = [NSArray arrayWithContentsOfFile:OWHidePath(@"Pinned.plist")];
    CFPreferencesSetAppValue(CFSTR("OWPinned"), list.count ? (__bridge CFArrayRef)list : NULL, CFSTR("com.apple.Spotlight"));
    CFPreferencesAppSynchronize(CFSTR("com.apple.Spotlight"));
}

void OWPinLogPublic(NSString *line);

// Открыть выбор обоев: пробуем адреса по очереди, пока один не сработает.
static void OWHideLaunch(NSString *wanted) {
    if (!wanted.length) return;
    NSString *tag = [@": " stringByAppendingString:wanted];
    OWPinLogPublic([@"SB launch heard" stringByAppendingString:tag]);
    // 1) FrontBoard: запрос открытия приложения
    Class serviceClass = NSClassFromString(@"FBSSystemService");
    SEL sharedSel = NSSelectorFromString(@"sharedService"), openApp = NSSelectorFromString(@"openApplication:options:withResult:");
    id service = [serviceClass respondsToSelector:sharedSel] ? ((id (*)(id, SEL))objc_msgSend)(serviceClass, sharedSel) : nil;
    if ([service respondsToSelector:openApp]) {
        ((void (*)(id, SEL, id, id, id))objc_msgSend)(service, openApp, wanted, @{}, nil);
        OWPinLogPublic([@"SB FBS open sent" stringByAppendingString:tag]);
        return;
    }
    // 2) значок на экранах «Домой»
    SEL launch = NSSelectorFromString(@"launchFromLocation:context:");
    for (id icon in OWHideLeafIcons(OWHideModel())) {
        if (![OWHideAsk(icon, @"leafIdentifier") isEqual:wanted] || ![icon respondsToSelector:launch]) continue;
        ((void (*)(id, SEL, id, id))objc_msgSend)(icon, launch, @"SBIconLocationRoot", nil);
        OWPinLogPublic([@"SB launched via icon" stringByAppendingString:tag]);
        return;
    }
    OWPinLogPublic([@"SB launch: no way" stringByAppendingString:tag]);
}

static id OWFindCoverSheet(UIViewController *vc, Class cls, int depth) {
    if (!vc || depth > 8) return nil;
    if ([vc isKindOfClass:cls]) return vc;
    for (UIViewController *child in vc.childViewControllers) {
        id found = OWFindCoverSheet(child, cls, depth + 1);
        if (found) return found;
    }
    return OWFindCoverSheet(vc.presentedViewController, cls, depth + 1);
}

static void OWFindLongPress(UIView *view, NSMutableArray *out, int depth) {
    if (!view || depth > 6) return;
    for (UIGestureRecognizer *rec in view.gestureRecognizers)
        if ([rec isKindOfClass:UILongPressGestureRecognizer.class]) [out addObject:rec];
    for (UIView *sub in view.subviews) OWFindLongPress(sub, out, depth + 1);
}

// То же, что делает долгое нажатие на экране блокировки: меню обоев (галерея и переключатель)
static void OWWallPickerActivate(void) {
    Class cls = NSClassFromString(@"CSCoverSheetViewController");
    id vc = nil;
    NSArray *windows = [UIApplication.sharedApplication valueForKey:@"windows"];
    for (UIWindow *window in windows) {
        vc = OWFindCoverSheet(window.rootViewController, cls, 0);
        if (vc) break;
    }
    OWPinLogPublic([NSString stringWithFormat:@"picker: coversheet vc=%@", vc ? NSStringFromClass([vc class]) : @"none"]);
    if (!vc) return;
    NSMutableArray *recs = [NSMutableArray array];
    OWFindLongPress(((UIViewController *)vc).view, recs, 0);
    OWPinLogPublic([NSString stringWithFormat:@"picker: long presses=%lu", (unsigned long)recs.count]);
    SEL handle = NSSelectorFromString(@"_handlePosterSwitcherActivation:");
    if (!recs.count || ![vc respondsToSelector:handle]) return;
    UIGestureRecognizer *rec = recs.firstObject;
    ((void (*)(id, SEL, NSInteger))objc_msgSend)(rec, NSSelectorFromString(@"setState:"), 1);   // began
    ((void (*)(id, SEL, id))objc_msgSend)(vc, handle, rec);
    OWPinLogPublic(@"picker: activation sent");
}

static void OWWallPickerOpen(void) {
    OWPinLogPublic(@"picker: start");
    Class managerClass = NSClassFromString(@"SBCoverSheetPresentationManager");
    SEL sharedSel = NSSelectorFromString(@"sharedInstance");
    id manager = [managerClass respondsToSelector:sharedSel] ? ((id (*)(id, SEL))objc_msgSend)(managerClass, sharedSel) : nil;
    SEL withOptions = NSSelectorFromString(@"setCoverSheetPresented:animated:options:withCompletion:");
    SEL plain = NSSelectorFromString(@"setCoverSheetPresented:animated:withCompletion:");
    if ([manager respondsToSelector:withOptions]) {
        ((void (*)(id, SEL, BOOL, BOOL, id, id))objc_msgSend)(manager, withOptions, YES, YES, nil, nil);
        OWPinLogPublic(@"picker: coversheet presented (options)");
    } else if ([manager respondsToSelector:plain]) {
        ((void (*)(id, SEL, BOOL, BOOL, id))objc_msgSend)(manager, plain, YES, YES, nil);
        OWPinLogPublic(@"picker: coversheet presented");
    } else {
        OWPinLogPublic(@"picker: no way to present coversheet");
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        @try { OWWallPickerActivate(); }
        @catch (NSException *exception) { OWPinLogPublic([@"picker: exception " stringByAppendingString:exception.reason ?: @"?"]); }
    });
}

// Галерея обоев iOS 17 («Добавить новые обои») — тот же вход, что у нативного экрана «Обои», без самого экрана
static id sOWGalleryController;

static BOOL OWHideOpenGallery(UIWindowScene *scene) {
    dlopen("/System/Library/PrivateFrameworks/PosterKit.framework/PosterKit", RTLD_NOW);
    Class pointClass = NSClassFromString(@"PRUIModalEntryPointGallery");
    Class controllerClass = NSClassFromString(@"PRUIModalController");
    SEL initSel = NSSelectorFromString(@"initWithEntryPoint:");
    SEL presentSel = NSSelectorFromString(@"presentFromWindowScene:");
    if (!scene || !pointClass || !controllerClass) return NO;
    id controller = [controllerClass alloc];
    if (![controller respondsToSelector:initSel]) return NO;
    id point = [[pointClass alloc] init];
    controller = ((id (*)(id, SEL, id))objc_msgSend)(controller, initSel, point);
    if (![controller respondsToSelector:presentSel]) return NO;
    sOWGalleryController = controller;
    ((void (*)(id, SEL, id))objc_msgSend)(controller, presentSel, scene);
    return YES;
}

static void OWHideHeard(CFNotificationCenterRef center, void *observer, CFStringRef name,
                        const void *object, CFDictionaryRef userInfo) {
    NSString *what = [(__bridge NSString *)name lastPathComponent];
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([what isEqualToString:@"apps"]) OWHideExport();
        else if ([what isEqualToString:@"hidden"]) OWHideApply();
        else if ([what isEqualToString:@"launch"])
            OWHideLaunch([NSString stringWithContentsOfFile:OWHidePath(@"Launch") encoding:NSUTF8StringEncoding error:nil]);
        else if ([what isEqualToString:@"pinned"]) OWPinSync();
        else if ([what isEqualToString:@"wallpicker"]) OWWallPickerOpen();
        else if ([what isEqualToString:@"respring"])
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ exit(0); });
        else if ([what isEqualToString:@"spotlaunch"]) {
            CFPreferencesAppSynchronize(CFSTR("com.apple.Spotlight"));
            id wanted = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("OWLaunch"), CFSTR("com.apple.Spotlight")));
            if ([wanted isKindOfClass:NSString.class]) OWHideLaunch(wanted);
        }
    });
}

%group OWHideHome

%hook SBHIconModel
- (BOOL)isIconVisible:(id)icon {
    BOOL visible = %orig;
    if (!visible || sOWBypass || !sOWHidden) return visible;
    NSString *identifier = OWHideAsk(icon, @"leafIdentifier");
    return !(identifier && [sOWHidden containsObject:identifier]);
}
%end

// поиск спрашивает по идентификатору, показывается ли приложение: для скрытых отвечаем «да»,
// чтобы они по-прежнему находились и запускались
%hook SBIconController
- (BOOL)isIconVisibleForBundleIdentifier:(NSString *)identifier {
    BOOL before = sOWBypass;
    sOWBypass = YES;
    BOOL visible = %orig;
    sOWBypass = before;
    return visible;
}
- (BOOL)iconManager:(id)manager isIconVisibleForBundleIdentifier:(NSString *)identifier {
    BOOL before = sOWBypass;
    sOWBypass = YES;
    BOOL visible = %orig;
    sOWBypass = before;
    return visible;
}
%end

%end

// ==================== «Настройки» ====================

@interface OWHiddenController : UITableViewController
@property (nonatomic, copy) NSArray *apps;
@property (nonatomic, copy) NSArray *webs;
@property (nonatomic, strong) NSMutableSet *hidden;
- (void)load;
@end

static __weak OWHiddenController *sOWPage;

static void OWHideReady(CFNotificationCenterRef center, void *observer, CFStringRef name,
                        const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{ [sOWPage load]; });
}

static char kOWHideID;

static UIImage *OWHideSmall(UIImage *image) {
    CGRect box = CGRectMake(0, 0, 29, 29);
    return [[[UIGraphicsImageRenderer alloc] initWithSize:box.size] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        if (image) {
            [image drawInRect:box];
            return;
        }
        [UIColor.systemGray3Color setFill];
        [[UIBezierPath bezierPathWithRoundedRect:box cornerRadius:6.5] fill];
    }];
}

@implementation OWHiddenController

- (instancetype)init { return [super initWithStyle:UITableViewStyleGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Hidden Apps";
    self.hidden = [NSMutableSet setWithArray:[NSArray arrayWithContentsOfFile:OWHidePath(@"Hidden.plist")] ?: @[]];
    sOWPage = self;
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, OWHideReady,
        CFSTR("com.local.oldwallpaper15/appsready"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    [self load];
    OWHidePost(CFSTR("com.local.oldwallpaper15/apps"));
}

- (void)load {
    NSArray *all = [NSArray arrayWithContentsOfFile:OWHidePath(@"Apps.plist")] ?: @[];
    all = [all sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
    self.apps = [all filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"web == NO"]];
    self.webs = [all filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"web == YES"]];
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)table { return 2; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? self.apps.count : self.webs.count;
}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"Apps" : @"Web Shortcuts";
}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    return section == 0 ? nil
        : @"Turn a switch on to hide the icon from the Home Screen. Tap a name here to open it; apps can also be found with Search.";
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    NSDictionary *item = (path.section == 0 ? self.apps : self.webs)[path.row];
    cell.textLabel.text = item[@"name"];
    cell.imageView.image = OWHideSmall([UIImage imageWithContentsOfFile:OWHideIconFile(item[@"id"])]);
    UISwitch *toggle = [UISwitch new];
    toggle.on = [self.hidden containsObject:item[@"id"]];
    objc_setAssociatedObject(toggle, &kOWHideID, item[@"id"], OBJC_ASSOCIATION_COPY_NONATOMIC);
    [toggle addTarget:self action:@selector(toggled:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = toggle;
    return cell;
}

- (void)toggled:(UISwitch *)toggle {
    NSString *identifier = objc_getAssociatedObject(toggle, &kOWHideID);
    if (!identifier) return;
    if (toggle.on) [self.hidden addObject:identifier];
    else [self.hidden removeObject:identifier];
    [NSFileManager.defaultManager createDirectoryAtPath:kOWHideDir withIntermediateDirectories:YES attributes:nil error:nil];
    [self.hidden.allObjects writeToFile:OWHidePath(@"Hidden.plist") atomically:YES];
    OWHidePost(CFSTR("com.local.oldwallpaper15/hidden"));
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    NSDictionary *item = (path.section == 0 ? self.apps : self.webs)[path.row];
    if ([item[@"web"] boolValue]) {
        // ярлык сайта открывает сам SpringBoard
        [(NSString *)item[@"id"] writeToFile:OWHidePath(@"Launch") atomically:YES encoding:NSUTF8StringEncoding error:nil];
        OWHidePost(CFSTR("com.local.oldwallpaper15/launch"));
        return;
    }
    id workspace = OWHideAsk(NSClassFromString(@"LSApplicationWorkspace"), @"defaultWorkspace");
    SEL open = NSSelectorFromString(@"openApplicationWithBundleID:");
    if ([workspace respondsToSelector:open]) ((BOOL (*)(id, SEL, id))objc_msgSend)(workspace, open, item[@"id"]);
}

@end


// ---------- Пункт «BackTo13» в главном списке «Настроек»: Hidden Apps и «Обои твика» ----------
@interface PSUIPrefsListController : UIViewController
- (id)specifierAtIndexPath:(NSIndexPath *)path;
@end

static NSString *const kOWHideRow = @"OWBackTo13";

static BOOL OWHideRussian(void) { return [NSLocale.preferredLanguages.firstObject hasPrefix:@"ru"]; }
static NSString *OWHideText(NSString *en, NSString *ru) { return OWHideRussian() ? ru : en; }

static id OWHideProperty(id specifier, NSString *key) {
    SEL get = NSSelectorFromString(@"propertyForKey:");
    if (![specifier respondsToSelector:get]) return nil;
    return ((id (*)(id, SEL, id))objc_msgSend)(specifier, get, key);
}

// Действие «Wallpaper Sync»: обои твика (Lock.jpg / Home.jpg) становятся системными обоями iOS.
// В iOS 17 их хранит PosterBoard, и открытого способа записи нет, поэтому здесь пробуются
// известные точки входа; что именно нашлось на этой прошивке, показывается в окне.
#include <objc/message.h>
// Следы шагов пишутся в файл до каждого опасного вызова: если «Настройки» упадут, при следующем нажатии
// окно покажет, на каком шаге оборвалась прошлая попытка.
static void OWWallStep(NSString *step) {
    NSString *path = OWHidePath(@"WallLog.txt");
    NSString *old = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"";
    [[old stringByAppendingFormat:@"%@\n", step] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

// Вызов службы обоев падал в «Настройках» (нет нужных прав). Теперь тяжёлую часть делает SpringBoard:
// «Настройки» шлют уведомление, SpringBoard вызывает сервер обоев, который у него уже запущен, и пишет ответ в файл.
static NSPointerArray *sOWWallManagers;

// В SpringBoard живут менеджеры настроек обоев (PBUIWallpaperConfigurationManager): ловим их при создании.
// Через них обои записываются так же, как это делает система: изображение + параметры + битовая маска экранов.
%group OWWallServerHook
%hook PBUIWallpaperConfigurationManager
- (id)initWithWallpaperDataStores:(id)stores wallpaperSize:(CGSize)size scale:(double)scale sizeType:(NSInteger)type {
    id manager = %orig;
    if (manager) {
        if (!sOWWallManagers) sOWWallManagers = [NSPointerArray weakObjectsPointerArray];
        [sOWWallManagers addPointer:(__bridge void *)manager];
    }
    return manager;
}
%end
%end

static NSString *OWWallRun(void) {
    OWWallStep(@"start");
    UIImage *lockImage = [UIImage imageWithContentsOfFile:OWHidePath(@"Lock.jpg")];
    UIImage *homeImage = [UIImage imageWithContentsOfFile:OWHidePath(@"Home.jpg")];
    if (!lockImage && !homeImage)
        return OWHideText(@"No tweak wallpapers set yet. Choose them in Settings → Wallpaper first.",
                          @"Обои твика ещё не выбраны. Сначала выберите их в Настройки → Обои.");
    NSMutableArray *managers = [NSMutableArray array];
    for (id manager in sOWWallManagers.allObjects) if (manager) [managers addObject:manager];
    Class optionsClass = NSClassFromString(@"PBUIWallpaperOptions");
    SEL optionsSel = NSSelectorFromString(@"optionsWithName:parallaxFactor:zoomScale:supportsCropping:cropRect:portrait:");
    SEL setImage = NSSelectorFromString(@"setWallpaperImage:wallpaperOptions:forVariants:");
    OWWallStep([NSString stringWithFormat:@"managers=%lu", (unsigned long)managers.count]);
    if (!managers.count || !optionsClass || ![optionsClass respondsToSelector:optionsSel])
        return OWHideText(@"No wallpaper manager has been captured yet. Respring and try again.",
                          @"Менеджер обоев ещё не пойман. Сделайте респринг и повторите.");
    NSMutableArray *report = [NSMutableArray array];
    for (int pass = 0; pass < 2; pass++) {
        UIImage *image = pass ? homeImage : lockImage;
        if (!image) continue;
        NSInteger bit = pass ? 2 : 1;   // 1 — экран блокировки, 2 — рабочий стол
        id options = ((id (*)(id, SEL, id, double, double, BOOL, CGRect, BOOL))objc_msgSend)(
            optionsClass, optionsSel, @"BackTo13", 0.0, 1.0, NO, CGRectZero, YES);
        int accepted = 0, total = 0;
        for (id manager in managers) {
            if (![manager respondsToSelector:setImage]) continue;
            total++;
            OWWallStep([NSString stringWithFormat:@"pass %d: manager %@", pass, NSStringFromClass([manager class])]);
            @try {
                if (((BOOL (*)(id, SEL, id, id, NSInteger))objc_msgSend)(manager, setImage, image, options, bit)) accepted++;
            } @catch (NSException *exception) {
                OWWallStep([@"exception: " stringByAppendingString:exception.reason ?: @"?"]);
            }
        }
        [report addObject:[NSString stringWithFormat:@"%@: %d/%d", pass ? @"Home" : @"Lock", accepted, total]];
    }
    OWWallStep(@"end");
    return [NSString stringWithFormat:@"%@\n%@\n\n%@", OWHideText(@"Wallpapers sent to the system.", @"Обои отправлены системе."),
            [report componentsJoinedByString:@"\n"],
            OWHideText(@"Check the lock screen and home screen.", @"Проверьте экран блокировки и рабочий стол.")];
}

static void OWWallHeard(CFNotificationCenterRef center, void *observer, CFStringRef name,
                        const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *result = nil;
        @try { result = OWWallRun(); } @catch (NSException *exception) {
            result = [@"exception: " stringByAppendingString:exception.reason ?: @"?"];
        }
        [result writeToFile:OWHidePath(@"WallResult.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    });
}

__attribute__((unused)) static NSString *OWHideSyncSystemWallpaper(void) {
    NSString *previous = [NSString stringWithContentsOfFile:OWHidePath(@"WallLog.txt") encoding:NSUTF8StringEncoding error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:OWHidePath(@"WallLog.txt") error:nil];
    BOOL crashed = previous.length && [previous containsString:@"pass "] && ![previous hasSuffix:@"end\n"];
    if (crashed) {
        UIPasteboard.generalPasteboard.string = previous;
        return [NSString stringWithFormat:@"%@\n\n%@\n\n%@",
            OWHideText(@"The previous attempt did not finish. Last steps:", @"Прошлая попытка не завершилась. Последние шаги:"),
            previous,
            OWHideText(@"Copied. Paste it into the chat.", @"Скопировано. Вставьте в чат.")];
    }
    NSFileManager *files = NSFileManager.defaultManager;
    if (![files fileExistsAtPath:OWHidePath(@"Lock.jpg")] && ![files fileExistsAtPath:OWHidePath(@"Home.jpg")])
        return OWHideText(@"No tweak wallpapers set yet. Choose them in Settings → Wallpaper first.",
                          @"Обои твика ещё не выбраны. Сначала выберите их в Настройки → Обои.");
    NSString *resultPath = OWHidePath(@"WallResult.txt");
    [files removeItemAtPath:resultPath error:nil];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        CFSTR("com.local.oldwallpaper15/wallsync"), NULL, NULL, YES);
    for (int i = 0; i < 50; i++) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        NSString *result = [NSString stringWithContentsOfFile:resultPath encoding:NSUTF8StringEncoding error:nil];
        if (result.length) return result;
    }
    return OWHideText(@"SpringBoard did not answer.", @"SpringBoard не ответил.");
}

// ---------- Закреплённые приложения: до 8 штук на месте «Siri Suggestions» в поиске ----------
@interface OWPinnedController : UITableViewController
@property (nonatomic, strong) NSMutableArray *pinned;
@property (nonatomic, copy) NSArray *apps;
- (void)load;
@end

static __weak OWPinnedController *sOWPinPage;

static void OWPinReady(CFNotificationCenterRef center, void *observer, CFStringRef name,
                       const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{ [sOWPinPage load]; });
}

@implementation OWPinnedController

- (instancetype)init { return [super initWithStyle:UITableViewStyleGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = OWHideText(@"Pinned Apps", @"Закреплённые приложения");
    self.pinned = [NSMutableArray arrayWithArray:[NSArray arrayWithContentsOfFile:OWHidePath(@"Pinned.plist")] ?: @[]];
    self.tableView.editing = YES;
    self.tableView.allowsSelectionDuringEditing = YES;
    sOWPinPage = self;
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, OWPinReady,
        CFSTR("com.local.oldwallpaper15/appsready"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    [self load];
    OWHidePost(CFSTR("com.local.oldwallpaper15/apps"));
}

- (void)load {
    NSArray *all = [NSArray arrayWithContentsOfFile:OWHidePath(@"Apps.plist")] ?: @[];
    all = [all filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"web == NO"]];
    self.apps = [all sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
    [self.tableView reloadData];
}

- (NSDictionary *)itemFor:(NSString *)identifier {
    for (NSDictionary *app in self.apps)
        if ([app[@"id"] isEqual:identifier]) return app;
    return nil;
}

- (void)save {
    [NSFileManager.defaultManager createDirectoryAtPath:kOWHideDir withIntermediateDirectories:YES attributes:nil error:nil];
    [self.pinned writeToFile:OWHidePath(@"Pinned.plist") atomically:YES];
    OWHidePost(CFSTR("com.local.oldwallpaper15/pinned"));
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)table { return 2; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? self.pinned.count : self.apps.count;
}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? OWHideText(@"Pinned (up to 8)", @"Закреплённые (до 8)") : OWHideText(@"Apps", @"Приложения");
}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    return section == 0 ? OWHideText(@"These apps replace Siri Suggestions in Search, in this order. Drag to reorder, swipe or tap the red button to remove.",
        @"Эти приложения заменяют «Предложения Siri» в поиске, в этом порядке. Перетащите, чтобы изменить порядок; красная кнопка убирает приложение.") : nil;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    NSString *identifier = path.section == 0 ? self.pinned[path.row] : self.apps[path.row][@"id"];
    NSDictionary *item = [self itemFor:identifier];
    cell.textLabel.text = item[@"name"] ?: identifier;
    cell.imageView.image = OWHideSmall([UIImage imageWithContentsOfFile:OWHideIconFile(identifier)]);
    if (path.section == 1 && [self.pinned containsObject:identifier]) cell.accessoryType = UITableViewCellAccessoryCheckmark;
    return cell;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)table editingStyleForRowAtIndexPath:(NSIndexPath *)path {
    return path.section == 0 ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleNone;
}
- (BOOL)tableView:(UITableView *)table shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)path { return path.section == 0; }
- (BOOL)tableView:(UITableView *)table canMoveRowAtIndexPath:(NSIndexPath *)path { return path.section == 0; }
- (NSIndexPath *)tableView:(UITableView *)table targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from
       toProposedIndexPath:(NSIndexPath *)to {
    if (to.section == 0) return to;
    return [NSIndexPath indexPathForRow:MAX((NSInteger)self.pinned.count - 1, 0) inSection:0];
}
- (void)tableView:(UITableView *)table moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    id moved = self.pinned[from.row];
    [self.pinned removeObjectAtIndex:from.row];
    [self.pinned insertObject:moved atIndex:to.row];
    [self save];
}
- (void)tableView:(UITableView *)table commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)path {
    if (style != UITableViewCellEditingStyleDelete || path.section != 0) return;
    [self.pinned removeObjectAtIndex:path.row];
    [self save];
    [table reloadData];
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    if (path.section != 1) return;
    NSString *identifier = self.apps[path.row][@"id"];
    if ([self.pinned containsObject:identifier]) {
        [self.pinned removeObject:identifier];
    } else if (self.pinned.count >= 8) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:self.title
            message:OWHideText(@"Only 8 apps can be pinned. Remove one first.", @"Можно закрепить только 8 приложений. Сначала уберите одно.")
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    } else {
        [self.pinned addObject:identifier];
    }
    [self save];
    [table reloadData];
}

@end

// ---- переключатели функций твика ----
static NSArray *OWFeatureList(void) {
    return @[
        @[@"settings", @"Settings look (iOS 13 style)", @"Вид настроек как в iOS 13"],
        @[@"cc13", @"Control Center from iOS 13", @"Пункт управления из iOS 13"],
        @[@"camera", @"Camera icons", @"Значки камеры"],
        @[@"safari", @"Safari background", @"Фон Safari"],
        @[@"status", @"Status bar icons", @"Значки статус-бара"],
        @[@"notifications", @"iOS 13 notifications", @"Уведомления как в iOS 13"],
        @[@"shade", @"Notification shade", @"Шторка уведомлений"],
        @[@"player", @"Music player", @"Плеер"],
        @[@"phone", @"Phone app and call screen", @"Приложение «Телефон» и экран звонка"],
        @[@"search", @"Search and app names", @"Поиск и названия приложений"],
        @[@"home", @"Home screen tweaks", @"Экран «Домой»: свайп вниз, отступы"],
        @[@"tilt", @"Wallpaper tilt (motion)", @"Наклон обоев (движение)"]
    ];
}

// защита от повторных падений SpringBoard: если запуск трижды подряд не прожил 30 секунд,
// все функции выключаются (остаётся только ядро), а на экране «Функции» появляется пометка.
// Первое падение остановить нельзя: безопасный режим включает сам Dopamine.
static void OWGuardStart(void) {
    NSString *path = OWHidePath(@"Boot.plist");
    NSDictionary *old = [NSDictionary dictionaryWithContentsOfFile:path];
    NSInteger bad = [old[@"bad"] integerValue];
    if (old && ![old[@"alive"] boolValue]) bad++; else bad = 0;
    [NSFileManager.defaultManager createDirectoryAtPath:kOWHideDir withIntermediateDirectories:YES attributes:nil error:nil];
    if (bad >= 3) {
        NSMutableDictionary *off = [NSMutableDictionary dictionary];
        for (NSArray *f in OWFeatureList()) off[f[0]] = @NO;
        [off writeToFile:OWHidePath(@"Features.plist") atomically:YES];
        [@"1" writeToFile:OWHidePath(@"AutoOff") atomically:YES encoding:NSUTF8StringEncoding error:nil];
        bad = 0;
    }
    [@{@"alive": @NO, @"bad": @(bad)} writeToFile:path atomically:YES];
    NSDictionary *features = [NSDictionary dictionaryWithContentsOfFile:OWHidePath(@"Features.plist")];
    if (features) {
        CFPreferencesSetAppValue(CFSTR("OWFeatures"), (__bridge CFPropertyListRef)features, CFSTR("com.apple.Spotlight"));
        CFPreferencesAppSynchronize(CFSTR("com.apple.Spotlight"));
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [@{@"alive": @YES, @"bad": @0} writeToFile:path atomically:YES];
    });
}

@interface OWFeaturesController : UITableViewController
@end

@implementation OWFeaturesController {
    NSMutableDictionary *_state;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = OWHideText(@"Features", @"Функции");
    NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile:OWHidePath(@"Features.plist")];
    _state = [NSMutableDictionary dictionary];
    for (NSArray *f in OWFeatureList()) {
        id value = saved[f[0]];
        _state[f[0]] = @(value ? [value boolValue] : YES);
    }
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return OWFeatureList().count + 1; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    NSString *text = OWHideText(@"Changes apply after a respring. A function that is off is skipped completely and costs no battery.",
                                @"Изменения применяются после респринга. Выключенная функция полностью пропускается и не расходует заряд.");
    if ([NSFileManager.defaultManager fileExistsAtPath:OWHidePath(@"AutoOff")])
        text = [text stringByAppendingString:OWHideText(@" SpringBoard crashed several times in a row, so all functions were switched off automatically.",
                                                       @" SpringBoard несколько раз подряд падал, поэтому все функции выключены автоматически.")];
    return text;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    NSArray *list = OWFeatureList();
    if (ip.row >= (NSInteger)list.count) {
        c.textLabel.text = OWHideText(@"Apply (respring)", @"Применить (респринг)");
        c.textLabel.textColor = self.view.tintColor;
        return c;
    }
    NSArray *f = list[ip.row];
    c.textLabel.text = OWHideText(f[1], f[2]);
    c.textLabel.numberOfLines = 0;
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    UISwitch *toggle = [UISwitch new];
    toggle.on = [_state[f[0]] boolValue];
    toggle.tag = ip.row;
    [toggle addTarget:self action:@selector(toggled:) forControlEvents:UIControlEventValueChanged];
    c.accessoryView = toggle;
    return c;
}
- (void)toggled:(UISwitch *)toggle {
    NSArray *f = OWFeatureList()[toggle.tag];
    _state[f[0]] = @(toggle.isOn);
    [NSFileManager.defaultManager createDirectoryAtPath:kOWHideDir withIntermediateDirectories:YES attributes:nil error:nil];
    [_state writeToFile:OWHidePath(@"Features.plist") atomically:YES];
    [NSFileManager.defaultManager removeItemAtPath:OWHidePath(@"AutoOff") error:nil];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.row < (NSInteger)OWFeatureList().count) return;
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        CFSTR("com.local.oldwallpaper15/respring"), NULL, NULL, YES);
}
@end

@interface OWTweakController : UITableViewController
@end

@implementation OWTweakController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"BackTo13";
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 4; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return OWHideText(@"Opens the iOS 17 wallpaper picker. iOS 17 does not let tweaks set system wallpapers directly, so the tweak wallpapers can be saved to Photos and picked there.",
                      @"Открывает выбор обоев iOS 17. iOS 17 не даёт твикам ставить системные обои напрямую, поэтому обои твика можно сохранить в «Фото» и выбрать там.");
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (ip.row == 0) {
        c.textLabel.text = @"Hidden Apps";
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (ip.row == 1) {
        c.textLabel.text = OWHideText(@"Pinned Apps", @"Закреплённые приложения");
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (ip.row == 3) {
        c.textLabel.text = OWHideText(@"Features", @"Функции");
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else {
        c.textLabel.text = OWHideText(@"Wallpapers", @"Обои");
        c.textLabel.textColor = self.view.tintColor;
    }
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.row == 0) {
        [self.navigationController pushViewController:[OWHiddenController new] animated:YES];
        return;
    }
    if (ip.row == 1) {
        [self.navigationController pushViewController:[OWPinnedController new] animated:YES];
        return;
    }
    if (ip.row == 3) {
        [self.navigationController pushViewController:[OWFeaturesController new] animated:YES];
        return;
    }
    UIWindowScene *scene = self.view.window.windowScene;
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    UIImage *lockImage = dark ? [UIImage imageWithContentsOfFile:OWHidePath(@"LockDark.jpg")] : nil;
    UIImage *homeImage = dark ? [UIImage imageWithContentsOfFile:OWHidePath(@"HomeDark.jpg")] : nil;
    if (!lockImage) lockImage = [UIImage imageWithContentsOfFile:OWHidePath(@"Lock.jpg")];
    if (!homeImage) homeImage = [UIImage imageWithContentsOfFile:OWHidePath(@"Home.jpg")];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:OWHideText(@"Wallpapers", @"Обои")
        message:OWHideText(@"Choose a wallpaper in the iOS 17 picker.", @"Выберите обои в стандартном выборе iOS 17.")
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:OWHideText(@"Open wallpaper gallery", @"Открыть галерею обоев")
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { OWHideOpenGallery(scene); }]];
    if (lockImage || homeImage) {
        [alert addAction:[UIAlertAction actionWithTitle:OWHideText(@"Save tweak wallpapers to Photos and open gallery", @"Сохранить обои твика в «Фото» и открыть выбор")
            style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            if (lockImage) UIImageWriteToSavedPhotosAlbum(lockImage, nil, NULL, NULL);
            if (homeImage) UIImageWriteToSavedPhotosAlbum(homeImage, nil, NULL, NULL);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ OWHideOpenGallery(scene); });
        }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:OWHideText(@"Cancel", @"Отмена") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end

// строка встаёт в одну группу с остальными твиками (если их нет — после «Game Center»)
static void OWHideInsert(NSMutableArray *list) {
    for (id specifier in list)
        if ([OWHideProperty(specifier, @"id") isEqual:kOWHideRow]) return;
    Class cls = NSClassFromString(@"PSSpecifier");
    SEL make = NSSelectorFromString(@"preferenceSpecifierNamed:target:set:get:detail:cell:edit:");
    SEL group = NSSelectorFromString(@"groupSpecifierWithName:");
    if (!list.count || ![cls respondsToSelector:make] || ![cls respondsToSelector:group]) return;
    // строки других твиков (PreferenceLoader) узнаются по пути пакета настроек в /var/jb
    NSUInteger place = NSNotFound, game = NSNotFound;
    for (NSUInteger i = 0; i < list.count; i++) {
        id name = OWHideAsk(list[i], @"name");
        if ([name isKindOfClass:NSString.class] && [name isEqualToString:@"Game Center"]) game = i;
        id props = OWHideAsk(list[i], @"properties");
        if (![props isKindOfClass:NSDictionary.class]) continue;
        BOOL tweak = NO;
        for (id value in [(NSDictionary *)props allValues])
            if ([value isKindOfClass:NSString.class] &&
                ([value containsString:@"/var/jb/"] || [value containsString:@"/rootfs/"] || [value containsString:@"/PreferenceLoader/"]))
                { tweak = YES; break; }
        if (tweak) place = i + 1;
    }
    BOOL withTweaks = place != NSNotFound;
    if (!withTweaks) place = game != NSNotFound ? game + 1 : list.count;
    id header = withTweaks ? nil : ((id (*)(id, SEL, id))objc_msgSend)(cls, group, nil);
    id row = ((id (*)(id, SEL, id, id, SEL, SEL, Class, NSInteger, Class))objc_msgSend)(cls, make,
        @"BackTo13", nil, NULL, NULL, Nil, 1, Nil);
    SEL put = NSSelectorFromString(@"setProperty:forKey:");
    if (![row respondsToSelector:put]) return;
    ((void (*)(id, SEL, id, id))objc_msgSend)(row, put, kOWHideRow, @"id");
    UIImage *icon = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(29, 29)]
        imageWithActions:^(UIGraphicsImageRendererContext *c) {
            [UIColor.systemIndigoColor setFill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 29, 29) cornerRadius:6.5] fill];
            UIImage *glyph = [[UIImage systemImageNamed:@"clock.arrow.circlepath"]
                imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
            [glyph drawInRect:CGRectMake(4.5, 4.5, 20, 20)];
        }];
    ((void (*)(id, SEL, id, id))objc_msgSend)(row, put, icon, @"iconImage");
    [list insertObject:row atIndex:place];
    if (header) [list insertObject:header atIndex:place];
}

%group OWHideSettings

%hook PSUIPrefsListController
- (id)specifiers {
    id list = %orig;
    if ([list isKindOfClass:NSMutableArray.class]) OWHideInsert(list);
    return list;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    if ([OWHideProperty([self specifierAtIndexPath:path], @"id") isEqual:kOWHideRow]) {
        [table deselectRowAtIndexPath:path animated:YES];
        OWTweakController *page = [OWTweakController new];
        if (self.navigationController) [self.navigationController pushViewController:page animated:YES];
        else [self showViewController:page sender:self];
        return;
    }
    %orig;
}
%end

%end

%ctor {
    NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
    if ([bundle isEqualToString:@"com.apple.springboard"]) {
        OWGuardStart();
        OWHideLoad();
        %init(OWHideHome);
        OWPinSync();
        dlopen("/System/Library/PrivateFrameworks/PaperBoardUI.framework/PaperBoardUI", RTLD_NOW);
        %init(OWWallServerHook);
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, OWWallHeard,
            CFSTR("com.local.oldwallpaper15/wallsync"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        for (NSString *name in @[@"apps", @"hidden", @"launch", @"pinned", @"spotlaunch", @"wallpicker", @"respring"])
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, OWHideHeard,
                (__bridge CFStringRef)[@"com.local.oldwallpaper15/" stringByAppendingString:name], NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately);
    } else if ([bundle isEqualToString:@"com.apple.Preferences"]) {
        dlopen("/System/Library/PrivateFrameworks/Settings/PreferencesUI.framework/PreferencesUI", RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/PreferencesUI.framework/PreferencesUI", RTLD_NOW);
        if (NSClassFromString(@"PSUIPrefsListController")) {
            %init(OWHideSettings);
        }
    }
}
