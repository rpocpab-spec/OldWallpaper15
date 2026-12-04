// «Телефон» как в iOS 13: экран вызова, карточка контакта и таблицы. Таблицы идут от края до края. iOS 17
// строит их скруглёнными вставками (InsetGrouped), здесь они становятся обычными сгруппированными (Grouped);
// сама CNContactView в 13.4.1 просит именно этот стиль.
#import <UIKit/UIKit.h>
#import <notify.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>

static const char *kOWPhoneState = "com.local.oldwallpaper15.phone";
static int sPhoneToken = NOTIFY_TOKEN_INVALID;
static uint64_t sPhoneFlags;

enum { OWPhoneLoaded = 1, OWPhoneTable = 2, OWPhoneList = 4, OWPhoneCard = 8, OWPhoneCardOff = 16,
       OWPhoneButtons = 32, OWPhoneLines = 64, OWPhoneRecents = 128, OWPhoneRecentsOff = 256, OWPhoneTabs = 512,
       OWPhoneRows = 1024, OWPhonePoster = 2048, OWPhoneBand = 4096, OWPhoneNames = 8192, OWPhoneGroups = 16384, OWPhonePods = 32768, OWPhoneHeader = 65536, OWPhoneRecentsNav = 131072 };

// экран вызова живёт в отдельной программе, у него своё состояние
static const char *kOWCallState = "com.local.oldwallpaper15.incall";
static int sCallToken = NOTIFY_TOKEN_INVALID;
enum { OWCallLoaded = 1, OWCallClass = 2, OWCallAsked = 4, OWCallOff = 8, OWCallGlyphs = 16, OWCallVC = 32, OWCallBackdropBuilt = 64, OWCallImage = 128, OWCallLayout = 256, OWCallTiny = 512, OWCallNoImage = 1024 };
static uint64_t sCallFlags;
static NSString *const kOWCallPending = @"OWCallPending199";

static void OWCallMark(uint64_t flag) {
    if ((sCallFlags & flag) == flag) return;
    sCallFlags |= flag;
    if (sCallToken != NOTIFY_TOKEN_INVALID) notify_set_state(sCallToken, sCallFlags);
}

// страховка: если «Телефон» трижды подряд не прожил пяти секунд после открытия карточки,
// карточка контакта остаётся системной
static NSString *const kOWCardPending = @"OWCardPending199";

static void OWCardArm(void) {
    static BOOL armed;
    if (armed) return;
    armed = YES;
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    [store setInteger:[store integerForKey:kOWCardPending] + 1 forKey:kOWCardPending];
    [store synchronize];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [NSUserDefaults.standardUserDefaults setInteger:0 forKey:kOWCardPending];
    });
}

static void OWPhoneMark(uint64_t flag) {
    if ((sPhoneFlags & flag) == flag) return;
    sPhoneFlags |= flag;
    if (sPhoneToken != NOTIFY_TOKEN_INVALID) notify_set_state(sPhoneToken, sPhoneFlags);
}

static uint64_t OWReadState(const char *name) {
    uint64_t state = 0;
    int token = NOTIFY_TOKEN_INVALID;
    if (notify_register_check(name, &token) == NOTIFY_STATUS_OK) {
        notify_get_state(token, &state);
        notify_cancel(token);
    }
    return state;
}

// часть отчёта SpringBoard
NSString *OWPhoneReport(void) {
    return [NSString stringWithFormat:@"phone: flags=%llu incall=%llu\n",
            OWReadState(kOWPhoneState), OWReadState(kOWCallState)];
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

// В iOS 17 у карточки контакта есть и системный вид без «плашек»: круглые кнопки под
// аватаркой (стиль 4 — тот же залитый круг, что стиль 3 в 13.4.1) и обычная таблица
%group OWPhoneCardStyle
%hook CNContactStyle
- (long long)contactViewPlatterStyle {
    OWCardArm();
    OWPhoneMark(OWPhoneCard);
    return 0;
}
- (double)sectionCornerRadius {
    return 0;
}
- (double)sectionContentInset {
    return 0;
}
%end
%end

// iOS 17.4.1 держит внутри прежний экран вызова Apple: сетка 3×2 и отдельная красная кнопка
// завершения, отступы берутся из тех же таблиц, что в 13.4.1. Его выбирает этот признак
%group OWInCall
%hook CNKFeatures
- (BOOL)isButtonLayoutEnabled {
    OWCallMark(OWCallAsked);
    return NO;
}
%end
%end

// Круглые кнопки под аватаркой. Стили 6, 7, 10 и 11 в iOS 17 — прямоугольные плашки; стиль 4 —
// залитый круг 37×37 с подписью, его рисование совпадает со стилем 3 из 13.4.1
@interface CNActionView : UIView
- (long long)style;
- (UIView *)platterView;
- (BOOL)disabled;
@end

static long long OWRoundStyle(long long style) {
    if (style != 6 && style != 7 && style != 10 && style != 11) return style;
    OWCardArm();
    OWPhoneMark(OWPhoneButtons);
    return 4;
}

%group OWPhoneButtonStyle

%hook CNActionsView
- (void)setStyle:(long long)style {
    %orig(OWRoundStyle(style));
}
%end

%hook CNActionView
- (void)setStyle:(long long)style {
    %orig(OWRoundStyle(style));
}
- (void)updatePlatterViewStateAnimated:(BOOL)animated {
    %orig;
    // без своего цвета круг остался бы прозрачным
    if (self.style == 4 && !self.disabled && !self.platterView.backgroundColor)
        self.platterView.backgroundColor = self.tintColor;
}
- (void)containerViewDidLayoutArrangedSubviews:(id)container {
    %orig;
    // в 13.4.1 это обычная окружность, а не «непрерывное» скругление
    if (self.style == 4) self.platterView.layer.cornerCurve = kCACornerCurveCircular;
}
%end

%end

// Линии между разделами карточки. iOS 17 рисует нижнюю линию раздела только в «Контактах» на iPad,
// а в 13.4.1 она есть всегда; цвет и толщина системные в обеих версиях
%group OWPhoneSeparators
%hook CNContactContentDisplayViewController
- (BOOL)tableView:(UITableView *)table shouldDrawBottomSeparatorForSection:(long long)section {
    // линии разделов рисует OWCardTable со сдвигом 16 pt, как в 13.4.1; родная линия идёт на всю ширину
    OWPhoneMark(OWPhoneLines);
    return NO;
}
%end
%end

%group OWPhoneSeparatorsUnitary
%hook CNContactContentUnitaryViewController
- (BOOL)tableView:(UITableView *)table shouldDrawBottomSeparatorForSection:(long long)section {
    // линии разделов рисует OWCardTable со сдвигом 16 pt, как в 13.4.1; родная линия идёт на всю ширину
    OWPhoneMark(OWPhoneLines);
    return NO;
}
%end
%end

// Строки карточки контакта, которых не было в 13.4.1: «Contact Photo & Poster» (общий профиль), Game Center,
// списки и группы, формат имени, грамматика обращения. Страницы постеров тоже не открываются
static BOOL OWModernGroup(id group) {
    NSString *name = NSStringFromClass([group class]);
    for (NSString *part in @[@"SharedProfile", @"NamePicking", @"GameCenter", @"ContactContainer",
                             @"GroupMembership", @"AddressingGrammar", @"Poster"])
        if ([name containsString:part]) return YES;
    return NO;
}

static NSArray *OWFilterGroups(NSArray *groups) {
    if (![groups isKindOfClass:NSArray.class]) return groups;
    NSMutableArray *kept = [NSMutableArray arrayWithCapacity:groups.count];
    for (id group in groups) {
        if (OWModernGroup(group)) {
            OWPhoneMark(OWPhoneRows);
            continue;
        }
        [kept addObject:group];
    }
    return kept.count == groups.count ? groups : kept;
}

static BOOL OWPosterName(UIViewController *controller, int depth) {
    if (!controller || depth > 4) return NO;
    NSString *name = NSStringFromClass(controller.class);
    if ([name containsString:@"Poster"] || [name containsString:@"MeCardSharing"]) return YES;
    if ([controller isKindOfClass:UINavigationController.class])
        for (UIViewController *child in ((UINavigationController *)controller).viewControllers)
            if (OWPosterName(child, depth + 1)) return YES;
    for (UIViewController *child in controller.childViewControllers)
        if (OWPosterName(child, depth + 1)) return YES;
    return NO;
}

static BOOL OWPosterController(UIViewController *controller) {
    if (!OWPosterName(controller, 0)) return NO;
    OWPhoneMark(OWPhonePoster);
    return YES;
}

// Линии границ разделов карточки — на всю ширину, как в 13.4.1
static void OWSectionLines(UITableView *table) {
    static const NSInteger kTag = 0x0F15;
    if (table.numberOfSections > 40) return;
    CGFloat line = 1.0 / UIScreen.mainScreen.scale;
    NSMutableArray *edges = [NSMutableArray array];
    for (NSInteger section = 0; section < table.numberOfSections; section++) {
        NSInteger rows = [table numberOfRowsInSection:section];
        if (rows < 1) continue;
        CGRect first = [table rectForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:section]];
        CGRect last = [table rectForRowAtIndexPath:[NSIndexPath indexPathForRow:rows - 1 inSection:section]];
        [edges addObject:@(first.origin.y)];
        [edges addObject:@(CGRectGetMaxY(last) - line)];
    }
    // свои линии на всю ширину убраны: какие линии рисуются и какой длины, решает код карточки по типу группы
    [edges removeAllObjects];
    NSMutableArray *views = [NSMutableArray array];
    for (UIView *view in table.subviews)
        if (view.tag == kTag) [views addObject:view];
    // лишние перестраиваются только при смене числа разделов, чтобы не вызывать новую раскладку
    while (views.count > edges.count) {
        [views.lastObject removeFromSuperview];
        [views removeLastObject];
    }
    while (views.count < edges.count) {
        UIView *view = [UIView new];
        view.tag = kTag;
        view.userInteractionEnabled = NO;
        view.backgroundColor = UIColor.separatorColor;
        [table addSubview:view];
        [views addObject:view];
    }
    for (NSUInteger i = 0; i < edges.count; i++) {
        CGRect frame = CGRectMake(0, [edges[i] doubleValue], table.bounds.size.width, line);
        if (!CGRectEqualToRect(((UIView *)views[i]).frame, frame)) ((UIView *)views[i]).frame = frame;
    }
    OWPhoneMark(OWPhoneLines);
}

// закреплённая шапка при прокрутке: iOS 17 кладёт под неё градиент и размытие; в 13.4.1 их нет
static void OWKillHeaderBackdrop(UIView *view, UIView *except, int depth) {
    if (!view) return;
    for (UIView *sub in view.subviews) {
        if (sub == except) continue;
        NSString *name = NSStringFromClass(sub.class);
        if ([name containsString:@"Action"] || [name containsString:@"Button"] || [name containsString:@"Photo"]
            || [name containsString:@"Bar"]) continue;
        if (!sub.hidden && ([sub isKindOfClass:UIVisualEffectView.class] || [sub.layer isKindOfClass:CAGradientLayer.class])) {
            sub.hidden = YES;
            OWPhoneMark(OWPhoneHeader);
            continue;
        }
        for (CALayer *layer in sub.layer.sublayers)
            if ([layer isKindOfClass:CAGradientLayer.class] && !layer.hidden) { layer.hidden = YES; OWPhoneMark(OWPhoneHeader); }
        if (depth > 0) OWKillHeaderBackdrop(sub, except, depth - 1);
    }
}

