// 1.0: миниатюры экранов как в iOS 13 — настоящие значки первой страницы, док и строка состояния.
#import "OW.h"

static NSString *const kOWShared = @"/var/mobile/Library/OldWallpaper15";

@interface LSApplicationProxy : NSObject
+ (instancetype)applicationProxyForIdentifier:(NSString *)identifier;
- (NSString *)localizedName;
@end
@interface UIImage (OWAppIcon)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)identifier format:(int)format scale:(CGFloat)scale;
@end

static NSDictionary *OWIconState(void) {
    NSDictionary *state = [NSDictionary dictionaryWithContentsOfFile:[kOWShared stringByAppendingPathComponent:@"IconState.plist"]];
    return state ?: [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/SpringBoard/IconState.plist"];
}

// Значки и подписи, которые SpringBoard нарисовал сам (в том числе веб-ярлыки)
static NSDictionary *OWExported(void) {
    return [NSDictionary dictionaryWithContentsOfFile:[kOWShared stringByAppendingPathComponent:@"Icons.plist"]];
}

static UIImage *OWExportedImage(NSString *identifier) {
    if (!OWExported()[identifier]) return nil;
    NSString *file = [[identifier stringByReplacingOccurrencesOfString:@"/" withString:@"_"] stringByAppendingPathExtension:@"png"];
    return [UIImage imageWithContentsOfFile:[[kOWShared stringByAppendingPathComponent:@"Icons"] stringByAppendingPathComponent:file]];
}

// Идентификатор значка: строка или словарь необычного вида (не папка и не виджет)
NSString *OWItemIdentifier(id item) {
    if ([item isKindOfClass:NSString.class]) return item;
    if (![item isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *dict = item;
    if (dict[@"gridSize"] || [dict[@"iconLists"] isKindOfClass:NSArray.class]) return nil;
    for (NSString *key in @[@"displayIdentifier", @"bundleIdentifier", @"applicationBundleIdentifier", @"leafIdentifier",
                            @"webClipIdentifier", @"containerBundleIdentifier"]) {
        id value = dict[key];
        if ([value isKindOfClass:NSString.class] && [(NSString *)value length]) return value;
    }
    for (id value in dict.allValues) {
        NSArray *nested = [value isKindOfClass:NSArray.class] ? value : @[value];
        for (id sub in nested) {
            if (![sub isKindOfClass:NSDictionary.class]) continue;
            NSString *found = OWItemIdentifier(sub);
            if (found) return found;
        }
    }
    return nil;
}

NSString *OWIconSummary(void) {
    NSDictionary *state = OWIconState();
    NSArray *lists = state[@"iconLists"];
    NSMutableString *out = [NSMutableString stringWithFormat:@"iconState=%d pages=%lu exported=%lu", state != nil,
                            (unsigned long)lists.count, (unsigned long)OWExported().count];
    NSArray *first = [lists isKindOfClass:NSArray.class] && lists.count ? lists.firstObject : nil;
    if ([first isKindOfClass:NSArray.class]) {
        for (id item in first) {
            if ([item isKindOfClass:NSString.class])
                [out appendFormat:@"\n%@ %d", item, OWExportedImage(item) != nil];
            else if ([item isKindOfClass:NSDictionary.class]) {
                NSString *slot = [NSString stringWithFormat:@"@page%lu", (unsigned long)[first indexOfObjectIdenticalTo:item]];
                NSString *text = [item description];
                [out appendFormat:@"\n{%@} %@ %d\n%@", [((NSDictionary *)item).allKeys componentsJoinedByString:@","], slot,
                    OWExportedImage(slot) != nil, text.length > 700 ? [text substringToIndex:700] : text];
            }
        }
    }
    return out;
}

static NSString *OWAppName(NSString *identifier) {
    NSString *exported = OWExported()[identifier];
    if ([exported isKindOfClass:NSString.class] && exported.length) return exported;
    Class cls = NSClassFromString(@"LSApplicationProxy");
    if (![cls respondsToSelector:@selector(applicationProxyForIdentifier:)]) return nil;
    return [[cls applicationProxyForIdentifier:identifier] localizedName];
}

static UILabel *OWText(NSString *text, CGFloat size, UIFontWeight weight, CGRect frame) {
    UILabel *l = [[UILabel alloc] initWithFrame:frame];
    l.text = text;
    l.font = [UIFont systemFontOfSize:size weight:weight];
    l.textColor = UIColor.whiteColor;
    l.textAlignment = NSTextAlignmentCenter;
    return l;
}

// Значок «Календаря» с сегодняшним числом, как на настоящем экране
static UIView *OWCalendarIcon(CGRect frame) {
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 60, 60)];
    v.backgroundColor = UIColor.whiteColor;
    v.layer.cornerRadius = 13.5;
    NSDateFormatter *f = [NSDateFormatter new];
    [f setLocalizedDateFormatFromTemplate:@"EEE"];
    UILabel *day = OWText([f stringFromDate:NSDate.date].uppercaseString, 11, UIFontWeightSemibold, CGRectMake(0, 7, 60, 13));
    day.textColor = UIColor.systemRedColor;
    [v addSubview:day];
    NSInteger number = [NSCalendar.currentCalendar component:NSCalendarUnitDay fromDate:NSDate.date];
    UILabel *date = OWText([NSString stringWithFormat:@"%ld", (long)number], 37, UIFontWeightLight, CGRectMake(0, 18, 60, 40));
    date.textColor = UIColor.blackColor;
    [v addSubview:date];
    v.transform = CGAffineTransformMakeScale(frame.size.width / 60, frame.size.height / 60);
    v.center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    return v;
}

static UIView *OWAppIcon(NSString *identifier, CGRect frame) {
    if ([identifier isEqualToString:@"com.apple.mobilecal"]) return OWCalendarIcon(frame);
    UIImageView *v = [[UIImageView alloc] initWithFrame:frame];
    UIImage *ready = OWExportedImage(identifier);
    if (ready) {
        v.image = ready;
        v.layer.cornerRadius = frame.size.width * 0.225;
        v.clipsToBounds = YES;
        return v;
    }
    if ([UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)])
        v.image = [UIImage _applicationIconImageForBundleIdentifier:identifier format:2 scale:UIScreen.mainScreen.scale];
    if (!v.image) {
        v.backgroundColor = [UIColor colorWithWhite:1 alpha:0.35];
        v.layer.cornerRadius = frame.size.width * 0.225;
    }
    return v;
}

