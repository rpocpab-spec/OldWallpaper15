#import <UIKit/UIKit.h>
#import "OWFeatures.h"
#import <CoreFoundation/CoreFoundation.h>

// Фон Safari. В iOS 17 за вкладками и стартовой страницей — системные размытые обои.
// Ставим под интерфейс обои твика с размытием, как на экране звонка.
// Обои передаёт SpringBoard через домен настроек com.apple.mobilesafari (ключи OW15Home, OW15Lock, ...Dark, OW15Style).

static const NSInteger kOWSafariTag = 0x0F18;

static UIImage *OWSafariWallpaper(BOOL dark) {
    NSArray *names = dark ? @[@"HomeDark", @"Home", @"LockDark", @"Lock"] : @[@"Home", @"Lock"];
    for (NSString *name in names) {
        NSData *data = CFBridgingRelease(CFPreferencesCopyAppValue(
            (__bridge CFStringRef)[@"OW15" stringByAppendingString:name], CFSTR("com.apple.mobilesafari")));
        if ([data isKindOfClass:NSData.class]) {
            UIImage *image = [UIImage imageWithData:data];
            if (image) return image;
        }
    }
    return nil;
}

static BOOL OWSafariDark(UIView *view) {
    id style = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("OW15Style"), CFSTR("com.apple.mobilesafari")));
    if ([style isKindOfClass:NSString.class]) return [style isEqualToString:@"dark"];
    return view.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
}

static BOOL OWSafariScreenName(NSString *name) {
    for (NSString *part in @[@"StartPage", @"TabOverview", @"TabSwitcher", @"TabCollection", @"TabGrid"])
        if ([name containsString:part]) return YES;
    return NO;
}

// полноэкранные системные подложки (размытые обои, градиент) прячем, остальное не трогаем
static void OWSafariHide(UIView *root, UIView *keep, CGSize size, int depth) {
    for (UIView *view in root.subviews) {
        if (view == keep) continue;
        NSString *name = NSStringFromClass(view.class);
        BOOL big = view.bounds.size.width >= size.width * 0.9 && view.bounds.size.height >= size.height * 0.9;
        if (big && !view.hidden && ([name containsString:@"BackgroundImage"] || [name containsString:@"Wallpaper"]
                                     || [name containsString:@"BackgroundView"] || [name containsString:@"BackdropView"]))
            view.hidden = YES;
        else if (depth > 0 && ![view isKindOfClass:UIScrollView.class]) OWSafariHide(view, keep, size, depth - 1);
    }
}

static void OWSafariBackdrop(UIView *root) {
    if (!root || root.bounds.size.width < 100) return;
    BOOL dark = OWSafariDark(root);
    UIImage *image = OWSafariWallpaper(dark);
    if (!image) return;
    UIImageView *backdrop = (UIImageView *)[root viewWithTag:kOWSafariTag];
    if (!backdrop) {
        backdrop = [[UIImageView alloc] init];
        backdrop.tag = kOWSafariTag;
        backdrop.contentMode = UIViewContentModeScaleAspectFill;
        backdrop.clipsToBounds = YES;
        backdrop.userInteractionEnabled = NO;
        UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:
            [UIBlurEffect effectWithStyle:dark ? UIBlurEffectStyleDark : UIBlurEffectStyleLight]];
        blur.tag = kOWSafariTag + 1;
        blur.frame = backdrop.bounds;
        blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [backdrop addSubview:blur];
        [root insertSubview:backdrop atIndex:0];
    }
    if (backdrop.image != image) backdrop.image = image;
    UIVisualEffectView *blur = (UIVisualEffectView *)[backdrop viewWithTag:kOWSafariTag + 1];
    blur.effect = [UIBlurEffect effectWithStyle:dark ? UIBlurEffectStyleDark : UIBlurEffectStyleLight];
    if (!CGRectEqualToRect(backdrop.frame, root.bounds)) backdrop.frame = root.bounds;
    if (root.subviews.firstObject != backdrop) [root sendSubviewToBack:backdrop];
    OWSafariHide(root, backdrop, root.bounds.size, 6);
}

// трёхпальцевое удержание копирует иерархию окна в буфер обмена: так видно, какие классы рисуют фон
@interface OWSafariDump : NSObject <UIGestureRecognizerDelegate>
@end

static void OWSafariWalk(UIView *view, NSInteger depth, NSMutableString *out) {
    if (out.length > 50000 || depth > 30) return;
    CGRect r = [view convertRect:view.bounds toView:nil];
    [out appendFormat:@"%*s%@ %.0f %.0f %.0fx%.0f%@\n", (int)depth, "", NSStringFromClass(view.class),
        r.origin.x, r.origin.y, r.size.width, r.size.height, view.hidden ? @" hidden" : @""];
    if (view.hidden) return;
    for (UIView *child in view.subviews) OWSafariWalk(child, depth + 1, out);
}

@implementation OWSafariDump
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}
- (void)held:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan || ![gesture.view isKindOfClass:UIWindow.class]) return;
    NSMutableString *out = [NSMutableString stringWithString:@"OW safari snapshot\n"];
    OWSafariWalk(gesture.view, 0, out);
    UIPasteboard.generalPasteboard.string = out;
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
}
@end

%group OWSafariBackground
%hook UIViewController
- (void)viewDidLayoutSubviews {
    %orig;
    if (self.isViewLoaded && OWSafariScreenName(NSStringFromClass(self.class))) OWSafariBackdrop(self.view);
}
%end
%end

%ctor {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.mobilesafari"]) return;
    if (!OWFeatureOn(@"safari")) return;
    static OWSafariDump *target;
    target = [OWSafariDump new];
    [NSNotificationCenter.defaultCenter addObserverForName:UIWindowDidBecomeVisibleNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
        UIWindow *window = note.object;
        if (![window isKindOfClass:UIWindow.class]) return;
        for (UIGestureRecognizer *gesture in window.gestureRecognizers)
            if ([gesture.delegate isKindOfClass:OWSafariDump.class]) return;
        UILongPressGestureRecognizer *held = [[UILongPressGestureRecognizer alloc] initWithTarget:target action:@selector(held:)];
        held.numberOfTouchesRequired = 3;
        held.minimumPressDuration = 1.0;
        held.cancelsTouchesInView = NO;
        held.delegate = target;
        [window addGestureRecognizer:held];
    }];
    %init(OWSafariBackground);
}
