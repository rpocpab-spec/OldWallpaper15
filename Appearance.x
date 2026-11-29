// «Экран и яркость» как в iOS 13: старые миниатюры оформления, без «Размер текста» и «Жирный шрифт»
#import <UIKit/UIKit.h>
#import <dlfcn.h>

static NSString *const kOWAppearance = @"/var/jb/Library/OldWallpaper15/Appearance";

@interface DBSDeviceAppearanceOptionView : UIView
- (id)_previewImageView;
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

%group OWDisplay

%hook DBSDeviceAppearanceOptionView
- (void)layoutSubviews {
    %orig;
    OWDressOptions(self);
}
- (void)_updateViewForCurrentInterfaceStyle:(long long)style {
    %orig;
    OWDressOptions(self);
}
%end

%hook DBSSettingsController
- (id)specifiers {
    id specifiers = %orig;
    OWFilter(specifiers);
    return specifiers;
}
%end

%end

%ctor {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.Preferences"]) return;
    // страница подгружается настройками позже, поэтому загружаем её библиотеку заранее
    if (!dlopen("/System/Library/PrivateFrameworks/Settings/DisplayAndBrightnessSettings.framework/DisplayAndBrightnessSettings", RTLD_NOW)) return;
    %init(OWDisplay);
}