static UIView *OWFolderIcon(NSDictionary *folder, CGRect frame) {
    UIView *v = [[UIView alloc] initWithFrame:frame];
    v.backgroundColor = [UIColor colorWithWhite:0.85 alpha:0.55];
    v.layer.cornerRadius = 13.5;
    NSArray *lists = folder[@"iconLists"];
    NSArray *first = nil;
    if ([lists isKindOfClass:NSArray.class]) {
        for (id list in lists) {
            if (![list isKindOfClass:NSArray.class] || ![(NSArray *)list count]) continue;
            first = list;
            break;
        }
    }
    NSInteger i = 0;
    for (id item in first) {
        if (i >= 9) break;
        NSString *identifier = OWItemIdentifier(item);
        if (!identifier) continue;
        [v addSubview:OWAppIcon(identifier, CGRectMake(7 + (i % 3) * 16.5, 7 + (i / 3) * 16.5, 13, 13))];
        i++;
    }
    return v;
}

static void OWPlaceItem(UIView *page, id item, NSInteger slot, CGRect frame, BOOL named) {
    NSString *name = nil;
    if ([item isKindOfClass:NSString.class]) {
        [page addSubview:OWAppIcon(item, frame)];
        name = OWAppName(item);
    } else if ([item isKindOfClass:NSDictionary.class]) {
        id lists = ((NSDictionary *)item)[@"iconLists"];
        BOOL folder = [lists isKindOfClass:NSArray.class] && [(NSArray *)lists count];
        NSString *identifier = folder ? nil : OWItemIdentifier(item);
        // необычный значок: берём картинку, которую SpringBoard нарисовал для этого места
        NSString *place = !folder && slot >= 0 ? [NSString stringWithFormat:@"@page%ld", (long)slot] : nil;
        if (place && OWExportedImage(place) && !(identifier && OWExportedImage(identifier))) identifier = place;
        if (identifier) {
            [page addSubview:OWAppIcon(identifier, frame)];
            name = OWAppName(identifier);
        } else {
            [page addSubview:OWFolderIcon(item, frame)];
        }
        id title = ((NSDictionary *)item)[@"displayName"];
        if ([title isKindOfClass:NSString.class]) name = title;
    }
    if (!named || !name) return;
    UILabel *l = OWText(name, 12, UIFontWeightRegular, CGRectMake(frame.origin.x - 10, CGRectGetMaxY(frame) + 4, frame.size.width + 20, 15));
    l.layer.shadowOpacity = 0.35;
    l.layer.shadowRadius = 2;
    l.layer.shadowOffset = CGSizeMake(0, 1);
    [page addSubview:l];
}