// нижний край видимых подписей и кнопок шапки (в координатах шапки)
static CGFloat OWContentBottom(UIView *root, UIView *view, int depth) {
    CGFloat bottom = 0;
    for (UIView *sub in view.subviews) {
        if (sub.hidden || sub.alpha < 0.01) continue;
        NSString *name = NSStringFromClass(sub.class);
        if ([name containsString:@"Poster"] || [name containsString:@"Gradient"] || [name containsString:@"Background"]) continue;
        BOOL leaf = sub.subviews.count == 0 || [sub isKindOfClass:UILabel.class] || [sub isKindOfClass:UIControl.class];
        if (leaf && sub.bounds.size.height > 1) bottom = MAX(bottom, CGRectGetMaxY([root convertRect:sub.bounds fromView:sub]));
        else if (depth > 0) bottom = MAX(bottom, OWContentBottom(root, sub, depth - 1));
    }
    return bottom;
}

// у круглой заглушки с буквой в 13.4.1 один цвет, без градиента
static void OWFlatAvatar(UIView *view, int depth) {
    static char kFlat;
    NSString *name = NSStringFromClass(view.class);
    if ([name containsString:@"Avatar"] || [name containsString:@"Monogram"]) {
        NSMutableArray *queue = [NSMutableArray arrayWithObject:view.layer];
        while (queue.count) {
            CALayer *layer = queue.firstObject;
            [queue removeObjectAtIndex:0];
            if ([layer isKindOfClass:CAGradientLayer.class] && !objc_getAssociatedObject(layer, &kFlat)) {
                CAGradientLayer *gradient = (CAGradientLayer *)layer;
                NSArray *colors = gradient.colors;
                if (colors.count >= 2) {
                    CGColorRef first = (__bridge CGColorRef)colors.firstObject, last = (__bridge CGColorRef)colors.lastObject;
                    const CGFloat *a = CGColorGetComponents(first), *b = CGColorGetComponents(last);
                    if (CGColorGetNumberOfComponents(first) == CGColorGetNumberOfComponents(last) && CGColorGetNumberOfComponents(first) >= 2) {
                        size_t n = CGColorGetNumberOfComponents(first);
                        CGFloat mix[5] = {0};
                        for (size_t i = 0; i < n && i < 5; i++) mix[i] = (a[i] + b[i]) / 2;
                        CGColorRef flat = CGColorCreate(CGColorGetColorSpace(first), mix);
                        if (flat) {
                            gradient.colors = @[(__bridge id)flat, (__bridge id)flat];
                            CGColorRelease(flat);
                            OWPhoneMark(OWPhoneHeader);
                        }
                    }
                }
                objc_setAssociatedObject(layer, &kFlat, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            for (CALayer *sub in layer.sublayers) [queue addObject:sub];
        }
    }
    if (depth > 0) for (UIView *sub in view.subviews) OWFlatAvatar(sub, depth - 1);
}

// пустая полоса под кнопками шапки и фон под последней строкой — в цвет плашек
static void OWCardFit(UITableView *tv) {
    static char kFill, kHeight;
    UIView *header = tv.tableHeaderView;
    if (header && header.bounds.size.height > 0) {
        OWFlatAvatar(header, 6);
        CGFloat bottom = OWContentBottom(header, header, 6);
        CGFloat want = bottom + 8;
        NSNumber *done = objc_getAssociatedObject(header, &kHeight);
        if (bottom > 40 && header.bounds.size.height > want + 6 && (!done || fabs(done.doubleValue - want) > 1)) {
            CGRect frame = header.frame;
            frame.size.height = want;
            header.frame = frame;
            tv.tableHeaderView = header;
            objc_setAssociatedObject(header, &kHeight, @(want), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            OWPhoneMark(OWPhoneBand);
        }
    }
    UIView *fill = objc_getAssociatedObject(tv, &kFill);
    if (!fill) {
        fill = [UIView new];
        fill.userInteractionEnabled = NO;
        fill.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
        [tv insertSubview:fill atIndex:0];
        objc_setAssociatedObject(tv, &kFill, fill, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGRect frame = CGRectMake(0, tv.contentSize.height, tv.bounds.size.width, 3000);
    if (!CGRectEqualToRect(fill.frame, frame)) fill.frame = frame;
    if (fill.superview != tv) [tv insertSubview:fill atIndex:0];
}

static BOOL OWHasPosterText(UIView *view, int depth);   // определена ниже, нужна здесь (-Werror)

%group OWPhoneCardRows
%hook CNContactContentViewController
- (BOOL)showsSharedProfile { return NO; }
- (CGFloat)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    CGFloat height = %orig;
    UITableViewCell *cell = [table cellForRowAtIndexPath:indexPath];
    if (cell && (cell.hidden || OWHasPosterText(cell.contentView, 5))) return 0.001;
    return height;
}
- (BOOL)showsGroupMembership { return NO; }
- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(long long)section {
    CGFloat height = %orig;
    // между шапкой и первым разделом в 13.4.1 нет чёрной полосы
    if (section == 0) { OWPhoneMark(OWPhoneBand); return 0.001; }
    return height;
}
%end
%hook CNContactView
- (void)layoutSubviews {
    %orig;
    UITableView *tv = (UITableView *)self;
    if (tv.sectionHeaderTopPadding != 0) tv.sectionHeaderTopPadding = 0;
    OWSectionLines(tv);
    OWCardFit(tv);
    OWKillHeaderBackdrop(tv.superview, tv, 5);
}
%end
%hook CNContactContentDisplayViewController
- (CGFloat)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    CGFloat height = %orig;
    UITableViewCell *cell = [table cellForRowAtIndexPath:indexPath];
    if (cell && (cell.hidden || OWHasPosterText(cell.contentView, 5))) return 0.001;
    return height;
}
- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(long long)section {
    CGFloat height = %orig;
    if (section == 0) { OWPhoneMark(OWPhoneBand); return 0.001; }
    return height;
}
%end
%hook CNContactContentUnitaryViewController
- (id)_displayGroupsForKeys:(id)keys {
    return OWFilterGroups(%orig);
}
- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(long long)section {
    CGFloat height = %orig;
    if (section == 0) { OWPhoneMark(OWPhoneBand); return 0.001; }
    return height;
}
%end
%hook UIViewController
- (void)presentViewController:(UIViewController *)controller animated:(BOOL)animated completion:(void (^)(void))completion {
    if (OWPosterController(controller)) return;
    %orig;
}
%end
%hook UINavigationController
- (void)pushViewController:(UIViewController *)controller animated:(BOOL)animated {
    if (OWPosterController(controller)) return;
    %orig;
}
%end
%end

// Экран «Groups» как в 13.4.1: таблица со списком аккаунтов и групп, галочки у выбранных, кнопка Done.
// Данные и выбор — те же объекты CNAccountsAndGroupsDataSource; нет нужных методов — остаётся экран iOS 17
@interface OWGroupsTable : UITableViewController
@property (nonatomic, weak) UIViewController *owner;
@end

@implementation OWGroupsTable
- (NSArray *)sections { return [[(id)self.owner valueForKey:@"dataSource"] valueForKey:@"sections"]; }
- (id)itemAt:(NSIndexPath *)path { return [[self.sections[path.section] valueForKey:@"items"] objectAtIndex:path.row]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table { return self.sections.count; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return [[self.sections[section] valueForKey:@"items"] count];
}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    return [self.sections[section] valueForKey:@"title"];
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"OWGroupsCell"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"OWGroupsCell"];
    id item = [self itemAt:path];
    cell.textLabel.text = [item valueForKey:@"name"];
    cell.indentationLevel = [item valueForKey:@"parentItem"] ? 1 : 0;
    cell.accessoryType = [[item valueForKey:@"selected"] boolValue] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    id item = [self itemAt:path];
    id source = [(id)self.owner valueForKey:@"dataSource"];
    if ([[item valueForKey:@"type"] integerValue] == 0 && [source respondsToSelector:NSSelectorFromString(@"setServerFilterForItem:")]) {
        ((void (*)(id, SEL, id))objc_msgSend)(source, NSSelectorFromString(@"setServerFilterForItem:"), item);
        [self finish];
        return;
    }
    [item setValue:@(![[item valueForKey:@"selected"] boolValue]) forKey:@"selected"];
    if ([source respondsToSelector:NSSelectorFromString(@"updateRootItemSelection")])
        ((void (*)(id, SEL))objc_msgSend)(source, NSSelectorFromString(@"updateRootItemSelection"));
    [table deselectRowAtIndexPath:table.indexPathForSelectedRow animated:YES];
    [table reloadData];
}
- (void)finish {
    id delegate = [(id)self.owner valueForKey:@"delegate"];
    SEL done = NSSelectorFromString(@"accountsAndGroupsViewControllerDidFinish:");
    if ([delegate respondsToSelector:done]) ((void (*)(id, SEL, id))objc_msgSend)(delegate, done, self.owner);
    else [self.owner.presentingViewController dismissViewControllerAnimated:YES completion:nil];
}
@end

static void OWInstallGroups(UIViewController *owner) {
    if (objc_getAssociatedObject(owner, &sPhoneToken)) return;
    id source = [owner respondsToSelector:NSSelectorFromString(@"dataSource")] ? [owner valueForKey:@"dataSource"] : nil;
    if (!source || ![source respondsToSelector:NSSelectorFromString(@"sections")]) return;
    OWGroupsTable *table = [[OWGroupsTable alloc] initWithStyle:UITableViewStyleGrouped];
    table.owner = owner;
    objc_setAssociatedObject(owner, &sPhoneToken, table, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [owner addChildViewController:table];
    table.view.frame = owner.view.bounds;
    table.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [owner.view addSubview:table.view];
    [table didMoveToParentViewController:owner];
    UIView *collection = [owner respondsToSelector:NSSelectorFromString(@"collectionView")] ? [owner valueForKey:@"collectionView"] : nil;
    collection.hidden = YES;
    OWPhoneMark(OWPhoneGroups);
}

%group OWPhoneGroups
%hook CNAccountsAndGroupsViewController
- (void)viewDidLoad {
    %orig;
    OWInstallGroups((UIViewController *)self);
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    UIViewController *owner = (UIViewController *)self;
    OWGroupsTable *table = objc_getAssociatedObject(owner, &sPhoneToken);
    if (!table) return;
    owner.title = @"Groups";
    owner.navigationItem.title = @"Groups";
    UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:table action:@selector(finish)];
    owner.navigationItem.leftBarButtonItems = nil;
    owner.navigationItem.rightBarButtonItems = @[done];
    [table.tableView reloadData];
}
%end
%end

// В 13.4.1 списки контактов назывались группами: «Groups», «Add Group» (английские надписи iOS 17 → прежние)
%group OWPhoneStrings
%hook NSBundle
- (NSString *)localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)table {
    NSString *result = %orig;
    static NSBundle *contactsUI;
    static NSDictionary *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        contactsUI = [NSBundle bundleForClass:NSClassFromString(@"CNContactStyle")];
        names = @{@"Lists": @"Groups", @"Add List": @"Add Group", @"New List": @"New Group",
                  @"Delete List": @"Delete Group", @"Rename List": @"Rename Group", @"List Name": @"Group Name",
                  @"Add to List": @"Add to Group", @"Add to List\u2026": @"Add to Group\u2026",
                  @"Remove from List": @"Remove from Group", @"New List\u2026": @"New Group\u2026",
                  @"Block Caller": @"Block this Caller"};
    });
    if (self != contactsUI) return result;
    NSString *old = names[result];
    if (old) OWPhoneMark(OWPhoneNames);
    return old ?: result;
}
%end
%end

