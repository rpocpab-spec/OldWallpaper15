// Значки статус-бара в шторке и на экране «Домой», как в iOS 13.4.1. Имена символов в обеих системах
// совпадают, а рисунки разные, поэтому берутся из набора CoreGlyphs самой 13.4.1: он остаётся
// настоящим набором символов, и размер значка система подбирает как обычно.
// Геопозиция и VPN в 13.4.1 — готовые картинки из Artwork.bundle (UIKitCore).
#import <UIKit/UIKit.h>
#import <objc/message.h>

static NSString *const kOWStatus = @"/var/jb/Library/OldWallpaper15/Status";

static UIImage *OWStatusArt(NSString *name) {
    NSString *path = [kOWStatus stringByAppendingFormat:@"/%@@2x.png", name];
    NSData *data = [NSData dataWithContentsOfFile:path];
    UIImage *image = data ? [UIImage imageWithData:data scale:2] : nil;
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static UIImage *OWStatusGlyph(NSString *name) {
    static NSArray *bundles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *found = [NSMutableArray array];
        for (NSString *file in @[@"CoreGlyphs.bundle", @"CoreGlyphsPrivate.bundle"]) {
            NSBundle *bundle = [NSBundle bundleWithPath:[kOWStatus stringByAppendingPathComponent:file]];
            if (bundle) [found addObject:bundle];
        }
        bundles = found;
    });
    for (NSBundle *bundle in bundles) {
        UIImage *image = [UIImage imageNamed:name inBundle:bundle withConfiguration:nil];
        if (image) return image;
    }
    return nil;
}

static NSString *OWStatusName(id item, NSString *method, id update) {
    SEL selector = NSSelectorFromString(method);
    if (![item respondsToSelector:selector]) return nil;
    id name = ((id (*)(id, SEL, id))objc_msgSend)(item, selector, update);
    return [name isKindOfClass:NSString.class] ? name : nil;
}

%group OWStatus

%hook _UIStatusBarIndicatorItem
- (id)imageForUpdate:(id)update {
    id original = %orig;
    if (!original) return original;
    NSString *symbol = OWStatusName(self, @"systemImageNameForUpdate:", update);
    UIImage *old = nil;
    if ([symbol isEqualToString:@"location.fill"]) old = OWStatusArt(@"Black_Location");
    else if ([symbol isEqualToString:@"location"]) old = OWStatusArt(@"Black_Geofence");
    else if (symbol) old = OWStatusGlyph(symbol);
    else if ([OWStatusName(self, @"imageNameForUpdate:", update) isEqualToString:@"VPN"]) old = OWStatusArt(@"Black_VPN");
    return old ?: original;
}
%end

%end

%ctor {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
    %init(OWStatus);
}