// Уменьшенный экран: рисуем в натуральную величину и масштабируем целиком
static UIView *OWPageIn(UIView *box) {
    CGSize screen = UIScreen.mainScreen.bounds.size;
    CGFloat k = box.bounds.size.width / screen.width;
    UIView *page = [[UIView alloc] initWithFrame:CGRectMake(0, 0, screen.width, screen.height)];
    page.transform = CGAffineTransformMakeScale(k, k);
    page.center = CGPointMake(screen.width * k / 2, screen.height * k / 2);
    [box addSubview:page];
    return page;
}

UIView *OWHomeOverlay(CGSize size) {
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, size.width, size.height)];
    box.userInteractionEnabled = NO;
    box.clipsToBounds = YES;
    UIView *page = OWPageIn(box);
    CGSize screen = page.bounds.size;
    NSDictionary *state = OWIconState();
    NSArray *lists = state[@"iconLists"];
    NSArray *first = [lists isKindOfClass:NSArray.class] && lists.count ? lists.firstObject : nil;
    NSArray *dockItems = state[@"buttonBar"];
    if (![first isKindOfClass:NSArray.class]) first = @[@"com.apple.mobilecal", @"com.apple.mobileslideshow", @"com.apple.camera",
        @"com.apple.mobiletimer", @"com.apple.Maps", @"com.apple.weather", @"com.apple.mobilenotes", @"com.apple.AppStore", @"com.apple.Preferences"];
    if (![dockItems isKindOfClass:NSArray.class]) dockItems = @[@"com.apple.mobilephone", @"com.apple.mobilesafari", @"com.apple.MobileSMS", @"com.apple.Music"];

    CGFloat side = 60, gapX = (screen.width - 4 * side) / 5;
    BOOL used[6][4] = {{NO}};
    for (id item in first) {
        NSInteger w = 1, h = 1;
        BOOL widget = NO;
        if ([item isKindOfClass:NSDictionary.class]) {
            id grid = ((NSDictionary *)item)[@"gridSize"];
            if ([grid isKindOfClass:NSString.class]) {
                widget = YES;
                w = [grid isEqualToString:@"small"] ? 2 : 4;
                h = [grid isEqualToString:@"large"] ? 4 : 2;
            }
        }
        BOOL placed = NO;
        for (NSInteger r = 0; r + h <= 6 && !placed; r++) {
            for (NSInteger c = 0; c + w <= 4 && !placed; c++) {
                BOOL vacant = YES;
                for (NSInteger y = r; y < r + h; y++)
                    for (NSInteger x = c; x < c + w; x++) if (used[y][x]) vacant = NO;
                if (!vacant) continue;
                for (NSInteger y = r; y < r + h; y++)
                    for (NSInteger x = c; x < c + w; x++) used[y][x] = YES;
                placed = YES;
                CGRect frame = CGRectMake(gapX + c * (side + gapX), 28 + r * 88, side, side);
                if (widget) {
                    frame.size = CGSizeMake(w * side + (w - 1) * gapX, (h - 1) * 88 + side);
                    UIView *v = [[UIView alloc] initWithFrame:frame];
                    v.backgroundColor = [UIColor colorWithWhite:1 alpha:0.8];
                    v.layer.cornerRadius = 20;
                    [page addSubview:v];
                } else {
                    OWPlaceItem(page, item, (NSInteger)[first indexOfObjectIdenticalTo:item], frame, YES);
                }
            }
        }
    }
    UIVisualEffectView *dock = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleLight]];
    dock.frame = CGRectMake(0, screen.height - 96, screen.width, 96);
    [page addSubview:dock];
    NSInteger n = MIN((NSInteger)dockItems.count, 4);
    CGFloat x0 = (screen.width - (n * side + (n - 1) * gapX)) / 2;
    for (NSInteger i = 0; i < n; i++)
        OWPlaceItem(page, dockItems[i], -1, CGRectMake(x0 + i * (side + gapX), screen.height - 79, side, side), NO);
    NSInteger pages = MIN((NSInteger)lists.count, 10);
    for (NSInteger i = 0; i < pages; i++) {
        UIView *dot = [[UIView alloc] initWithFrame:CGRectMake((screen.width - (pages * 16 - 9)) / 2 + i * 16, screen.height - 112, 7, 7)];
        dot.backgroundColor = [UIColor colorWithWhite:1 alpha:i == 0 ? 1 : 0.4];
        dot.layer.cornerRadius = 3.5;
        [page addSubview:dot];
    }
    return box;
}

