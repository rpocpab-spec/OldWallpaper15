// Плеер на экране блокировки и в шторке в виде iOS 13.4.1.
// В iOS 17 его показывает отдельный системный процесс MediaRemoteUI (MRULockscreenViewController):
// поверх системного вида рисуется свой, а данные и команды идут через MediaRemote.
#import <UIKit/UIKit.h>
#import <MediaPlayer/MediaPlayer.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <notify.h>

static const CGFloat kOWPlayerHeight = 220;
static int sPlayerToken = NOTIFY_TOKEN_INVALID;

// для отчёта: 1 — класс найден, 2 — плеер нарисован; младшие 16 бит — высота
static void OWPlayerMark(uint64_t flags, CGFloat height) {
    if (sPlayerToken == NOTIFY_TOKEN_INVALID) return;
    uint64_t springboard = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"] ? 4 : 0;
    notify_set_state(sPlayerToken, ((flags | springboard) << 16) | ((uint64_t)MAX(height, 0) & 0xFFFF));
}

NSString *OWPlayerReport(void) {
    uint64_t state = 0;
    if (sPlayerToken != NOTIFY_TOKEN_INVALID) notify_get_state(sPlayerToken, &state);
    return [NSString stringWithFormat:@"player: flags=%llu height=%llu\n", state >> 16, state & 0xFFFF];
}

static void *OWRemote(const char *name) {
    static void *library;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        library = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    });
    return library ? dlsym(library, name) : NULL;
}

// 2 — пуск и пауза, 4 — следующая, 5 — предыдущая
static void OWCommand(int command) {
    Boolean (*send)(int, id) = (Boolean (*)(int, id))OWRemote("MRMediaRemoteSendCommand");
    if (send) send(command, nil);
}

static UIImage *OWSymbol(NSString *name, CGFloat size) {
    return [UIImage systemImageNamed:name
        withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightRegular]];
}

static NSString *OWClockText(double seconds) {
    NSInteger value = (NSInteger)MAX(seconds, 0);
    if (value >= 3600)
        return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)(value / 3600), (long)(value / 60 % 60), (long)(value % 60)];
    return [NSString stringWithFormat:@"%ld:%02ld", (long)(value / 60), (long)(value % 60)];
}

// тонкая полоска перемотки, как на iOS 13
@interface OW13TimeSlider : UISlider
@end
@implementation OW13TimeSlider
- (CGRect)trackRectForBounds:(CGRect)bounds {
    return CGRectMake(0, CGRectGetMidY(bounds) - 1.5, bounds.size.width, 3);
}
@end

@interface OW13Player : UIView
@property (nonatomic, weak) UIView *system;
@end

@implementation OW13Player {
    UIImageView *_artwork, *_quiet, *_loud;
    UILabel *_title, *_artist, *_elapsed, *_remaining;
    UIButton *_route, *_back, *_play, *_next;
    OW13TimeSlider *_time;
    MPVolumeView *_volume;
    NSTimer *_timer;
    NSData *_picture;
}

- (UILabel *)labelWithFont:(UIFont *)font alpha:(CGFloat)alpha {
    UILabel *label = [UILabel new];
    label.font = font;
    label.textColor = [UIColor colorWithWhite:1 alpha:alpha];
    [self addSubview:label];
    return label;
}

- (UIButton *)buttonWithSymbol:(NSString *)name size:(CGFloat)size action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.tintColor = UIColor.whiteColor;
    [button setImage:OWSymbol(name, size) forState:UIControlStateNormal];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:button];
    return button;
}