// Значки кнопок вызова. Имена символов в 13.4.1 и 17.4.1 совпадают, но рисунок и размер другие: берётся
// рисунок из набора символов самой iOS 13.4.1, стиль LargeTitle (34 pt) и средний масштаб
static NSString *const kOWGlyphs13 = @"/var/jb/Library/OldWallpaper15/Status/Glyphs13.bundle";
static int sCallGlyphDepth;

@interface UIImage (OWTelephony)
+ (NSString *)systemImageNameForSymbolType:(long long)type;
@end

static UIImage *OWCallGlyph(long long type) {
    if (sCallGlyphDepth <= 0 || ![UIImage respondsToSelector:@selector(systemImageNameForSymbolType:)]) return nil;
    NSString *name = [UIImage systemImageNameForSymbolType:type];
    NSBundle *bundle = [NSBundle bundleWithPath:kOWGlyphs13];
    if (!name.length || !bundle) return nil;
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:34
        weight:UIImageSymbolWeightRegular scale:UIImageSymbolScaleMedium];
    UIImage *image = [UIImage imageNamed:name inBundle:bundle withConfiguration:config];
    if (image) OWCallMark(OWCallGlyphs);
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

%group OWCallGlyphImages

%hook PHAudioCallControlsViewController
- (id)imageForControlType:(unsigned long long)type {
    sCallGlyphDepth++;
    id image = %orig;
    sCallGlyphDepth--;
    return image;
}
%end

%hook UIImage
+ (id)tpHierarchicalImageForSymbolType:(long long)type pointSize:(double)size {
    return OWCallGlyph(type) ?: %orig;
}
+ (id)tpHierarchicalImageForSymbolType:(long long)type pointSize:(double)size scale:(long long)scale {
    return OWCallGlyph(type) ?: %orig;
}
%end

%end

// Значок вкладки «Клавиши»: в 13.4.1 это своя картинка приложения (tabbar_keypad), в 17 — символ из точек
static NSString *const kOWTabKeypad = @"/var/jb/Library/OldWallpaper15/Phone/tabbar_keypad@2x.png";

%group OWPhoneKeypadIcon
%hook DialerController
+ (UIImage *)tabBarIconImage {
    UIImage *image = [UIImage imageWithContentsOfFile:kOWTabKeypad];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] ?: %orig;
}
%end
%end

// Остальные значки вкладок тоже из 13.4.1: Избранное, Недавние, Контакты, Клавиши, Голосовая почта (по порядку,
// как в обеих версиях). Сам рисунок берётся из прошивки при сборке; нет файла — остаётся системный значок
static UIImage *OWTabImage(NSString *name) {
    NSString *path = [NSString stringWithFormat:@"/var/jb/Library/OldWallpaper15/Phone/%@@2x.png", name];
    UIImage *image = [UIImage imageWithContentsOfFile:path];
    return image ? [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] : nil;
}

static void OWApplyTabIcons(UITabBarController *controller) {
    NSArray *items = controller.tabBar.items;
    if (items.count != 5) return;
    NSArray *names = @[@[@"UITabBarFavoritesTemplate"], @[@"UITabBarHistoryTemplate", @"UITabBarRecentsTemplate"],
                       @[@"UITabBarContactsTemplate"], @[@"tabbar_keypad"], @[@"tabbar_voicemail"]];
    for (NSUInteger i = 0; i < 5; i++) {
        UIImage *image = nil;
        for (NSString *name in names[i]) if ((image = OWTabImage(name))) break;
        if (!image) continue;
        UITabBarItem *item = items[i];
        item.image = image;
        item.selectedImage = image;
        item.landscapeImagePhone = nil;
        OWPhoneMark(OWPhoneTabs);
    }
}

%group OWPhoneTabIcons
%hook UITabBarController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    OWApplyTabIcons(self);
}
- (void)setViewControllers:(NSArray *)controllers animated:(BOOL)animated {
    %orig;
    OWApplyTabIcons(self);
}
%end
%end

// «Недавние»: в iOS 17.4.1 оставлены обе версии списка. По этому признаку берётся прежняя ячейка
// (MPLegacyRecentsTableViewCell) и прежняя сборка данных; значков-аватарок в 13.4.1 не было
static NSString *const kOWRecentsPending = @"OWRecentsPending199";

%group OWPhoneRecentsStyle
%hook TUFeatureFlags
- (BOOL)phoneRecentsEnabled {
    OWPhoneMark(OWPhoneRecents);
    return NO;
}
- (BOOL)phoneRecentsAvatarsEnabled {
    return NO;
}
%end
%end

// страховка: три запуска подряд короче десяти секунд — список остаётся системным
static void OWRecentsStart(void) {
    if (![NSClassFromString(@"TUFeatureFlags") instancesRespondToSelector:NSSelectorFromString(@"phoneRecentsEnabled")] ||
        !NSClassFromString(@"MPLegacyRecentsTableViewCell")) return;
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    NSInteger pending = [store integerForKey:kOWRecentsPending];
    if (pending >= 3) {
        // один запуск остаётся системным, затем счётчик обнуляется: короткий запуск — не поломка
        OWPhoneMark(OWPhoneRecentsOff);
        [store setInteger:0 forKey:kOWRecentsPending];
        [store synchronize];
        return;
    }
    [store setInteger:pending + 1 forKey:kOWRecentsPending];
    [store synchronize];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [NSUserDefaults.standardUserDefaults setInteger:0 forKey:kOWRecentsPending];
    });
    %init(OWPhoneRecentsStyle);
}

// Отладочный снимок экрана: удержание тремя пальцами (1 с) копирует в буфер список элементов —
// классы, размеры, цвета и шрифты. Тексты, имена и номера в него не попадают
@interface OWSnapshot : NSObject <UIGestureRecognizerDelegate>
@end

static NSString *OWColorText(UIColor *color, UITraitCollection *traits) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!color || ![[color resolvedColorWithTraitCollection:traits] getRed:&r green:&g blue:&b alpha:&a] || a == 0) return nil;
    return [NSString stringWithFormat:@"%.0f,%.0f,%.0f,%.2f", r * 255, g * 255, b * 255, a];
}

static void OWSnapshotView(UIView *view, NSInteger depth, NSMutableString *out) {
    if (out.length > 60000 || depth > 40) return;
    CGRect r = [view convertRect:view.bounds toView:nil];
    [out appendFormat:@"%*s%@ %.1f %.1f %.1fx%.1f", (int)depth, "", NSStringFromClass(view.class),
        r.origin.x, r.origin.y, r.size.width, r.size.height];
    NSString *back = OWColorText(view.backgroundColor, view.traitCollection);
    if (back) [out appendFormat:@" bg=%@", back];
    if (view.layer.cornerRadius > 0) [out appendFormat:@" r=%.1f", view.layer.cornerRadius];
    if (view.alpha < 1) [out appendFormat:@" a=%.2f", view.alpha];
    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        [out appendFormat:@" font=%@/%.1f color=%@", label.font.fontName, label.font.pointSize,
            OWColorText(label.textColor, view.traitCollection)];
    }
    if (view.hidden) {
        [out appendString:@" hidden\n"];
        return;
    }
    [out appendString:@"\n"];
    for (UIView *child in view.subviews) OWSnapshotView(child, depth + 1, out);
}

@implementation OWSnapshot
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
        shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}
- (void)held:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan || ![gesture.view isKindOfClass:UIWindow.class]) return;
    UIWindow *window = (UIWindow *)gesture.view;
    NSMutableString *out = [NSMutableString stringWithFormat:@"OW snapshot %@ flags=%llu/%llu\n",
        NSBundle.mainBundle.bundleIdentifier, sPhoneFlags, sCallFlags];
    OWSnapshotView(window, 0, out);
    UIPasteboard.generalPasteboard.string = out;
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
}
@end

static void OWSnapshotStart(void) {
    static OWSnapshot *target;
    target = [OWSnapshot new];
    [NSNotificationCenter.defaultCenter addObserverForName:UIWindowDidBecomeVisibleNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
        UIWindow *window = note.object;
        if (![window isKindOfClass:UIWindow.class]) return;
        for (UIGestureRecognizer *gesture in window.gestureRecognizers)
            if ([gesture.delegate isKindOfClass:OWSnapshot.class]) return;
        UILongPressGestureRecognizer *held =
            [[UILongPressGestureRecognizer alloc] initWithTarget:target action:@selector(held:)];
        held.numberOfTouchesRequired = 3;
        held.minimumPressDuration = 1.0;
        held.cancelsTouchesInView = NO;
        held.delegate = target;
        [window addGestureRecognizer:held];
    }];
}


// Фон экрана звонка. В 13.4.1 за интерфейсом вызова видны размытые обои; iOS 17 рисует вместо них
// цветной градиент. Ставим под интерфейс обои твика (на заблокированном экране — «Lock», иначе —
// «Home») с тёмным размытием и прячем полноэкранный градиент. Размытие — стиль Dark; точные
// параметры из прошивки 13.4.1 взять не удалось: код этого экрана лежит в приложении, а не в кэше.
static UIImage *OWCallWallpaper(void) {
    NSString *key = UIApplication.sharedApplication.protectedDataAvailable ? @"Home" : @"Lock";
    // как и сами обои: в тёмной теме берётся тёмный вариант
    // экран звонка сам всегда тёмный, поэтому его оформление ничего не говорит о теме системы:
    // смотрим на системную настройку (она меняется и при смене темы по расписанию)
    id style = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("OW15Style"), CFSTR("com.apple.InCallService")));
    if (![style isKindOfClass:NSString.class])
        style = CFBridgingRelease(CFPreferencesCopyValue(CFSTR("AppleInterfaceStyle"), kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost));
    BOOL dark = [style isKindOfClass:NSString.class] && ([style isEqualToString:@"Dark"] || [style isEqualToString:@"dark"]);
    NSArray *names = dark ? @[[key stringByAppendingString:@"Dark"], key, @"Lock", @"Home"] : @[key, @"Lock", @"Home"];
    for (NSString *name in names) {
        NSData *data = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)[@"OW15" stringByAppendingString:name], CFSTR("com.apple.InCallService")));
        if (![data isKindOfClass:NSData.class])
            data = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)name, CFSTR("com.local.oldwallpaper15.call")));
        if ([data isKindOfClass:NSData.class]) {
            UIImage *image = [UIImage imageWithData:data];
            if (image) { OWCallMark(OWCallImage); return image; }
        }
    }
    return nil;
}

static void OWCallHideGradients(UIView *root, UIView *keep, CGSize size, int depth) {
    for (UIView *view in root.subviews) {
        if (view == keep) continue;
        NSString *name = NSStringFromClass(view.class);
        BOOL big = view.bounds.size.width >= size.width * 0.9 && view.bounds.size.height >= size.height * 0.9;
        // iOS 17.4.1: фон рисуют PHBackgroundGradientBlurView (дочерний экран PHAudioCallBackgroundGradientViewController)
        // и PHContactWallpaperSensitiveBlurView (обои контакта)
        if ([name containsString:@"BackgroundGradient"] || [name containsString:@"WallpaperSensitive"]) view.hidden = YES;
        else if (big && ([name containsString:@"Gradient"] || [name containsString:@"Background"] || [name containsString:@"Wallpaper"]
                         || [name containsString:@"Poster"] || [name containsString:@"Backdrop"])) view.hidden = YES;
        else if (depth > 0) OWCallHideGradients(view, keep, size, depth - 1);
    }
}