static void OWSymbol(UIView *page, NSString *name, CGRect frame) {
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightSemibold];
    UIImageView *v = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:name withConfiguration:config]];
    v.tintColor = UIColor.whiteColor;
    v.contentMode = UIViewContentModeScaleAspectFit;
    v.frame = frame;
    [page addSubview:v];
}

UIView *OWStatusOverlay(CGSize size, BOOL home) {
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, size.width, size.height)];
    box.userInteractionEnabled = NO;
    box.clipsToBounds = YES;
    UIView *page = OWPageIn(box);
    CGSize screen = page.bounds.size;
    OWSymbol(page, @"cellularbars", CGRectMake(6, 3, 18, 14));
    OWSymbol(page, @"wifi", CGRectMake(29, 3, 18, 14));
    UIDevice *device = UIDevice.currentDevice;
    device.batteryMonitoringEnabled = YES;
    float level = device.batteryLevel;
    BOOL charging = device.batteryState == UIDeviceBatteryStateCharging || device.batteryState == UIDeviceBatteryStateFull;
    NSString *battery = charging ? @"battery.100.bolt" : (level < 0 || level > 0.85 ? @"battery.100" :
        (level > 0.6 ? @"battery.75" : (level > 0.35 ? @"battery.50" : @"battery.25")));
    OWSymbol(page, battery, CGRectMake(screen.width - 34, 3, 28, 14));
    if (home) {
        NSDateFormatter *f = [NSDateFormatter new];
        f.timeStyle = NSDateFormatterShortStyle;
        [page addSubview:OWText([f stringFromDate:NSDate.date], 12, UIFontWeightSemibold, CGRectMake(screen.width / 2 - 45, 3, 90, 15))];
    } else {
        // точка страницы и значок камеры внизу экрана блокировки
        UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(screen.width / 2 - 13, screen.height - 14, 7, 7)];
        dot.backgroundColor = UIColor.whiteColor;
        dot.layer.cornerRadius = 3.5;
        [page addSubview:dot];
        OWSymbol(page, @"camera.fill", CGRectMake(screen.width / 2 + 2, screen.height - 18, 18, 14));
    }
    return box;
}

void OWBarStyle(UIViewController *controller) {
    UINavigationBarAppearance *a = [UINavigationBarAppearance new];
    [a configureWithDefaultBackground];
    controller.navigationItem.scrollEdgeAppearance = a;
    controller.navigationItem.standardAppearance = a;
}