- (UIImageView *)iconWithSymbol:(NSString *)name {
    UIImageView *view = [[UIImageView alloc] initWithImage:OWSymbol(name, 13)];
    view.tintColor = [UIColor colorWithWhite:1 alpha:0.6];
    view.contentMode = UIViewContentModeCenter;
    [self addSubview:view];
    return view;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _artwork = [UIImageView new];
    _artwork.clipsToBounds = YES;
    _artwork.layer.cornerRadius = 4;
    _artwork.layer.cornerCurve = kCACornerCurveContinuous;
    _artwork.backgroundColor = [UIColor colorWithWhite:1 alpha:0.15];
    _artwork.tintColor = [UIColor colorWithWhite:1 alpha:0.5];
    [self addSubview:_artwork];
    _title = [self labelWithFont:[UIFont systemFontOfSize:17 weight:UIFontWeightSemibold] alpha:1];
    _artist = [self labelWithFont:[UIFont systemFontOfSize:17] alpha:0.6];
    UIFont *digits = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightRegular];
    _elapsed = [self labelWithFont:digits alpha:0.6];
    _remaining = [self labelWithFont:digits alpha:0.6];
    _remaining.textAlignment = NSTextAlignmentRight;

    _time = [OW13TimeSlider new];
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(7, 7)];
    UIImage *knob = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIColor whiteColor] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 7, 7)] fill];
    }];
    [_time setThumbImage:knob forState:UIControlStateNormal];
    _time.minimumTrackTintColor = [UIColor colorWithWhite:1 alpha:0.7];
    _time.maximumTrackTintColor = [UIColor colorWithWhite:1 alpha:0.2];
    [_time addTarget:self action:@selector(seek) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside];
    [self addSubview:_time];

    _route = [self buttonWithSymbol:@"airplayaudio" size:18 action:@selector(route)];
    _back = [self buttonWithSymbol:@"backward.fill" size:22 action:@selector(back)];
    _play = [self buttonWithSymbol:@"play.fill" size:32 action:@selector(play)];
    _next = [self buttonWithSymbol:@"forward.fill" size:22 action:@selector(next)];
    _quiet = [self iconWithSymbol:@"speaker.fill"];
    _loud = [self iconWithSymbol:@"speaker.wave.3.fill"];
    _volume = [MPVolumeView new];
    _volume.showsRouteButton = NO;
    _volume.tintColor = [UIColor colorWithWhite:1 alpha:0.7];
    [self addSubview:_volume];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width, height = self.bounds.size.height, side = 16;
    BOOL tall = height >= 190;
    CGFloat art = tall ? 60 : 48, top = tall ? 16 : 8;
    _artwork.frame = CGRectMake(side, top, art, art);
    _route.frame = CGRectMake(width - side - 28, top + art / 2 - 14, 28, 28);
    CGFloat textX = side + art + 12, textWidth = width - side - 36 - textX;
    _title.frame = CGRectMake(textX, top + art / 2 - 21, textWidth, 21);
    _artist.frame = CGRectMake(textX, top + art / 2 + 1, textWidth, 21);

    // три ряда под обложкой делят оставшуюся высоту поровну
    CGFloat gap = MAX((height - top - art - 108 - 10) / 3, 0);
    CGFloat y = top + art + gap;
    _time.frame = CGRectMake(side, y, width - side * 2, 20);
    _elapsed.frame = CGRectMake(side, y + 19, 60, 14);
    _remaining.frame = CGRectMake(width - side - 60, y + 19, 60, 14);
    y += 34 + gap;
    _back.frame = CGRectMake(width / 2 - 106, y, 60, 44);
    _play.frame = CGRectMake(width / 2 - 30, y, 60, 44);
    _next.frame = CGRectMake(width / 2 + 46, y, 60, 44);
    y += 44 + gap;
    _quiet.frame = CGRectMake(side, y + 1, 28, 28);
    _loud.frame = CGRectMake(width - side - 28, y + 1, 28, 28);
    _volume.frame = CGRectMake(side + 36, y + 5, width - side * 2 - 72, 22);
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [_timer invalidate];
    _timer = nil;
    if (!self.window) return;
    __weak OW13Player *weakSelf = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer) {
        [weakSelf refresh];
    }];
    [self refresh];
}

- (void)refresh {
    // система время от времени снова показывает свои части
    for (UIView *other in self.system.subviews) if (other != self && !other.hidden) other.hidden = YES;
    void (*ask)(dispatch_queue_t, void (^)(CFDictionaryRef)) =
        (void (*)(dispatch_queue_t, void (^)(CFDictionaryRef)))OWRemote("MRMediaRemoteGetNowPlayingInfo");
    if (!ask) return;
    __weak OW13Player *weakSelf = self;
    ask(dispatch_get_main_queue(), ^(CFDictionaryRef info) {
        [weakSelf show:(__bridge NSDictionary *)info];
    });
}