static void OWCallBackdropView(UIView *root) {
    OWCallMark(OWCallLayout);
    if (!root || root.bounds.size.width < 100) { OWCallMark(OWCallTiny); return; }
    UIImageView *backdrop = (UIImageView *)[root viewWithTag:0x0F17];
    if (!backdrop) {
        UIImage *image = OWCallWallpaper();
        if (!image) { OWCallMark(OWCallNoImage); return; }
        backdrop = [[UIImageView alloc] initWithImage:image];
        backdrop.tag = 0x0F17;
        backdrop.contentMode = UIViewContentModeScaleAspectFill;
        backdrop.clipsToBounds = YES;
        backdrop.userInteractionEnabled = NO;
        UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
        blur.frame = backdrop.bounds;
        blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [backdrop addSubview:blur];
        [root insertSubview:backdrop atIndex:0];
        OWCallMark(OWCallBackdropBuilt);
    }
    if (!CGRectEqualToRect(backdrop.frame, root.bounds)) backdrop.frame = root.bounds;
    if (root.subviews.firstObject != backdrop) [root sendSubviewToBack:backdrop];
    OWCallHideGradients(root, backdrop, root.bounds.size, 10);
}

static void OWCallBackdrop(UIViewController *controller) {
    OWCallBackdropView(controller.view);
}

%group OWCallBackground
%hook PHAudioCallViewController
- (void)viewDidLayoutSubviews {
    %orig;
    OWCallBackdrop((UIViewController *)self);
    // кнопки info («i») справа вверху в 13.4.1 нет
    UIView *info = [(id)self valueForKey:@"_callDetailsViewButton"];
    if ([info isKindOfClass:UIView.class]) { info.hidden = YES; info.alpha = 0; info.userInteractionEnabled = NO; }
}
%end
// любой экран звонка (классы PH*, CNK*) на весь экран: хук на конкретный класс не срабатывал
%hook UIViewController
// «Контакты» во время звонка: как в 13.4.1 список открывается на весь экран, а не листом iOS 17
- (void)presentViewController:(UIViewController *)controller animated:(BOOL)animated completion:(void (^)(void))completion {
    UIViewController *top = [controller isKindOfClass:UINavigationController.class] ? ((UINavigationController *)controller).topViewController : controller;
    NSString *cn = NSStringFromClass(top.class);
    if ([cn containsString:@"ContactPicker"] || [cn containsString:@"CNContactList"] || [cn containsString:@"CNContactNavigation"])
        controller.modalPresentationStyle = UIModalPresentationFullScreen;
    %orig(controller, animated, completion);
}
- (void)viewDidLayoutSubviews {
    %orig;
    NSString *name = NSStringFromClass(self.class);
    if (([name hasPrefix:@"PH"] || [name hasPrefix:@"CNK"]) && self.isViewLoaded
        && self.view.bounds.size.width >= UIScreen.mainScreen.bounds.size.width * 0.9
        && self.view.bounds.size.height >= UIScreen.mainScreen.bounds.size.height * 0.5)
        OWCallBackdropView(self.view);
}
%end
// числовые коды действий нижней панели входящего вызова (PHBottomBarActionType) заранее неизвестны: берутся из самой
// панели — у PHBottomBarButtonConfiguration с нужным действием заголовок «Remind Me» / «Message» / «Voicemail»
static long long sOWActRemind = -1, sOWActMessage = -1, sOWActVoicemail = -1;
static BOOL sOWActDone;

static void OWResolveBarActions(void) {
    if (sOWActDone) return;
    sOWActDone = YES;
    Class cfg = NSClassFromString(@"PHBottomBarButtonConfiguration");
    if (!cfg) return;
    NSBundle *bundle = NSBundle.mainBundle;
    NSString *remind = [bundle localizedStringForKey:@"CALL_BACK_LATER" value:@"Remind Me" table:@"BottomBar"];
    NSString *message = [bundle localizedStringForKey:@"SEND_MESSAGE" value:@"Message" table:@"BottomBar"];
    NSString *voicemail = [bundle localizedStringForKey:@"VOICEMAIL" value:@"Voicemail" table:@"BottomBar"];
    for (long long n = 0; n < 64; n++) {
        @try {
            id config = ((id (*)(id, SEL, long long))objc_msgSend)([cfg alloc], NSSelectorFromString(@"initWithAction:"), n);
            id title = [config respondsToSelector:NSSelectorFromString(@"title")] ? [config valueForKey:@"title"] : nil;
            if (![title isKindOfClass:NSString.class]) continue;
            if (sOWActRemind < 0 && [title caseInsensitiveCompare:remind] == NSOrderedSame) sOWActRemind = n;
            else if (sOWActMessage < 0 && [title caseInsensitiveCompare:message] == NSOrderedSame) sOWActMessage = n;
            else if (sOWActVoicemail < 0 && [title caseInsensitiveCompare:voicemail] == NSOrderedSame) sOWActVoicemail = n;
        } @catch (NSException *exception) {
        }
    }
}

// входящий вызов как в 13.4.1: всегда две кнопки «Remind Me» и «Message» над «Decline»/«Accept» (и над «slide to answer»
// на заблокированном экране); в 17.4.1 вместо «Remind Me» подставляется «Voicemail», пока недоступно «declineAndRemind»
%hook PHBottomBar
- (BOOL)declineAndRemindIsAvailable { return YES; }
- (BOOL)declineAndMessageIsAvailable { return YES; }
- (void)setDeclineAndRemindIsAvailable:(BOOL)available { %orig(YES); }
- (void)setDeclineAndMessageIsAvailable:(BOOL)available { %orig(YES); }
%end
// верхний ряд: слева «Remind Me» (было «Message»), справа «Message» (было «Voicemail»); сама кнопка и действие
// берутся от настоящих «Remind Me» и «Message», значит и работают как в 13.4.1
%hook PHBottomBarSupplementalButton
- (id)initWithAction:(long long)action {
    OWResolveBarActions();
    if (sOWActRemind >= 0 && sOWActMessage >= 0 && sOWActVoicemail >= 0) {
        if (action == sOWActMessage) action = sOWActRemind;
        else if (action == sOWActVoicemail) action = sOWActMessage;
    }
    return %orig(action);
}
%end
// корневой вид экрана вызова: туда iOS 17.4.1 кладёт и градиент, и обои контакта
%hook PHInCallRootView
- (void)layoutSubviews {
    %orig;
    OWCallBackdropView((UIView *)self);
}
%end
%end

static void OWCallStart(void) {
    notify_register_check(kOWCallState, &sCallToken);
    sCallFlags = 0;
    OWCallMark(OWCallLoaded);
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    // страховка: два запуска подряд короче двух секунд — один запуск экран вызова остаётся системным
    NSInteger pending = [store integerForKey:kOWCallPending];
    if (pending >= 2) {
        // этот запуск остаётся системным, но счётчик сбрасывается: иначе старый экран звонка пропал бы
        // насовсем после двух коротких звонков подряд (отклонённых или пропущенных)
        OWCallMark(OWCallOff);
        [store setInteger:0 forKey:kOWCallPending];
        [store synchronize];
        return;
    }
    dlopen("/System/Library/PrivateFrameworks/ConversationKit.framework/ConversationKit", RTLD_NOW);
    if (![NSClassFromString(@"CNKFeatures") instancesRespondToSelector:NSSelectorFromString(@"isButtonLayoutEnabled")]) return;
    OWCallMark(OWCallClass);
    [store setInteger:pending + 1 forKey:kOWCallPending];
    [store synchronize];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [NSUserDefaults.standardUserDefaults setInteger:0 forKey:kOWCallPending];
    });
    %init(OWInCall);
    if (NSClassFromString(@"PHAudioCallViewController")) { OWCallMark(OWCallVC); %init(OWCallBackground); }
    if (NSClassFromString(@"PHAudioCallControlsViewController") &&
        [UIImage respondsToSelector:NSSelectorFromString(@"tpHierarchicalImageForSymbolType:pointSize:")])
        %init(OWCallGlyphImages);
}


// Верхняя панель «Recents» как в 13.4.1: «Edit» справа, под заголовком линия на всю ширину.
// Переключатель All/Missed остаётся системным. Экран узнаётся по двухсегментному переключателю
// в заголовке навигации.
static BOOL OWIsRecents(UIViewController *controller) {
    if (!controller.isViewLoaded || controller.navigationController.topViewController != controller) return NO;
    UIView *title = controller.navigationItem.titleView;
    return [title isKindOfClass:UISegmentedControl.class] && ((UISegmentedControl *)title).numberOfSegments == 2;
}

// В iOS 17 «Edit» открывает меню («Set Up Name & Photo» / «Select»); в 13.4.1 нажатие сразу включает
// режим правки. Кнопка заменяется обычной, которая выполняет пункт «Select».
@interface OWEditProxy : NSObject
@property (nonatomic, strong) UIAction *action;
@end

@implementation OWEditProxy
- (void)tap:(id)sender {
    for (NSString *name in @[@"performWithSender:target:", @"_performWithSender:target:"]) {
        SEL sel = NSSelectorFromString(name);
        if ([self.action respondsToSelector:sel]) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(self.action, sel, sender, nil);
            return;
        }
    }
}
@end

static char sEditProxyKey;

static void OWCollectActions(UIMenuElement *element, NSMutableArray *out) {
    if ([element isKindOfClass:UIAction.class]) [out addObject:element];
    else if ([element isKindOfClass:UIMenu.class]) for (UIMenuElement *child in ((UIMenu *)element).children) OWCollectActions(child, out);
}

static BOOL OWIsDoneItem(UIBarButtonItem *item) {
    if (item.style == UIBarButtonItemStyleDone) return YES;
    SEL system = NSSelectorFromString(@"systemItem");
    if ([item respondsToSelector:system] && ((long long (*)(id, SEL))objc_msgSend)(item, system) == UIBarButtonSystemItemDone) return YES;
    return NO;
}

static BOOL OWBarBusy;

// Кнопки панели правятся в момент смены, а не при показе экрана: iOS 17 заменяет их сама при входе в
// режим правки и при выходе из него
static void OWFixBar(UINavigationItem *item) {
    if (OWBarBusy || YES) return; // заменено перехватом MPRecentsTableViewController (OWRecentsNavFix)
    UIView *title = item.titleView;
    if (![title isKindOfClass:UISegmentedControl.class] || ((UISegmentedControl *)title).numberOfSegments != 2) return;
    OWBarBusy = YES;
    UIBarButtonItem *left = item.leftBarButtonItem;
    if (left && !item.rightBarButtonItem) {
        item.leftBarButtonItem = nil;
        item.rightBarButtonItem = left;
    }
    UIBarButtonItem *edit = item.rightBarButtonItem;
    if (edit.menu && !objc_getAssociatedObject(edit, &sEditProxyKey)) {
        NSMutableArray *actions = [NSMutableArray array];
        OWCollectActions(edit.menu, actions);
        if (actions.count) {
            OWEditProxy *proxy = [OWEditProxy new];
            proxy.action = actions.lastObject;
            UIBarButtonItem *plain = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemEdit target:proxy action:@selector(tap:)];
            objc_setAssociatedObject(plain, &sEditProxyKey, proxy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            item.rightBarButtonItem = plain;
        }
    }
    // режим правки: в 13.4.1 слева «Clear», справа «Done»
    UIBarButtonItem *l = item.leftBarButtonItem, *r = item.rightBarButtonItem;
    if (l && r && OWIsDoneItem(l) && !OWIsDoneItem(r)) {
        item.leftBarButtonItem = r;
        item.rightBarButtonItem = l;
    }
    OWBarBusy = NO;
}

%group OWPhoneRecentsItems
%hook UINavigationItem
- (void)setLeftBarButtonItem:(UIBarButtonItem *)item animated:(BOOL)animated {
    %orig;
    OWFixBar(self);
}
- (void)setLeftBarButtonItems:(NSArray *)items animated:(BOOL)animated {
    %orig;
    OWFixBar(self);
}
- (void)setRightBarButtonItem:(UIBarButtonItem *)item animated:(BOOL)animated {
    %orig;
    OWFixBar(self);
}
- (void)setRightBarButtonItems:(NSArray *)items animated:(BOOL)animated {
    %orig;
    OWFixBar(self);
}
- (void)setTitleView:(UIView *)view {
    %orig;
    OWFixBar(self);
}
%end
%end

static void OWRecentsBar(UIViewController *controller) {
    if (!OWIsRecents(controller)) return;
    OWFixBar(controller.navigationItem);
    SEL getter = NSSelectorFromString(@"tableView");
    if (![controller respondsToSelector:getter]) return;
    UITableView *table = ((UITableView *(*)(id, SEL))objc_msgSend)(controller, getter);
    if (![table isKindOfClass:UITableView.class] || table.numberOfSections < 1 || [table numberOfRowsInSection:0] < 1) return;
    // линию над первой строкой, которую рисовал твик, убрали: остаётся родная (в нижней части шапки)
    UIView *line = [table viewWithTag:0x0F16];
    if (line) [line removeFromSuperview];
}

%group OWPhoneRecentsBar
%hook UIViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    OWRecentsBar(self);
}
- (void)viewDidLayoutSubviews {
    %orig;
    OWRecentsBar(self);
}
%end
%end

// «Recents» как в 13.4.1: справа «Edit» сразу включает режим правки; в режиме правки слева «Clear»,
// справа «Done». В iOS 17.4.1 те же методы (setNavigationItemsForEditing:animated:, clearButtonItem,
// doneButtonItem) есть у MPRecentsTableViewController, но вместо «Edit» ставится меню профиля.
@interface OWEditTarget : NSObject
@property (nonatomic, weak) UIViewController *controller;
@end

@implementation OWEditTarget
- (void)edit:(id)sender {
    [self.controller setEditing:YES animated:YES];
}
@end

static char sOWEditTargetKey, sOWEditButtonKey;

static id OWAsk(id target, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    return [target respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(target, sel) : nil;
}

static void OWRecentsItems(UIViewController *controller, BOOL editing) {
    if (!controller.isViewLoaded) return;
    UINavigationItem *item = controller.navigationItem;
    if (editing) {
        UIBarButtonItem *clear = OWAsk(controller, @"clearButtonItem");
        UIBarButtonItem *done = OWAsk(controller, @"doneButtonItem");
        if (clear && item.leftBarButtonItem != clear) item.leftBarButtonItem = clear;
        if (done && item.rightBarButtonItem != done) item.rightBarButtonItem = done;
    } else {
        UIBarButtonItem *edit = objc_getAssociatedObject(controller, &sOWEditButtonKey);
        if (!edit) {
            OWEditTarget *target = [OWEditTarget new];
            target.controller = controller;
            edit = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemEdit target:target action:@selector(edit:)];
            objc_setAssociatedObject(controller, &sOWEditTargetKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(controller, &sOWEditButtonKey, edit, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (item.rightBarButtonItem != edit) item.rightBarButtonItem = edit;
        if (item.leftBarButtonItem) item.leftBarButtonItem = nil;
    }
    OWPhoneMark(OWPhoneRecentsNav);
}

%group OWRecentsNavFix
%hook MPRecentsTableViewController
- (void)setNavigationItemsForEditing:(BOOL)editing animated:(BOOL)animated {
    %orig;
    OWRecentsItems((UIViewController *)self, editing);
}
- (void)updateNavigationItemsForEditing {
    %orig;
    OWRecentsItems((UIViewController *)self, ((UIViewController *)self).isEditing);
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    OWRecentsItems((UIViewController *)self, ((UIViewController *)self).isEditing);
}
%end
%end

// Карточка контакта: кнопки сверху без овальных плашек (в 12 и 13 — синяя стрелка с названием
// прошлого экрана и синее «Edit»), без постера и цветной полосы под ним
%group OWPhoneNavItems
%hook CNContactContentNavigationItemUpdater
- (void)applyPlatterStyleToBarButtonItems:(id)items navItemController:(id)controller isEditing:(BOOL)editing {
    OWPhoneMark(OWPhonePods);
}
- (id)buttonPlatterImage {
    return nil;
}
// плашки включаются параметром shouldUsePlatterStyle: в 13.4.1 их нет
- (void)updateDisplayNavigationItemsForController:(id)controller mode:(NSInteger)mode actionTarget:(id)target allowsEditing:(BOOL)allowsEditing editButtonEnabled:(BOOL)enabled isInSheet:(BOOL)sheet isShowingNavBar:(BOOL)navBar shouldShowBackButton:(BOOL)back shouldUsePlatterStyle:(BOOL)platter platterBackBarButtonItem:(id)item animated:(BOOL)animated {
    OWPhoneMark(OWPhonePods);
    %orig(controller, mode, target, allowsEditing, enabled, sheet, navBar, back, NO, item, animated);
}
- (void)updateDisplayNavigationItemsForController:(id)controller mode:(NSInteger)mode actionTarget:(id)target allowsEditing:(BOOL)allowsEditing editRequiresAuthorization:(BOOL)authorization isInSheet:(BOOL)sheet isShowingNavBar:(BOOL)navBar shouldShowBackButton:(BOOL)back shouldUsePlatterStyle:(BOOL)platter platterBackBarButtonItem:(id)item animated:(BOOL)animated {
    OWPhoneMark(OWPhonePods);
    %orig(controller, mode, target, allowsEditing, authorization, sheet, navBar, back, NO, item, animated);
}
- (void)updateEditingNavigationItemForController:(id)controller actionTarget:(id)target isInSheet:(BOOL)sheet isShowingNavBar:(BOOL)navBar shouldUsePlatterStyle:(BOOL)platter customEditButtonTitle:(id)title hasChanges:(BOOL)changes animated:(BOOL)animated {
    %orig(controller, target, sheet, navBar, NO, title, changes, animated);
}
- (void)updateEditingNavigationItemForController:(id)controller actionTarget:(id)target isInSheet:(BOOL)sheet isShowingNavBar:(BOOL)navBar shouldUsePlatterStyle:(BOOL)platter isUpdatingContact:(BOOL)updating hasChanges:(BOOL)changes animated:(BOOL)animated {
    %orig(controller, target, sheet, navBar, NO, updating, changes, animated);
}
%end
%end

%group OWPhonePlatter
%hook CNContactViewController
- (BOOL)displayNavigationButtonsShouldUsePlatterStyle {
    OWPhoneMark(OWPhonePods);
    return NO;
}
// своя кнопка «назад» на плашке; без неё остаётся обычная стрелка с названием предыдущего экрана
- (id)platterBackBarButtonItem {
    OWPhoneMark(OWPhonePods);
    return nil;
}
%end
%hook CNContactContentNavigationItemUpdater
- (void)updateBackButtonForPlatterStyleForController:(id)controller mode:(NSInteger)mode platterBackBarButtonItem:(id)item animated:(BOOL)animated {
    OWPhoneMark(OWPhonePods);
}
%end
%hook CNContactHeaderEditView
- (BOOL)shouldShowPoster {
    return NO;
}
// нажатие на фото и на «add photo» в iOS 17 открывает редактор постера; в 13.4.1 открывается обычный выбор фото
// (в 17.4.1 это -[CNContactHeaderEditView editAvatar])
- (void)presentPosterAndAvatarEditorWithMode:(long long)mode isEditing:(BOOL)editing {
    SEL avatar = NSSelectorFromString(@"editAvatar");
    if ([(id)self respondsToSelector:avatar]) {
        OWPhoneMark(OWPhonePoster);
        ((void (*)(id, SEL))objc_msgSend)(self, avatar);
        return;
    }
    %orig;
}
- (void)editPoster {
    SEL avatar = NSSelectorFromString(@"editAvatar");
    if ([(id)self respondsToSelector:avatar]) ((void (*)(id, SEL))objc_msgSend)(self, avatar);
}
%end
%end

// Градиент постера занимает большую часть шапки; узкий градиент у нижнего края шапки — это плавный переход
// между шапкой и прокручиваемым списком, он нужен и в 13.4.1, поэтому его не трогаем
static BOOL OWIsFadeStrip(UIView *sub, UIView *root) {
    return root.bounds.size.height > 0 && sub.bounds.size.height < root.bounds.size.height * 0.5;
}

static BOOL OWHideHeaderPart(UIView *view, int depth) {
    BOOL hid = NO;
    for (UIView *sub in view.subviews) {
        NSString *name = NSStringFromClass(sub.class);
        BOOL gradientOnly = [name containsString:@"Gradient"] && ![name containsString:@"Poster"] && ![name containsString:@"Sensitive"];
        if (!sub.hidden && !(gradientOnly && OWIsFadeStrip(sub, view)) && ([name containsString:@"Poster"] || [name containsString:@"Gradient"] || [name containsString:@"Sensitive"])) {
            sub.hidden = YES;
            hid = YES;
        } else if (depth > 0 && OWHideHeaderPart(sub, depth - 1)) hid = YES;
    }
    return hid;
}

// iOS 17 красит имя и подписи шапки белым (они лежали на постере); в 13.4.1 цвет зависит от темы
static BOOL OWWhiteColor(UIColor *color) {
    if (!color) return NO;
    CGColorRef ref = color.CGColor;
    size_t count = CGColorGetNumberOfComponents(ref);
    const CGFloat *c = CGColorGetComponents(ref);
    if (count == 2) return c[0] > 0.9;
    if (count >= 3) return c[0] > 0.9 && c[1] > 0.9 && c[2] > 0.9;
    return NO;
}

static void OWFixHeaderText(UIView *view, int depth) {
    for (UIView *sub in view.subviews) {
        // подписи под кнопками действий (message, call, video, mail) красит сам экран карточки
        if ([NSStringFromClass(sub.class) containsString:@"Action"]) continue;
        if ([sub isKindOfClass:UILabel.class]) {
            UILabel *label = (UILabel *)sub;
            if (OWWhiteColor(label.textColor)) label.textColor = UIColor.labelColor;
            // имя в шапке: в 13.4.1 стиль Title1, а в iOS 17 — LargeTitle (CNContactHeaderView updateFontSizes)
            UIFont *title = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle1];
            if (label.font.pointSize > title.pointSize + 1 && label.font.pointSize < title.pointSize + 12) label.font = title;
        }
        if (depth > 0) OWFixHeaderText(sub, depth - 1);
    }
}

static BOOL OWInContactHeader(UIView *view) {
    int guard = 0;
    for (UIView *up = view.superview; up && guard < 8; up = up.superview, guard++)
        if ([NSStringFromClass(up.class) hasPrefix:@"CNContactHeader"]) return YES;
    return NO;
}

%group OWPhoneHeaderLabels
%hook UILabel
- (void)setTextColor:(UIColor *)color {
    if (OWWhiteColor(color) && OWInContactHeader((UIView *)self)) color = UIColor.labelColor;
    %orig(color);
}
%end
%end

%group OWPhoneHeaderPoster
%hook CNContactHeaderView
- (void)didMoveToWindow {
    %orig;
    OWFixHeaderText((UIView *)self, 6);
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    %orig;
    OWFixHeaderText((UIView *)self, 6);
}
- (void)updateForShowingNavBar:(BOOL)show {
    // в 13.4.1 шапка не уходит в заголовок навигации: нет второго ряда кнопок и маленькой аватарки при прокрутке
    %orig(NO);
}
- (void)layoutSubviews {
    %orig;
    UIView *me = (UIView *)self;
    BOOL hid = NO;
    for (NSString *name in @[@"posterView", @"sensitiveContentBlurView", @"avatarBackgroundView", @"blurView"]) {
        UIView *view = OWAsk(me, name);
        if ([view isKindOfClass:UIView.class] && !view.hidden) {
            view.hidden = YES;
            hid = YES;
        }
    }
    id gradientLayer = OWAsk(me, @"avatarBackgroundGradientLayer");
    if ([gradientLayer isKindOfClass:CALayer.class] && !((CALayer *)gradientLayer).hidden) {
        ((CALayer *)gradientLayer).hidden = YES;
        hid = YES;
    }
    if (OWHideHeaderPart(me, 4)) hid = YES;
    // iOS 17 кладёт под шапку обычный UIView с градиентом на всю шапку; в 13.4.1 шапка на чёрном фоне
    for (UIView *sub in me.subviews) {
        if (sub.class == UIView.class && sub.frame.origin.x == 0 && sub.frame.origin.y == 0
            && sub.frame.size.width >= me.bounds.size.width * 0.99 && sub.frame.size.height >= me.bounds.size.height * 0.8) {
            // подложка с постером остаётся скрытой целиком; чёрный фон темы даёт сама шапка (см. ниже)
            if (!sub.hidden) { sub.hidden = YES; hid = YES; }
        }
    }
    for (CALayer *layer in me.layer.sublayers)
        if ([layer isKindOfClass:CAGradientLayer.class] && !layer.hidden && layer.bounds.size.height >= me.bounds.size.height * 0.5) { layer.hidden = YES; hid = YES; }
    if (![me.backgroundColor isEqual:UIColor.systemBackgroundColor]) { me.backgroundColor = UIColor.systemBackgroundColor; hid = YES; }
    OWFixHeaderText(me, 6);
    if (hid) OWPhoneMark(OWPhoneHeader);
}
%end
%end

// плавное уменьшение аватарки и имени при прокрутке карточки вниз (как в 13.4.1)
static void OWShrinkHeaderViews(UIView *view, NSMutableArray *avatars, UILabel **name, int depth) {
    for (UIView *sub in view.subviews) {
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls containsString:@"Action"]) continue;
        if (([cls containsString:@"Avatar"] || [cls containsString:@"Photo"]) && ![cls containsString:@"Background"] && ![cls containsString:@"Gradient"]) { [avatars addObject:sub]; continue; }
        if ([sub isKindOfClass:UILabel.class]) {
            UILabel *label = (UILabel *)sub;
            if (label.text.length && (!*name || label.font.pointSize > (*name).font.pointSize)) *name = label;
        }
        if (depth > 0) OWShrinkHeaderViews(sub, avatars, name, depth - 1);
    }
}