- (void)show:(NSDictionary *)info {
    NSString *title = info[@"kMRMediaRemoteNowPlayingInfoTitle"];
    _title.text = title.length ? title : @"Not Playing";
    _artist.text = info[@"kMRMediaRemoteNowPlayingInfoArtist"] ?: info[@"kMRMediaRemoteNowPlayingInfoAlbum"];
    NSData *picture = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
    if (picture != _picture && ![picture isEqual:_picture]) {
        _picture = picture;
        UIImage *image = picture ? [UIImage imageWithData:picture] : nil;
        _artwork.image = image ?: OWSymbol(@"music.note", 24);
        _artwork.contentMode = image ? UIViewContentModeScaleAspectFill : UIViewContentModeCenter;
    } else if (!_artwork.image) {
        _artwork.image = OWSymbol(@"music.note", 24);
        _artwork.contentMode = UIViewContentModeCenter;
    }
    double duration = [info[@"kMRMediaRemoteNowPlayingInfoDuration"] doubleValue];
    double elapsed = [info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"] doubleValue];
    double rate = [info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] doubleValue];
    NSDate *stamp = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
    if (rate > 0 && [stamp isKindOfClass:NSDate.class]) elapsed += -stamp.timeIntervalSinceNow * rate;
    if (duration > 0) elapsed = MIN(elapsed, duration);
    [_play setImage:OWSymbol(rate > 0 ? @"pause.fill" : @"play.fill", 32) forState:UIControlStateNormal];
    _time.enabled = duration > 0;
    if (_time.tracking) return;
    _time.maximumValue = duration > 0 ? duration : 1;
    _time.value = duration > 0 ? elapsed : 0;
    _elapsed.text = duration > 0 ? OWClockText(elapsed) : @"--:--";
    _remaining.text = duration > 0 ? [@"-" stringByAppendingString:OWClockText(duration - elapsed)] : @"--:--";
}

- (void)seek {
    void (*move)(double) = (void (*)(double))OWRemote("MRMediaRemoteSetElapsedTime");
    if (move) move(_time.value);
}

- (void)back { OWCommand(5); }
- (void)play { OWCommand(2); }
- (void)next { OWCommand(4); }

// выбор устройства открывает системная кнопка, спрятанная под плеером
- (void)route {
    for (NSString *part in @[@"transportControlsView", @"headerView"]) {
        SEL get = NSSelectorFromString(part), button = NSSelectorFromString(@"routingButton");
        if (![self.system respondsToSelector:get]) continue;
        id holder = ((id (*)(id, SEL))[self.system methodForSelector:get])(self.system, get);
        if (![holder respondsToSelector:button]) continue;
        id control = ((id (*)(id, SEL))[holder methodForSelector:button])(holder, button);
        if (![control isKindOfClass:UIControl.class]) continue;
        [(UIControl *)control sendActionsForControlEvents:UIControlEventTouchUpInside];
        return;
    }
}
@end

static char kOWPlayerKey;

// когда система предлагает, что включить, оставляем её вид
static BOOL OWSuggesting(UIView *view) {
    SEL selector = NSSelectorFromString(@"showSuggestionsView");
    if (![view respondsToSelector:selector]) return NO;
    return ((BOOL (*)(id, SEL))[view methodForSelector:selector])(view, selector);
}

static void OWDressPlayer(UIViewController *controller) {
    UIView *view = controller.viewIfLoaded;
    if (!view) return;
    OW13Player *player = objc_getAssociatedObject(controller, &kOWPlayerKey);
    if (OWSuggesting(view)) {
        if (player) {
            [player removeFromSuperview];
            for (UIView *other in view.subviews) other.hidden = NO;
        }
        return;
    }
    if (!player) {
        player = [[OW13Player alloc] initWithFrame:view.bounds];
        objc_setAssociatedObject(controller, &kOWPlayerKey, player, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    player.system = view;
    if (player.superview != view) [view addSubview:player];
    [view bringSubviewToFront:player];
    for (UIView *other in view.subviews) if (other != player) other.hidden = YES;
    if (!CGRectEqualToRect(player.frame, view.bounds)) player.frame = view.bounds;
    OWPlayerMark(3, view.bounds.size.height);
}

%group OWPlayer

%hook MRULockscreenViewController
- (void)viewDidLayoutSubviews {
    %orig;
    OWDressPlayer((UIViewController *)self);
}
- (void)updatePreferredContentSize {
    %orig;
    UIViewController *controller = (UIViewController *)self;
    CGSize size = controller.preferredContentSize;
    if (size.height > 0 && !OWSuggesting(controller.viewIfLoaded))
        controller.preferredContentSize = CGSizeMake(size.width, kOWPlayerHeight);
}
%end

%hook MRULockscreenView
- (CGSize)sizeThatFits:(CGSize)limit {
    CGSize size = %orig;
    if (size.height > 0 && !OWSuggesting((UIView *)self)) size.height = kOWPlayerHeight;
    return size;
}
%end

%end

%ctor {
    notify_register_check("com.local.oldwallpaper15.player", &sPlayerToken);
    if (!NSClassFromString(@"MRULockscreenViewController")) return;
    %init(OWPlayer);
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) OWPlayerMark(1, 0);
}