static void OWCardShowBack(UIViewController *me);

%group OWPhoneHeaderShrink
%hook UITableView
- (void)layoutSubviews {
    %orig;
    UITableView *table = (UITableView *)self;
    UIView *header = table.tableHeaderView;
    if (!header || !header.window || ![NSStringFromClass(header.class) hasPrefix:@"CNContactHeader"]) return;
    // на сколько шапка реально уехала вверх от положения покоя (в 13.4.1 аватарка при этом сжимается и держится под панелью)
    CGFloat restY = [table convertPoint:CGPointZero toView:nil].y + table.adjustedContentInset.top;
    CGFloat nowY = [header convertPoint:CGPointZero toView:nil].y;
    CGFloat moved = MAX(0, restY - nowY);
    CGFloat p = MAX(0, MIN(1, moved / 112.0));
    NSMutableArray *avatars = [NSMutableArray array];
    UILabel *name = nil;
    OWShrinkHeaderViews(header, avatars, &name, 6);
    CGAffineTransform avatarT = CGAffineTransformIdentity, nameT = CGAffineTransformIdentity;
    if (p > 0) {
        CGFloat s = 1.0 - 0.64 * p;
        avatarT = CGAffineTransformScale(CGAffineTransformMakeTranslation(0, 46.0 * p), s, s);
        CGFloat n = 1.0 - 0.42 * p;
        nameT = CGAffineTransformMakeScale(n, n);
    }
    for (UIView *avatar in avatars) if (!CGAffineTransformEqualToTransform(avatar.transform, avatarT)) avatar.transform = avatarT;
    if (name && !CGAffineTransformEqualToTransform(name.transform, nameT)) name.transform = nameT;
    // маленькую аватарку с именем в заголовке навигации в 13.4.1 нет — её роль играет сама шапка
    for (UIResponder *up = table; up; up = up.nextResponder)
        if ([up isKindOfClass:UIViewController.class]) {
            OWCardShowBack((UIViewController *)up);
            UIView *titleView = ((UIViewController *)up).navigationItem.titleView;
            if (titleView && !titleView.hidden && [NSStringFromClass(titleView.class) hasPrefix:@"CN"]) titleView.hidden = YES;
            break;
        }
}
%end
%end

// экран правки: в 13.4.1 под фото обычная синяя кнопка-надпись «add photo» / «edit» (CNContactHeaderEditView
// updateEditButtonTitle: PHOTO_ADD_LABEL / PHOTO_EDIT_LABEL, без плашки); в iOS 17 это серая таблетка
static char sOWPlainEditKey;
// фото контакта: в 13.4.1 кнопка и тап по фото вызывают -[CNContactPhotoView presentPhotoPicker] сразу,
// без нового окна выбора iOS 17. Если у фото-вида такого метода нет, остаётся системное поведение
static BOOL OWPresentOldPhotoPicker(id header) {
    id photo = OWAsk(header, @"photoView");
    SEL sel = NSSelectorFromString(@"presentPhotoPicker");
    if (!photo || ![photo respondsToSelector:sel]) return NO;
    ((void (*)(id, SEL))objc_msgSend)(photo, sel);
    return YES;
}
%group OWPhoneEditButton
%hook CNContactHeaderEditView
- (void)layoutSubviews {
    %orig;
    id button = OWAsk(self, @"editButton");
    Class cfgClass = NSClassFromString(@"UIButtonConfiguration");
    if (![button isKindOfClass:UIButton.class] || !cfgClass || objc_getAssociatedObject(button, &sOWPlainEditKey)) return;
    id old = OWAsk(button, @"configuration");
    if (!old) return;
    id plain = ((id (*)(id, SEL))objc_msgSend)(cfgClass, NSSelectorFromString(@"plainButtonConfiguration"));
    if (!plain) return;
    id title = OWAsk(old, @"title");
    if (title) ((void (*)(id, SEL, id))objc_msgSend)(plain, NSSelectorFromString(@"setTitle:"), title);
    ((void (*)(id, SEL, id))objc_msgSend)(plain, NSSelectorFromString(@"setBaseForegroundColor:"), UIColor.systemBlueColor);
    ((void (*)(id, SEL, id))objc_msgSend)(button, NSSelectorFromString(@"setConfiguration:"), plain);
    objc_setAssociatedObject(button, &sOWPlainEditKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    OWPhoneMark(OWPhoneHeader);
}
- (void)didTapPhotoViewWhileEditing:(id)sender {
    if (!OWPresentOldPhotoPicker(self)) %orig;
}
- (void)editButtonTappedWhileEditing:(id)sender {
    if (!OWPresentOldPhotoPicker(self)) %orig;
}
%end
%end

// подпись неактивного действия шапки (например «mail», когда у контакта нет почты): в 13.4.1 серая,
// +[CNUIColorRepository contactStyleDefaultDisabledTextColor] = +[UIColor grayColor]
%group OWPhoneDisabledAction
%hook CNActionView
- (void)layoutSubviews {
    %orig;
    id label = OWAsk(self, @"titleLabel");
    // при открытии из «Недавних» iOS 17 секунду подписывает кнопки «mobile» и «FaceTime» (подпись номера), потом
    // меняет на «call» и «video»; в 13.4.1 подписи всегда «message / call / video / mail»
    if ([label isKindOfClass:UILabel.class]) {
        UIView *me = (UIView *)self;
        NSMutableArray *peers = [NSMutableArray array];
        for (UIView *sub in me.superview.subviews) if ([sub isKindOfClass:me.class]) [peers addObject:sub];
        NSUInteger at = [peers indexOfObject:me];
        UILabel *title = (UILabel *)label;
        if (peers.count == 4 && at == 1 && title.text.length && ![title.text isEqualToString:@"call"]) { title.text = @"call"; OWPhoneMark(OWPhoneHeader); }
        if (peers.count == 4 && at == 2 && [title.text containsString:@"FaceTime"]) { title.text = @"video"; OWPhoneMark(OWPhoneHeader); }
    }
    if ([label isKindOfClass:UILabel.class] && ((BOOL (*)(id, SEL))objc_msgSend)(self, NSSelectorFromString(@"disabled"))) {
        UILabel *title = (UILabel *)label;
        if (![title.textColor isEqual:UIColor.grayColor]) {
            title.textColor = UIColor.grayColor;
            OWPhoneMark(OWPhoneHeader);
        }
    }
}
%end
%end

// серые круглые плашки под кнопками верхней панели карточки (в 13.4.1 их нет): это картинки,
// закрывающие кнопку целиком
static BOOL OWHidePlatter(UIView *button, UIView *view, int depth) {
    BOOL hid = NO;
    for (UIView *sub in view.subviews) {
        if (sub.class == UIImageView.class && !sub.hidden && sub.bounds.size.height >= 29 && sub.bounds.size.height <= 35
            && sub.bounds.size.width >= 29 && sub.bounds.size.width <= 70) {
            sub.hidden = YES;
            hid = YES;
        } else if (depth > 0 && OWHidePlatter(button, sub, depth - 1)) hid = YES;
    }
    return hid;
}

// текст кнопок панели на плашке белый; без плашки он должен быть синим, как в 13.4.1
static void OWTintBarLabels(UIView *view, int depth) {
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:UILabel.class] && OWWhiteColor(((UILabel *)sub).textColor))
            ((UILabel *)sub).textColor = UIColor.systemBlueColor;
        if (depth > 0) OWTintBarLabels(sub, depth - 1);
    }
}

%group OWPhonePlatterImages
%hook _UIButtonBarButton
- (void)layoutSubviews {
    %orig;
    UIView *me = (UIView *)self;
    if (OWHidePlatter(me, me, 3)) OWPhoneMark(OWPhonePods);
    OWTintBarLabels(me, 3);
}
%end
%end

// всё, что твик меняет в шапке (круглые кнопки, цвета, скрытый постер), делается в layoutSubviews;
// без принудительной раскладки до начала перехода первый кадр рисуется как в iOS 17 и потом меняется — мелькание
static void OWCardSettle(UIView *view, int depth) {
    [view setNeedsLayout];
    [view layoutIfNeeded];
    if (depth <= 0) return;
    for (UIView *sub in view.subviews) {
        NSString *name = NSStringFromClass(sub.class);
        if ([name hasPrefix:@"CNContact"] || [name hasPrefix:@"CNAction"] || [sub isKindOfClass:UITableView.class]) OWCardSettle(sub, depth - 1);
    }
    if ([view isKindOfClass:UITableView.class]) {
        UIView *header = ((UITableView *)view).tableHeaderView;
        if (header) OWCardSettle(header, depth - 1);
    }
}

// на карточке с пользовательской кнопкой «назад» оставляем обычную стрелку с названием предыдущего экрана;
// стрелка и «Edit» синие; оформление панели при прокрутке остаётся системным (плавный переход)
static void OWCardBar(UIViewController *me) {
    UINavigationController *nav = me.navigationController;
    if (!nav) return;
    if (![nav.navigationBar.tintColor isEqual:UIColor.systemBlueColor]) nav.navigationBar.tintColor = UIColor.systemBlueColor;
    NSMutableArray *items = [NSMutableArray arrayWithObject:me.navigationItem];
    if (me.parentViewController) [items addObject:me.parentViewController.navigationItem];
    for (UINavigationItem *item in items) {
        for (UIBarButtonItem *button in [(item.leftBarButtonItems ?: @[]) arrayByAddingObjectsFromArray:item.rightBarButtonItems ?: @[]])
            if (![button.tintColor isEqual:UIColor.systemBlueColor]) button.tintColor = UIColor.systemBlueColor;
    }
}

// кнопки «назад» этой карточки: обновление навигации не должно её прятать (стрелка пропадала при прокрутке)
static char sOWCardItemKey;

static void OWCardFlag(UIViewController *me, BOOL on) {
    NSMutableArray *items = [NSMutableArray arrayWithObject:me.navigationItem];
    if (me.parentViewController) [items addObject:me.parentViewController.navigationItem];
    for (UINavigationItem *item in items)
        objc_setAssociatedObject(item, &sOWCardItemKey, on ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// стрелка «назад» в панели: при прокрутке и в первые кадры перехода система выставляет ей нулевую прозрачность
static void OWCardShowBackViews(UIView *view, CGFloat limit, int depth) {
    for (UIView *sub in view.subviews) {
        NSString *name = NSStringFromClass(sub.class);
        BOOL back = [name containsString:@"BackButton"] || [name containsString:@"BackIndicator"]
            || ([name isEqualToString:@"_UIButtonBarButton"] && CGRectGetMidX([sub convertRect:sub.bounds toView:nil]) < limit);
        if (back) {
            if (sub.hidden) sub.hidden = NO;
            if (sub.alpha < 1) sub.alpha = 1;
        }
        if (depth > 0) OWCardShowBackViews(sub, limit, depth - 1);
    }
}

static void OWCardShowBack(UIViewController *me) {
    UINavigationController *nav = me.navigationController;
    if (!nav || nav.viewControllers.count < 2 || me.isEditing) return;
    // во время перехода (в том числе жеста «назад») название стрелки плавно перетекает само: принудительная
    // прозрачность ломала это — на кадр оставалось «ups» или просто «<»
    if (nav.transitionCoordinator || me.transitionCoordinator || me.parentViewController.transitionCoordinator || nav.topViewController != me) {
        if (nav.topViewController != me && nav.topViewController != me.parentViewController) return;
        if (nav.transitionCoordinator || me.transitionCoordinator) return;
    }
    UINavigationBar *bar = nav.navigationBar;
    OWCardShowBackViews(bar, bar.bounds.size.width * 0.45, 6);
}

static void OWCardBack(UIViewController *me) {
    UINavigationController *nav = me.navigationController;
    if (me.isEditing) { OWCardFlag(me, NO); return; }
    if (!nav || nav.viewControllers.count < 2) return;
    OWCardFlag(me, YES);
    BOOL moving = nav.transitionCoordinator != nil || me.transitionCoordinator != nil || me.parentViewController.transitionCoordinator != nil;
    if (!moving) OWCardBar(me);
    NSMutableArray *items = [NSMutableArray arrayWithObject:me.navigationItem];
    if (me.parentViewController) [items addObject:me.parentViewController.navigationItem];
    for (UINavigationItem *item in items) {
        if (item.leftBarButtonItem) item.leftBarButtonItem = nil;
        if (item.hidesBackButton) item.hidesBackButton = NO;
        if (item.leftItemsSupplementBackButton) item.leftItemsSupplementBackButton = NO;
    }
    // iOS 17 показывает у списка контактов стрелку без названия; в 13.4.1 рядом со стрелкой стоит название экрана
    NSUInteger at = [nav.viewControllers indexOfObject:me];
    if (at == NSNotFound && me.parentViewController) at = [nav.viewControllers indexOfObject:me.parentViewController];
    if (!moving && at != NSNotFound && at > 0) {
        UIViewController *previous = nav.viewControllers[at - 1];
        UINavigationItem *back = previous.navigationItem;
        if (back.backButtonDisplayMode != UINavigationItemBackButtonDisplayModeDefault)
            back.backButtonDisplayMode = UINavigationItemBackButtonDisplayModeDefault;
        NSString *name = previous.navigationItem.title.length ? previous.navigationItem.title : previous.title;
        if (name.length && ![back.backButtonTitle isEqualToString:name]) back.backButtonTitle = name;
    }
    OWCardShowBack(me);
    OWPhoneMark(OWPhonePods);
}

%group OWPhoneCardBack
%hook UINavigationItem
- (void)setHidesBackButton:(BOOL)hides animated:(BOOL)animated {
    if (hides && objc_getAssociatedObject(self, &sOWCardItemKey)) hides = NO;
    %orig(hides, animated);
}
- (void)setHidesBackButton:(BOOL)hides {
    if (hides && objc_getAssociatedObject(self, &sOWCardItemKey)) hides = NO;
    %orig(hides);
}
// карточка периодически ставит свою левую кнопку, и стрелка «назад» на пару кадров пропадала, пока мы её снимали:
// не даём поставить её совсем
- (void)setLeftBarButtonItem:(UIBarButtonItem *)item animated:(BOOL)animated {
    if (item && objc_getAssociatedObject(self, &sOWCardItemKey)) item = nil;
    %orig(item, animated);
}
- (void)setLeftBarButtonItem:(UIBarButtonItem *)item {
    if (item && objc_getAssociatedObject(self, &sOWCardItemKey)) item = nil;
    %orig(item);
}
- (void)setLeftBarButtonItems:(NSArray *)items animated:(BOOL)animated {
    if (items.count && objc_getAssociatedObject(self, &sOWCardItemKey)) items = nil;
    %orig(items, animated);
}
- (void)setLeftBarButtonItems:(NSArray *)items {
    if (items.count && objc_getAssociatedObject(self, &sOWCardItemKey)) items = nil;
    %orig(items);
}
- (void)setLeftItemsSupplementBackButton:(BOOL)supplement {
    if (supplement && objc_getAssociatedObject(self, &sOWCardItemKey)) supplement = NO;
    %orig(supplement);
}
%end
// сама карточка красит панель в белый на время перехода; в 13.4.1 стрелка и название всегда синие
static BOOL OWIsCardController(UIViewController *controller) {
    if ([NSStringFromClass(controller.class) hasPrefix:@"CNContact"]) return YES;
    for (UIViewController *child in controller.childViewControllers)
        if ([NSStringFromClass(child.class) hasPrefix:@"CNContact"]) return YES;
    return NO;
}

%hook UINavigationBar
- (void)setTintColor:(UIColor *)color {
    if (OWWhiteColor(color)) {
        id owner = ((UINavigationBar *)self).delegate;
        if ([owner isKindOfClass:UINavigationController.class]) {
            UIViewController *top = ((UINavigationController *)owner).viewControllers.lastObject;
            if (top && OWIsCardController(top)) color = UIColor.systemBlueColor;
        }
    }
    %orig(color);
}
%end

%hook UINavigationController
- (void)pushViewController:(UIViewController *)controller animated:(BOOL)animated {
    // при переходе в карточку стрелка и название первые кадры были белыми: красим панель до начала перехода
    NSString *name = NSStringFromClass(controller.class);
    BOOL card = [name hasPrefix:@"CNContact"];
    for (UIViewController *child in controller.childViewControllers)
        if ([NSStringFromClass(child.class) hasPrefix:@"CNContact"]) card = YES;
    if (card) {
        // название на стрелке «назад» задаём до начала перехода: если менять его уже во время перехода,
        // подпись на два кадра пропадала (оставалась одна «<»)
        UIViewController *previous = ((UINavigationController *)self).topViewController;
        if (previous) {
            UINavigationItem *back = previous.navigationItem;
            if (back.backButtonDisplayMode != UINavigationItemBackButtonDisplayModeDefault)
                back.backButtonDisplayMode = UINavigationItemBackButtonDisplayModeDefault;
            NSString *title = back.title.length ? back.title : previous.title;
            if (title.length && ![back.backButtonTitle isEqualToString:title]) back.backButtonTitle = title;
            // явная кнопка «назад» с названием предыдущего экрана: навигационная панель строит её сразу при добавлении
            // карточки, и стрелка плавно переходит из прежней, а не появляется только после перехода
            if (title.length && ![back.backBarButtonItem.title isEqualToString:title])
                back.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:title style:UIBarButtonItemStylePlain target:nil action:nil];
        }
        // и сама карточка до начала перехода не должна прятать эту кнопку
        NSMutableArray *cardItems = [NSMutableArray arrayWithObject:controller.navigationItem];
        for (UIViewController *child in controller.childViewControllers) [cardItems addObject:child.navigationItem];
        for (UINavigationItem *item in cardItems) {
            objc_setAssociatedObject(item, &sOWCardItemKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (item.hidesBackButton) item.hidesBackButton = NO;
            if (item.leftBarButtonItem) item.leftBarButtonItem = nil;
            if (item.leftItemsSupplementBackButton) item.leftItemsSupplementBackButton = NO;
        }
        UINavigationBar *bar = ((UINavigationController *)self).navigationBar;
        if (![bar.tintColor isEqual:UIColor.systemBlueColor]) bar.tintColor = UIColor.systemBlueColor;
        UINavigationBarAppearance *look = bar.standardAppearance;
        if (look) {
            UINavigationBarAppearance *copy = [look copy];
            copy.backButtonAppearance.normal.titleTextAttributes = @{NSForegroundColorAttributeName: UIColor.systemBlueColor};
            bar.standardAppearance = copy;
        }
    }
    %orig;
}
%end
%hook CNContactViewController
- (void)setEditing:(BOOL)editing animated:(BOOL)animated {
    if (editing) OWCardFlag((UIViewController *)self, NO);
    %orig;
}
- (void)viewWillAppear:(BOOL)animated {
    // до начала перехода: синяя стрелка и подпись сразу (из «Недавних» секунду были белыми), и обновление
    // навигации карточки уже не может спрятать кнопку
    {
        UINavigationController *nav = ((UIViewController *)self).navigationController;
        if (nav && nav.viewControllers.count >= 2 && !((UIViewController *)self).isEditing) {
            OWCardFlag((UIViewController *)self, YES);
            OWCardBar((UIViewController *)self);
        }
    }
    %orig;
    OWCardBack((UIViewController *)self);
    UIView *root = ((UIViewController *)self).viewIfLoaded;
    if (root) OWCardSettle(root, 6);
}
- (void)configureNavigationItem:(id)item {
    %orig;
    OWCardBack((UIViewController *)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    OWCardBack((UIViewController *)self);
}
// стрелка с названием пропадает и появляется заново, когда шапка при прокрутке меняет состояние панели:
// возвращаем её после каждой раскладки
- (void)viewDidLayoutSubviews {
    %orig;
    OWCardBack((UIViewController *)self);
}
%end
%end

// Плашка карточки как в 13.4.1: серая заливка и на всю ширину линии по краям секций (по умолчанию iOS 17 оставляет
// между секциями чёрные промежутки без линий)
static const NSInteger kOWCardFillTag = 0x0F19;
static const NSInteger kOWCardLineTag = 0x0F1A;

static BOOL OWInCard(UIView *view) {
    UIResponder *up = view.nextResponder;
    for (int guard = 0; up && guard < 12; up = up.nextResponder, guard++)
        if ([up isKindOfClass:UIViewController.class] && [NSStringFromClass(up.class) hasPrefix:@"CNContact"]) return YES;
    return NO;
}

// родные линии-волосинки на всю ширину (разделители строк и разделов) у разных контактов появляются по-разному
// и перебивают наши линии со сдвигом 16 pt: прячем их все
static void OWHideWideHairlines(UIView *view, UITableView *table, int depth) {
    for (UIView *sub in view.subviews) {
        if (sub.tag == kOWCardLineTag || sub.tag == kOWCardFillTag) continue;
        if (!sub.hidden && sub.bounds.size.height <= 1.5 && sub.bounds.size.height > 0 && ![sub isKindOfClass:UITableViewCell.class]) {
            CGRect frame = [sub convertRect:sub.bounds toView:table];
            if (frame.size.width >= table.bounds.size.width * 0.9 && frame.origin.x <= 1.0) sub.hidden = YES;
        }
        if (depth > 0 && !sub.hidden) OWHideWideHairlines(sub, table, depth - 1);
    }
}

static void OWCardTable(UITableView *table) {
    if (table.bounds.size.width < 100 || !OWInCard(table) || table.numberOfSections < 1) return;
    CGFloat top = CGFLOAT_MAX, bottom = 0;
    NSMutableArray *edges = [NSMutableArray array];
    for (NSInteger s = 0; s < table.numberOfSections; s++) {
        NSInteger rows = [table numberOfRowsInSection:s];
        if (rows < 1) continue;
        NSIndexPath *firstPath = [NSIndexPath indexPathForRow:0 inSection:s];
        CGRect first = [table rectForRowAtIndexPath:firstPath];
        CGRect last = [table rectForRowAtIndexPath:[NSIndexPath indexPathForRow:rows - 1 inSection:s]];
        UITableViewCell *firstCell = [table cellForRowAtIndexPath:firstPath];
        if (first.size.height < 2 || firstCell.hidden) continue;   // скрытая строка постера
        top = MIN(top, first.origin.y);
        bottom = MAX(bottom, CGRectGetMaxY(last));
        if (CGRectGetMaxY(last) - first.origin.y > 2) [edges addObject:@(CGRectGetMaxY(last))];
    }
    if (top == CGFLOAT_MAX) return;
    UIView *fill = [table viewWithTag:kOWCardFillTag];
    if (!fill) {
        fill = [UIView new];
        fill.tag = kOWCardFillTag;
        fill.userInteractionEnabled = NO;
        [table insertSubview:fill atIndex:0];
    }
    // родные линии строк идут на всю ширину (под «Add to Emergency» и «Block»); в 13.4.1 все линии со сдвигом — рисуем свои
    if (table.separatorStyle != UITableViewCellSeparatorStyleNone) table.separatorStyle = UITableViewCellSeparatorStyleNone;
    UIColor *gray = UIColor.secondarySystemGroupedBackgroundColor;
    if (![fill.backgroundColor isEqual:gray]) fill.backgroundColor = gray;
    CGFloat height = MAX(bottom, table.contentSize.height) - top + 1500;
    CGRect frame = CGRectMake(0, top, table.bounds.size.width, height);
    if (!CGRectEqualToRect(fill.frame, frame)) fill.frame = frame;
    if (table.subviews.firstObject != fill) [table sendSubviewToBack:fill];
    for (UIView *old in [table.subviews copy])
        if (old.tag == kOWCardLineTag) [old removeFromSuperview];
    OWHideWideHairlines(table, table, 3);
    CGFloat line = 1.0 / UIScreen.mainScreen.scale;
    for (NSUInteger i = 0; i < edges.count; i++) {
        if ([edges[i] doubleValue] - top < 4) continue;   // у самого верха плашки линии быть не должно
        CGFloat y = [edges[i] doubleValue] - line;
        UIView *view = [[UIView alloc] initWithFrame:CGRectMake(16, y, table.bounds.size.width - 16, line)];
        view.tag = kOWCardLineTag;
        view.userInteractionEnabled = NO;
        view.backgroundColor = table.separatorColor ?: UIColor.separatorColor;
        [table addSubview:view];
    }
}

%group OWCardTable
%hook UITableView
- (void)layoutSubviews {
    %orig;
    OWCardTable((UITableView *)self);
}
%end
%end

// строка «Contact Photo & Poster»: в 13.4.1 её нет
static BOOL OWHasPosterText(UIView *view, int depth) {
    if ([view isKindOfClass:UILabel.class] && [((UILabel *)view).text hasPrefix:@"Contact Photo"]) return YES;
    if (depth <= 0) return NO;
    for (UIView *sub in view.subviews) if (OWHasPosterText(sub, depth - 1)) return YES;
    return NO;
}

// сама ячейка строки «Contact Photo & Poster» (общий профиль); пока её высота не нулевая, на её месте
// остаётся пустая полоса
%group OWPhoneProfileCell
%hook CNCardSharedProfileCell
- (CGSize)sizeThatFits:(CGSize)size {
    CGSize result = %orig;
    result.height = 0.001;
    return result;
}
- (CGSize)systemLayoutSizeFittingSize:(CGSize)size withHorizontalFittingPriority:(UILayoutPriority)horizontal verticalFittingPriority:(UILayoutPriority)vertical {
    CGSize result = %orig;
    result.height = 0.001;
    return result;
}
- (CGSize)intrinsicContentSize {
    CGSize result = %orig;
    result.height = 0.001;
    return result;
}
- (void)layoutSubviews {
    %orig;
    ((UIView *)self).hidden = YES;
    OWPhoneMark(OWPhonePoster);
}
%end
%end

%group OWPhonePosterRow
%hook UITableViewCell
- (void)layoutSubviews {
    %orig;
    UITableViewCell *cell = (UITableViewCell *)self;
    if (cell.hidden || !OWHasPosterText(cell.contentView, 5)) return;
    cell.hidden = YES;
    CGRect frame = cell.frame;
    if (frame.size.height > 1) {
        frame.size.height = 0;
        cell.frame = frame;
        // таблица оставляла на месте строки пустую полосу 44 pt: просим пересчитать высоты
        UIView *host = cell.superview;
        while (host && ![host isKindOfClass:UITableView.class]) host = host.superview;
        if (host) dispatch_async(dispatch_get_main_queue(), ^{
            [(UITableView *)host beginUpdates];
            [(UITableView *)host endUpdates];
        });
    }
    OWPhoneMark(OWPhonePoster);
}
%end
%end


// карточка контакта (ContactsUI): общая для приложений «Телефон»/«Контакты» и экрана звонка (InCallService)
static void OWInitCardGroups(void) {
    if ([NSUserDefaults.standardUserDefaults integerForKey:kOWCardPending] >= 3) {
        OWPhoneMark(OWPhoneCardOff);
        [NSUserDefaults.standardUserDefaults setInteger:0 forKey:kOWCardPending];
        [NSUserDefaults.standardUserDefaults synchronize];
        return;
    }
    dlopen("/System/Library/Frameworks/ContactsUI.framework/ContactsUI", RTLD_NOW);
    if (NSClassFromString(@"CNContactStyle")) %init(OWPhoneCardStyle);
    if (NSClassFromString(@"CNContactContentViewController") && NSClassFromString(@"CNContactContentUnitaryViewController") && NSClassFromString(@"CNContactContentDisplayViewController") && NSClassFromString(@"CNContactView")) %init(OWPhoneCardRows);
    if (NSClassFromString(@"CNContactContentNavigationItemUpdater")) %init(OWPhoneNavItems);
    if (NSClassFromString(@"CNContactHeaderEditView")) %init(OWPhoneEditButton);
    if (NSClassFromString(@"CNActionView")) %init(OWPhoneDisabledAction);
    if (NSClassFromString(@"CNContactHeaderView")) { %init(OWPhoneHeaderPoster); %init(OWPhoneHeaderShrink); %init(OWPhoneHeaderLabels); }
    if (NSClassFromString(@"CNContactViewController") && NSClassFromString(@"CNContactHeaderEditView")) %init(OWPhonePlatter);
    %init(OWPhonePosterRow);
    if (NSClassFromString(@"_UIButtonBarButton")) %init(OWPhonePlatterImages);
    if (NSClassFromString(@"CNContactViewController")) { %init(OWPhoneCardBack); %init(OWCardTable); }
    if (NSClassFromString(@"CNCardSharedProfileCell")) %init(OWPhoneProfileCell);
    %init(OWPhoneStrings);
    if (NSClassFromString(@"CNAccountsAndGroupsViewController")) %init(OWPhoneGroups);
    if (NSClassFromString(@"CNActionView") && NSClassFromString(@"CNActionsView")) %init(OWPhoneButtonStyle);
    if (NSClassFromString(@"CNContactContentDisplayViewController")) %init(OWPhoneSeparators);
    if (NSClassFromString(@"CNContactContentUnitaryViewController")) %init(OWPhoneSeparatorsUnitary);
}

%ctor {
    NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
    if ([bundle isEqualToString:@"com.apple.InCallService"]) {
        OWSnapshotStart();
        OWCallStart();
        notify_register_check(kOWPhoneState, &sPhoneToken);
        sPhoneFlags = 0;
        OWInitCardGroups();
        return;
    }
    BOOL contacts = [bundle isEqualToString:@"com.apple.MobileAddressBook"];
    if (![bundle isEqualToString:@"com.apple.mobilephone"] && !contacts) return;
    notify_register_check(kOWPhoneState, &sPhoneToken);
    sPhoneFlags = 0;
    OWPhoneMark(OWPhoneLoaded);
    OWSnapshotStart();
    %init(OWPhone);
    if (!contacts && NSClassFromString(@"DialerController")) %init(OWPhoneKeypadIcon);
    if (!contacts) %init(OWPhoneTabIcons);
    if (!contacts) OWRecentsStart();
    if (!contacts) %init(OWPhoneRecentsBar);
    if (!contacts) %init(OWPhoneRecentsItems);
    if (!contacts && NSClassFromString(@"MPRecentsTableViewController")) %init(OWRecentsNavFix);
    OWInitCardGroups();
}
