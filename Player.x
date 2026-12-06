// Плеер на экране блокировки и в шторке в виде iOS 13.4.1.
// В iOS 17 его показывает отдельный системный процесс MediaRemoteUI (MRULockscreenViewController):
// поверх системного вида рисуется свой, а данные и команды идут через MediaRemote.
#import <UIKit/UIKit.h>
#import "OWFeatures.h"
#import <MediaPlayer/MediaPlayer.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <notify.h>

// высота и все положения сняты со снимков плеера iOS 13 на экране 375 pt
static const CGFloat kOWPlayerHeight = 262;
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

// окно выбора устройства рисует SpringBoard: плеер просит его уведомлением и по этой отметке
// узнаёт, что оно открылось
static const char *kOWPickerAsk = "com.local.oldwallpaper15.routepicker";
static const char *kOWPickerSeen = "com.local.oldwallpaper15.routepicker.shown";
static int sPickerSeen = NOTIFY_TOKEN_INVALID;

CGFloat OWSheetTurn(void);       // SpringBoard.x
BOOL OWReallyLocked(void);       // Notifications.x

static uint64_t OWPickerShows(void) {
    uint64_t count = 0;
    if (sPickerSeen != NOTIFY_TOKEN_INVALID) notify_get_state(sPickerSeen, &count);
    return count;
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

// значок из прошивки iOS 13, растянутый до размера с её плеера; без файла — похожий из системы
static UIImage *OWGlyph(NSString *name, CGFloat width, CGFloat height, NSString *spare) {
    static NSCache *ready;
    if (!ready) ready = [NSCache new];
    NSString *key = [NSString stringWithFormat:@"%@ %g %g", name, width, height];
    UIImage *cached = [ready objectForKey:key];
    if (cached) return cached;
    NSString *path = [NSString stringWithFormat:@"/var/jb/Library/OldWallpaper15/Player/%@.png", name];
    UIImage *image = [UIImage imageWithContentsOfFile:path];
    if (!image) return OWSymbol(spare, height > 0 ? height : width);
    CGFloat pixels = width > 0 ? CGImageGetWidth(image.CGImage) / width : CGImageGetHeight(image.CGImage) / height;
    UIImage *made = [[UIImage imageWithCGImage:image.CGImage scale:pixels orientation:UIImageOrientationUp]
        imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    [ready setObject:made forKey:key];
    return made;
}

static NSString *OWClockText(double seconds) {
    NSInteger value = (NSInteger)MAX(seconds, 0);
    if (value >= 3600)
        return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)(value / 3600), (long)(value / 60 % 60), (long)(value % 60)];
    return [NSString stringWithFormat:@"%ld:%02ld", (long)(value / 60), (long)(value % 60)];
}

// iOS 17 отдаёт жест экрану блокировки (камера, разблокировка), если элемент плеера не заявит,
// что у него приоритет: так делают системные ползунки и кнопки (проверено по прошивке 17.4.1)
@interface OW13Button : UIButton
@property (nonatomic, assign) BOOL presses;     // кнопка управления: значок поддаётся под пальцем
@end
@implementation OW13Button
- (BOOL)acuis_wantsPriorityOverTargetOfGestureRecognizer:(id)recognizer { return YES; }
// как MediaControlsTransportButton в iOS 13.4.1: значок сжимается до 0,8 за 0,2 с
// и возвращается за 0,47 с
- (void)setHighlighted:(BOOL)highlighted {
    BOOL was = self.highlighted;
    [super setHighlighted:highlighted];
    if (!self.presses || was == highlighted) return;
    [UIView animateWithDuration:highlighted ? 0.2 : 0.47 delay:0 options:UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.imageView.transform = highlighted ? CGAffineTransformMakeScale(0.8, 0.8) : CGAffineTransformIdentity;
    } completion:nil];
}
// UIButton расставляет значок через frame: у сжатого значка это раздуло бы его в 1,25 раза,
// поэтому на время расстановки сжатие снимается
- (void)layoutSubviews {
    UIImageView *glyph = self.imageView;
    CGAffineTransform kept = glyph.transform;
    if (CGAffineTransformIsIdentity(kept)) {
        [super layoutSubviews];
        return;
    }
    [UIView performWithoutAnimation:^{ glyph.transform = CGAffineTransformIdentity; }];
    [super layoutSubviews];
    [UIView performWithoutAnimation:^{ glyph.transform = kept; }];
}
// область нажатия, как у MPButton: на 20 pt шире кнопки
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat spare = self.presses ? -10 : 0;
    return CGRectContainsPoint(CGRectInset(self.bounds, spare, spare), point);
}
@end

// ползунок iOS 13: полоска 3 pt и маленький кружок; тянуть можно с любого места строки
@interface OW13Slider : UIControl
@property (nonatomic, assign) CGFloat value;     // 0...1
- (instancetype)initWithKnob:(CGFloat)size grows:(BOOL)grows;
- (void)paint:(UIColor *)filled rest:(UIColor *)rest knob:(UIColor *)knob shadow:(BOOL)shadow;
@end

@implementation OW13Slider {
    UIView *_rest, *_filled, *_knob;
    CGFloat _size, _startValue, _startX;
    BOOL _grows;
}
- (instancetype)initWithKnob:(CGFloat)size grows:(BOOL)grows {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _size = size;
    _grows = grows;
    _rest = [UIView new];
    _filled = [UIView new];
    _knob = [[UIView alloc] initWithFrame:CGRectMake(0, 0, size, size)];
    _knob.layer.cornerRadius = size / 2;
    for (UIView *part in @[_rest, _filled, _knob]) {
        part.userInteractionEnabled = NO;
        if (part != _knob) part.layer.cornerRadius = 1.5;
        [self addSubview:part];
    }
    return self;
}
- (void)paint:(UIColor *)filled rest:(UIColor *)rest knob:(UIColor *)knob shadow:(BOOL)shadow {
    _filled.backgroundColor = filled;
    _rest.backgroundColor = rest;
    _knob.backgroundColor = knob;
    _knob.layer.shadowColor = UIColor.blackColor.CGColor;
    _knob.layer.shadowOpacity = shadow ? 0.25 : 0;
    _knob.layer.shadowRadius = 3;
    _knob.layer.shadowOffset = CGSizeMake(0, 2);
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width, middle = CGRectGetMidY(self.bounds);
    CGFloat x = _size / 2 + (width - _size) * _value;
    _rest.frame = CGRectMake(0, middle - 1.5, width, 3);
    _filled.frame = CGRectMake(0, middle - 1.5, x, 3);
    _knob.center = CGPointMake(x, middle);
}
- (void)setValue:(CGFloat)value {
    _value = isnan(value) ? 0 : MIN(MAX(value, 0), 1);
    [self setNeedsLayout];
}
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(self.bounds, -14, -6), point);
}
- (BOOL)acuis_wantsPriorityOverTargetOfGestureRecognizer:(id)recognizer { return YES; }
- (void)grow:(BOOL)big {
    if (!_grows) return;
    [UIView animateWithDuration:0.2 animations:^{
        self->_knob.transform = big ? CGAffineTransformMakeScale(2.6, 2.6) : CGAffineTransformIdentity;
    }];
}
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    _startX = [touch locationInView:self].x;
    _startValue = _value;
    [self grow:YES];
    return YES;
}
- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    CGFloat width = MAX(self.bounds.size.width - _size, 1);
    self.value = _startValue + ([touch locationInView:self].x - _startX) / width;
    [self layoutIfNeeded];
    [self sendActionsForControlEvents:UIControlEventValueChanged];
    return YES;
}
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    [self grow:NO];
    [self sendActionsForControlEvents:UIControlEventEditingDidEnd];
}
- (void)cancelTrackingWithEvent:(UIEvent *)event {
    [self grow:NO];
    [self sendActionsForControlEvents:UIControlEventEditingDidEnd];
}
@end

// полоса времени карточки Пункта управления: тонкая линия 3 pt и кружок 7 pt, который под пальцем
// вырастает до 29 pt и отодвигает цифры вниз (как в CC13)
@interface OW13Scrubber : UISlider
@property (nonatomic, weak) UILabel *leftLabel;
@property (nonatomic, weak) UILabel *rightLabel;
@end

@implementation OW13Scrubber {
    UIView *_knob;
    UIViewPropertyAnimator *_spring;
    BOOL _grown;
    CGFloat _startX;
    float _startValue;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    UIImage *clear = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(7, 7)]
        imageWithActions:^(UIGraphicsImageRendererContext *context) {}];
    [self setThumbImage:clear forState:UIControlStateNormal];
    [self setThumbImage:clear forState:UIControlStateHighlighted];
    _knob = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 29, 29)];
    _knob.backgroundColor = UIColor.whiteColor;
    _knob.layer.cornerRadius = 14.5;
    _knob.userInteractionEnabled = NO;
    _knob.transform = CGAffineTransformMakeScale(7.0 / 29.0, 7.0 / 29.0);
    [self addSubview:_knob];
    return self;
}
- (CGRect)trackRectForBounds:(CGRect)bounds {
    return CGRectMake(0, CGRectGetMidY(bounds) - 1.5, bounds.size.width, 3);
}
- (CGRect)thumbRectForBounds:(CGRect)bounds trackRect:(CGRect)rect value:(float)value {
    float span = self.maximumValue - self.minimumValue;
    CGFloat part = span > 0 ? (value - self.minimumValue) / span : 0;
    return CGRectMake(rect.origin.x + part * (rect.size.width - 7), CGRectGetMidY(rect) - 3.5, 7, 7);
}
- (void)placeKnob {
    if (!_knob) return;
    CGRect thumb = [self thumbRectForBounds:self.bounds trackRect:[self trackRectForBounds:self.bounds] value:self.value];
    _knob.center = CGPointMake(CGRectGetMidX(thumb), CGRectGetMidY(thumb));
    [self bringSubviewToFront:_knob];
    [self dodge:self.leftLabel left:YES];
    [self dodge:self.rightLabel left:NO];
}
- (void)dodge:(UILabel *)label left:(BOOL)left {
    if (!label) return;
    CGFloat x = [self convertPoint:_knob.center toView:label.superview].x;
    CGFloat text = label.intrinsicContentSize.width;
    CGFloat edge = label.center.x + (left ? -1 : 1) * (label.bounds.size.width / 2 - text);
    BOOL under = _grown && (left ? x - 14.5 < edge + 5 : x + 14.5 > edge - 5);
    CGFloat drop = under ? 9 : 0;
    if (label.transform.ty == drop) return;
    [UIView animateWithDuration:0.15 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        label.transform = CGAffineTransformMakeTranslation(0, drop);
    } completion:nil];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    [self placeKnob];
}
- (void)setValue:(float)value {
    [super setValue:value];
    [self placeKnob];
}
- (void)grow:(BOOL)big {
    _grown = big;
    [_spring stopAnimation:YES];
    UISpringTimingParameters *timing = [[UISpringTimingParameters alloc] initWithMass:1 stiffness:361 damping:27
                                                                     initialVelocity:CGVectorMake(0, 0)];
    _spring = [[UIViewPropertyAnimator alloc] initWithDuration:0 timingParameters:timing];
    CGFloat k = big ? 1 : 7.0 / 29.0;
    UIView *knob = _knob;
    [_spring addAnimations:^{ knob.transform = CGAffineTransformMakeScale(k, k); }];
    [_spring startAnimation];
    [self placeKnob];
}
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    _startX = [touch locationInView:self].x;
    _startValue = self.value;
    [self grow:YES];
    return YES;
}
- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    CGFloat width = MAX(self.bounds.size.width - 7, 1);
    self.value = _startValue + ([touch locationInView:self].x - _startX) / width
        * (self.maximumValue - self.minimumValue);
    [self sendActionsForControlEvents:UIControlEventValueChanged];
    return YES;
}
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    [self grow:NO];
}
- (void)cancelTrackingWithEvent:(UIEvent *)event {
    [self grow:NO];
}
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(self.bounds, -14, -6), point);
}
@end

static id OWGetObject(id target, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (![target respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))[target methodForSelector:selector])(target, selector);
}

// обложка, уже загруженная системным плеером
static UIImage *OWFindArtwork(UIView *view) {
    if ([view isKindOfClass:UIImageView.class]) {
        UIImage *image = ((UIImageView *)view).image;
        if (image && !image.isSymbolImage && image.size.width >= 40) return image;
    }
    for (UIView *sub in view.subviews) {
        UIImage *image = OWFindArtwork(sub);
        if (image) return image;
    }
    return nil;
}

// ---------- бегущая строка, как MPUMarqueeView из прошивки iOS 13.4.1 ----------
// Задержка 3 с, 30 pt в секунду, между копиями 32 pt, края растворяются на 6 pt, как задаёт
// -[MediaControlsHeaderView layoutTextInAvailableBounds:setFrames:]. Копию рисует
// CAReplicatorLayer; название и исполнитель прокручиваются с общим периодом.
static const CGFloat kOWMarqueeGap = 32, kOWMarqueeFade = 6, kOWMarqueeDelay = 3, kOWMarqueeRate = 30;

@interface OW13MarqueeContent : UIView
@end
@implementation OW13MarqueeContent
+ (Class)layerClass { return CAReplicatorLayer.class; }
@end

@interface OW13Marquee : UIView
@property (nonatomic, readonly) UILabel *label;
@property (nonatomic, copy) NSString *text;
- (CGFloat)distance;
- (void)run:(CFTimeInterval)duration from:(CFTimeInterval)begin;
- (BOOL)runs;
@end

@implementation OW13Marquee {
    OW13MarqueeContent *_content;
    CAGradientLayer *_fade;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.clipsToBounds = YES;
    self.userInteractionEnabled = NO;
    _content = [OW13MarqueeContent new];
    _label = [UILabel new];
    [_content addSubview:_label];
    [self addSubview:_content];
    _fade = [CAGradientLayer layer];
    _fade.colors = @[(id)UIColor.clearColor.CGColor, (id)UIColor.whiteColor.CGColor,
                     (id)UIColor.whiteColor.CGColor, (id)UIColor.clearColor.CGColor];
    _fade.startPoint = CGPointMake(0, 0.5);
    _fade.endPoint = CGPointMake(1, 0.5);
    return self;
}
- (NSString *)text { return _label.text; }
- (void)setText:(NSString *)text {
    if (_label.text == text || [_label.text isEqualToString:text]) return;
    _label.text = text;
    [self setNeedsLayout];
}
// путь одной прокрутки; 0 — строка помещается и стоит на месте
- (CGFloat)distance {
    CGFloat content = ceil(_label.intrinsicContentSize.width);
    // строка помещается, пока она не длиннее самой полосы; прокручиваемая видна на 12 pt короче
    return content > round(self.bounds.size.width) ? content + kOWMarqueeGap : 0;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width, height = self.bounds.size.height, distance = [self distance];
    _content.bounds = self.bounds;
    _content.center = CGPointMake(width / 2, height / 2);
    _label.frame = CGRectMake(kOWMarqueeFade, 0, distance > 0 ? distance - kOWMarqueeGap : width, height);
    // стоящая строка не обрезается краем полосы
    self.clipsToBounds = distance > 0;
    CAReplicatorLayer *copies = (CAReplicatorLayer *)_content.layer;
    copies.instanceCount = distance > 0 ? 2 : 1;
    copies.instanceTransform = CATransform3DMakeTranslation(distance, 0, 0);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _fade.frame = self.bounds;
    _fade.locations = @[@0, @(kOWMarqueeFade / MAX(width, 1)), @(1 - kOWMarqueeFade / MAX(width, 1)), @1];
    self.layer.mask = distance > 0 ? _fade : nil;
    [CATransaction commit];
}
- (void)run:(CFTimeInterval)duration from:(CFTimeInterval)begin {
    [_content.layer removeAnimationForKey:@"marquee"];
    CGFloat distance = [self distance];
    if (distance <= 0) return;
    CAKeyframeAnimation *move = [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"];
    move.values = @[@0, @0, @(-distance), @(-distance)];
    move.keyTimes = @[@0, @(kOWMarqueeDelay / duration), @((kOWMarqueeDelay + distance / kOWMarqueeRate) / duration), @1];
    move.duration = duration;
    move.beginTime = begin;
    move.repeatCount = HUGE_VALF;
    move.removedOnCompletion = NO;
    [_content.layer addAnimation:move forKey:@"marquee"];
}
- (BOOL)runs { return [_content.layer animationForKey:@"marquee"] != nil; }
@end

// ---------- список устройств вывода, как в плеере iOS 13.4.1 ----------
// MPAVRoutingViewController: строки 52 pt, значок 28 pt в 24 pt от края, текст через 16 pt,
// разделители с 69 pt, выделение чёрным на 50 %, у выбранного устройства галочка.
// Системное окно iOS 17 не открывается: у неё берётся только контроллер маршрутов.
static NSString *OWRouteText(id route, NSString *name) {
    SEL get = NSSelectorFromString(name);
    if (![route respondsToSelector:get]) return nil;
    id value = ((id (*)(id, SEL))objc_msgSend)(route, get);
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

static BOOL OWRouteFlag(id route, NSString *name) {
    SEL get = NSSelectorFromString(name);
    return [route respondsToSelector:get] && ((BOOL (*)(id, SEL))objc_msgSend)(route, get);
}

static UIImage *OWRouteIcon(id route) {
    NSString *name = [OWRouteText(route, @"routeName") lowercaseString] ?: @"";
    NSString *asset = @"speaker", *symbol = @"hifispeaker.fill";
    if (OWRouteFlag(route, @"isDeviceRoute") || OWRouteFlag(route, @"isDeviceSpeakerRoute")) {
        asset = @"iphone"; symbol = @"iphone";
    } else if ([name containsString:@"airpods"]) {
        asset = @"airpods"; symbol = @"airpods";
    } else if ([name containsString:@"homepod"]) {
        asset = @"homePod"; symbol = @"homepod.fill";
    } else if ([name containsString:@"apple tv"] || [name containsString:@"appletv"]) {
        asset = @"appleTV"; symbol = @"appletv.fill";
    } else if (!OWRouteFlag(route, @"isAirPlayRoute")) {
        asset = @"genericBluetooth"; symbol = @"headphones";
    }
    UIImage *image = [UIImage imageWithContentsOfFile:
        [NSString stringWithFormat:@"/var/jb/Library/OldWallpaper15/Routes/%@@2x.png", asset]];
    if (!image) image = [UIImage systemImageNamed:symbol];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

// галочка 13.4.1: картинка, вырезанная при сборке из набора символов прошивки (carpng.m).
// По имени её взять нельзя: iOS 17 рисует свою
static UIImage *OWCheckmark(void) {
    static UIImage *ready;
    if (ready) return ready;
    CGImageRef file = [UIImage imageWithContentsOfFile:@"/var/jb/Library/OldWallpaper15/Player/checkmark.png"].CGImage;
    if (!file) return nil;
    ready = [[UIImage imageWithCGImage:file scale:8 orientation:UIImageOrientationUp]
        imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    return ready;
}

@interface OW13RouteCell : UITableViewCell
@end

@implementation OW13RouteCell
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat h = self.contentView.bounds.size.height, w = self.contentView.bounds.size.width;
    self.imageView.frame = CGRectMake(24, (h - 28) / 2, 28, 28);
    CGFloat x = 68, width = w - x - 8;
    if (self.detailTextLabel.text.length) {
        CGFloat top = ceil(self.textLabel.font.lineHeight), bottom = ceil(self.detailTextLabel.font.lineHeight);
        CGFloat y = (h - top - bottom) / 2;
        self.textLabel.frame = CGRectMake(x, y, width, top);
        self.detailTextLabel.frame = CGRectMake(x, y + top, width, bottom);
    } else {
        self.textLabel.frame = CGRectMake(x, 0, width, h);
    }
    // в 13.4.1 галочка сдвинута на 3 pt от обычного места
    self.accessoryView.transform = CGAffineTransformMakeTranslation(-3, 0);
}
@end

@interface OW13Routes : UITableView <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UIColor *ink;
- (void)start;
- (void)stop;
@end

@implementation OW13Routes {
    id _controller;
    NSArray *_routes;
    NSTimer *_poll;
    NSString *_chosen;
    CFTimeInterval _chosenAt;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame style:UITableViewStylePlain])) return nil;
    self.dataSource = self;
    self.delegate = self;
    self.backgroundColor = [UIColor clearColor];
    self.rowHeight = 52;
    self.separatorInset = UIEdgeInsetsMake(0, 69, 0, 0);
    self.tableFooterView = [UIView new];
    return self;
}

- (void)start {
    if (!_controller) {
        Class cls = NSClassFromString(@"MPAVRoutingController");
        SEL make = NSSelectorFromString(@"initWithName:");
        if (![cls instancesRespondToSelector:make]) return;
        _controller = ((id (*)(id, SEL, NSString *))objc_msgSend)([cls alloc], make, @"OldWallpaper15");
    }
    SEL mode = NSSelectorFromString(@"setDiscoveryMode:");
    if ([_controller respondsToSelector:mode]) ((void (*)(id, SEL, NSInteger))objc_msgSend)(_controller, mode, 3);
    [_poll invalidate];
    __weak OW13Routes *weakSelf = self;
    _poll = [NSTimer timerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *timer) {
        OW13Routes *list = weakSelf;
        if (!list) [timer invalidate];
        else if (!list.window) [list stop];
        else [list fetch];
    }];
    [[NSRunLoop mainRunLoop] addTimer:_poll forMode:NSRunLoopCommonModes];
    [self fetch];
}

- (void)stop {
    [_poll invalidate];
    _poll = nil;
    SEL mode = NSSelectorFromString(@"setDiscoveryMode:");
    if ([_controller respondsToSelector:mode]) ((void (*)(id, SEL, NSInteger))objc_msgSend)(_controller, mode, 0);
}

- (void)fetch {
    SEL ask = NSSelectorFromString(@"fetchAvailableRoutesWithCompletionQueue:completionHandler:");
    if (![_controller respondsToSelector:ask]) return;
    __weak OW13Routes *weakSelf = self;
    void (^done)(NSArray *) = ^(NSArray *routes) {
        OW13Routes *list = weakSelf;
        if (list && [routes isKindOfClass:[NSArray class]]) [list show:routes];
    };
    ((void (*)(id, SEL, dispatch_queue_t, id))objc_msgSend)(_controller, ask, dispatch_get_main_queue(), done);
}

- (void)show:(NSArray *)routes {
    if (self.tracking || self.decelerating) return;
    _routes = routes;
    [self reloadData];
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return _routes.count;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"route"];
    if (!cell) {
        cell = [[OW13RouteCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"route"];
        cell.backgroundColor = [UIColor clearColor];
        cell.textLabel.font = [UIFont systemFontOfSize:17];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12];
        cell.imageView.contentMode = UIViewContentModeCenter;
        UIView *selected = [UIView new];
        selected.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
        cell.selectedBackgroundView = selected;
    }
    cell.textLabel.textColor = cell.imageView.tintColor = cell.tintColor = self.ink;
    cell.detailTextLabel.textColor = [self.ink colorWithAlphaComponent:0.5];
    self.separatorColor = [self.ink colorWithAlphaComponent:0.18];
    id route = _routes[path.row];
    cell.textLabel.text = OWRouteText(route, @"routeName");
    cell.imageView.image = OWRouteIcon(route);
    // The tapped row is marked at once; the controller confirms it a little later.
    BOOL picked = OWRouteFlag(route, @"isPicked");
    if (_chosen && CACurrentMediaTime() - _chosenAt < 4)
        picked = [_chosen isEqualToString:OWRouteText(route, @"routeUID") ?: @""];
    cell.accessoryView = picked ? [[UIImageView alloc] initWithImage:OWCheckmark()] : nil;
    cell.accessoryView.tintColor = self.ink;
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    if (path.row >= (NSInteger)_routes.count) return;
    id route = _routes[path.row];
    SEL pick = NSSelectorFromString(@"pickRoute:withPassword:completion:");
    if (![_controller respondsToSelector:pick]) return;
    _chosen = OWRouteText(route, @"routeUID");
    _chosenAt = CACurrentMediaTime();
    void (^done)(void) = ^{};
    ((void (*)(id, SEL, id, id, id))objc_msgSend)(_controller, pick, route, nil, done);
    [self reloadData];
}

@end

@interface OW13Player : UIView
@property (nonatomic, weak) UIView *system;
@property (nonatomic, weak) UIViewController *owner;
@property (nonatomic, assign) BOOL panel;      // этот плеер — содержимое окна выбора устройства
- (void)setPicking:(BOOL)picking animated:(BOOL)animated;
- (void)systemRoute;
@end

// Кнопка AirPlay iOS 13.4.1 — анимированный пакет из прошивки (вместе с кружком). Пока открыт
// список, у неё состояние «playpause» (-[MediaControlsRoutingButtonView _updateGlyphState]),
// переходы записаны в самом пакете.
@interface OW13RouteGlyph : UIView
- (bool)showList:(bool)list animated:(bool)animated;
@end

@implementation OW13RouteGlyph {
    id _package, _states;
    CALayer *_root;
    int _shown;
    BOOL _list;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:CGRectMake(0, 0, 36, 36)])) return nil;
    self.userInteractionEnabled = NO;
    NSURL *file = [NSURL fileURLWithPath:@"/var/jb/Library/OldWallpaper15/Player/AudioRoutingControl-Dark.ca"];
    SEL open = NSSelectorFromString(@"packageWithContentsOfURL:type:options:error:");
    Class packages = NSClassFromString(@"CAPackage"), controllers = NSClassFromString(@"CAStateController");
    if (![packages respondsToSelector:open] || ![controllers instancesRespondToSelector:NSSelectorFromString(@"initWithLayer:")])
        return nil;
    _package = ((id (*)(id, SEL, NSURL *, NSString *, id, NSError **))objc_msgSend)(packages, open, file,
        @"com.apple.coreanimation-bundle", nil, NULL);
    _root = [_package valueForKey:@"rootLayer"];
    if (!_root) return nil;
    self.layer.geometryFlipped = [[_package valueForKey:@"geometryFlipped"] boolValue];
    _root.position = CGPointMake(18, 18);
    [self.layer addSublayer:_root];
    _states = ((id (*)(id, SEL, CALayer *))objc_msgSend)([controllers alloc], NSSelectorFromString(@"initWithLayer:"), _root);
    _shown = -1;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(routeChanged) name:AVAudioSessionRouteChangeNotification object:nil];
    return self;
}
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
// Как в 13.4.1: при смене выхода звука значок плавно переходит в состояние «active» (и обратно)
- (void)routeChanged {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self showList:self->_list animated:YES];
    });
}
// -[MediaControlsRoutingButtonView _updateGlyphState] iOS 13.4.1: режим 0 — состояние «null», 1 — «active» (звук идёт не
// на встроенный динамик: наушники, AirPlay), 2 — «playpause» (открыт список устройств)
// Answers whether the state could be set.
- (bool)showList:(bool)list animated:(bool)animated {
    _list = list;
    bool away = false;
    for (AVAudioSessionPortDescription *port in AVAudioSession.sharedInstance.currentRoute.outputs)
        if (![port.portType hasPrefix:@"BuiltIn"] && ![port.portType isEqualToString:AVAudioSessionPortBuiltInSpeaker])
            away = true;
    int mode = list ? 2 : (away ? 1 : 0);
    if (_shown == mode) return true;
    SEL named = NSSelectorFromString(@"stateWithName:");
    SEL plain = NSSelectorFromString(@"setState:ofLayer:");
    SEL moving = NSSelectorFromString(@"setState:ofLayer:transitionSpeed:");
    if (![_root respondsToSelector:named] || ![_states respondsToSelector:plain]) return false;
    id state = mode ? ((id (*)(id, SEL, NSString *))objc_msgSend)(_root, named, mode == 2 ? @"playpause" : @"active") : nil;
    if (mode && !state) return false;
    bool first = _shown < 0;
    _shown = mode;
    if (animated && !first && [_states respondsToSelector:moving]) {
        ((void (*)(id, SEL, id, CALayer *, float))objc_msgSend)(_states, moving, state, _root, 1.0f);
    } else {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        ((void (*)(id, SEL, id, CALayer *))objc_msgSend)(_states, plain, state, _root);
        [CATransaction commit];
    }
    return true;
}
@end

// -[MediaControlsParentContainerView layoutSubviews] iOS 13.4.1: плеер и список AirPlay стоят
// один над другим и вместе сдвигаются на высоту средней части за 0,25 с по обычной кривой.
// Движущаяся часть обрезается этим окном: маска едет в обратную сторону.
static CABasicAnimation *OWSlideMove(CGFloat from, CGFloat to) {
    CABasicAnimation *move = [CABasicAnimation animationWithKeyPath:@"position.y"];
    move.additive = YES;
    move.fromValue = @(from);
    move.toValue = @(to);
    move.duration = 0.25;
    move.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    move.fillMode = kCAFillModeForwards;
    move.removedOnCompletion = NO;
    return move;
}

static void OWSlideIn(UIView *view, UIView *host, CGRect window, CGFloat from) {
    CALayer *mask = [CALayer layer];
    mask.backgroundColor = UIColor.blackColor.CGColor;
    mask.frame = [view convertRect:window fromView:host];
    view.layer.mask = mask;
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
        if (view.layer.mask == mask) view.layer.mask = nil;
        [view.layer removeAnimationForKey:@"ow13.slide"];
    }];
    [view.layer addAnimation:OWSlideMove(from, 0) forKey:@"ow13.slide"];
    [mask addAnimation:OWSlideMove(-from, 0) forKey:@"ow13.slide"];
    [CATransaction commit];
}

@implementation OW13Player {
    UIImageView *_artwork, *_quiet, *_loud;
    UILabel *_device, *_elapsed, *_remaining;
    OW13Marquee *_title, *_artist;
    NSString *_scrolled;
    OW13Routes *_routes;
    UIView *_lineAbove, *_lineBelow;
    BOOL _picking;
    OW13Button *_route, *_back, *_play, *_next;
    OW13Slider *_time, *_volume;
    OW13Scrubber *_cardTime;    // ползунки окна выбора — те же, что в карточке Пункта управления
    UISlider *_cardVolume;
    UIView *_lineHead;
    OW13RouteGlyph *_airGlyph;
    MPVolumeView *_spare;       // запасной способ менять громкость
    NSTimer *_timer;
    NSData *_picture;
    UIImage *_cover;
    double _duration, _position;
    NSInteger _style;
    BOOL _playing;
    // команды плеер выполняет не сразу и ещё около секунды отдаёт старое состояние:
    // пока новое не пришло, показывается то, что только что выбрали
    BOOL _wanted;
    CFTimeInterval _wantedUntil, _seekedAt, _routeAsked;
    double _seeked;
    NSString *_seekedTitle;
}

- (UILabel *)labelWithFont:(UIFont *)font {
    UILabel *label = [UILabel new];
    label.font = font;
    [self addSubview:label];
    return label;
}

- (OW13Button *)buttonWithImage:(UIImage *)image action:(SEL)action {
    OW13Button *button = [[OW13Button alloc] initWithFrame:CGRectZero];
    [button setImage:image forState:UIControlStateNormal];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:button];
    return button;
}

- (UIImageView *)iconWithImage:(UIImage *)image {
    UIImageView *view = [[UIImageView alloc] initWithImage:image];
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
    [self addSubview:_artwork];
    _device = [self labelWithFont:[UIFont systemFontOfSize:13]];
    _title = [OW13Marquee new];
    _title.label.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    _artist = [OW13Marquee new];
    _artist.label.font = [UIFont systemFontOfSize:17];
    [self addSubview:_title];
    [self addSubview:_artist];
    UIFont *digits = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightRegular];
    _elapsed = [self labelWithFont:digits];
    _remaining = [self labelWithFont:digits];
    _remaining.textAlignment = NSTextAlignmentRight;

    _time = [[OW13Slider alloc] initWithKnob:7 grows:YES];
    [_time addTarget:self action:@selector(scrub) forControlEvents:UIControlEventValueChanged];
    [_time addTarget:self action:@selector(seek) forControlEvents:UIControlEventEditingDidEnd];
    [self addSubview:_time];
    _volume = [[OW13Slider alloc] initWithKnob:16 grows:NO];
    [_volume addTarget:self action:@selector(loudness) forControlEvents:UIControlEventValueChanged];
    [self addSubview:_volume];

    _route = [self buttonWithImage:OWGlyph(@"airplayaudio", 23, 0, @"airplayaudio") action:@selector(route)];
    _route.layer.cornerRadius = 18;
    _back = [self buttonWithImage:OWGlyph(@"backward.fill", 34, 0, @"backward.fill") action:@selector(back)];
    _play = [self buttonWithImage:OWGlyph(@"play.fill", 0, 34, @"play.fill") action:@selector(play)];
    _next = [self buttonWithImage:OWGlyph(@"forward.fill", 34, 0, @"forward.fill") action:@selector(next)];
    _back.presses = _play.presses = _next.presses = YES;
    _back.adjustsImageWhenHighlighted = _play.adjustsImageWhenHighlighted = _next.adjustsImageWhenHighlighted = NO;
    _quiet = [self iconWithImage:OWGlyph(@"speaker.1.fill", 0, 16, @"speaker.wave.1.fill")];
    _loud = [self iconWithImage:OWGlyph(@"speaker.2.fill", 0, 18, @"speaker.wave.2.fill")];
    _spare = [[MPVolumeView alloc] initWithFrame:CGRectMake(-1000, -1000, 200, 30)];
    _spare.showsRouteButton = NO;
    [self addSubview:_spare];
    [self paint];
    void (*listen)(dispatch_queue_t) = (void (*)(dispatch_queue_t))OWRemote("MRMediaRemoteRegisterForNowPlayingNotifications");
    if (listen) listen(dispatch_get_main_queue());
    for (NSString *name in @[@"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                             @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
                             @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification"])
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed) name:name object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(rerouted)
                                               name:AVAudioSessionRouteChangeNotification object:nil];
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)changed {
    if (self.window) [self refresh];
}

- (void)rerouted {
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_routeAsked = 0;
        [self paintRoute];
        [self changed];
    });
}

// кружок значка маршрута: тёмный на светлой теме, белый на тёмной; при выводе звука не на встроенный динамик
// (наушники, AirPlay) кружок синий, значок белый. В карточке Пункта управления кружок рисует сам пакет.
- (void)paintRoute {
    if (_airGlyph || !_style) return;
    bool away = false;
    for (AVAudioSessionPortDescription *port in AVAudioSession.sharedInstance.currentRoute.outputs)
        if (![port.portType hasPrefix:@"BuiltIn"] && ![port.portType isEqualToString:AVAudioSessionPortBuiltInSpeaker])
            away = true;
    UIColor *ink = _style == 2 ? UIColor.whiteColor : UIColor.blackColor;
    _route.backgroundColor = away ? [UIColor colorWithRed:0.0 green:0.478 blue:1.0 alpha:1] : [ink colorWithAlphaComponent:0.14];
    _route.tintColor = away ? UIColor.whiteColor : ink;
}

// цвета идут за подложкой: на светлой теме всё тёмное, на тёмной — белое
- (void)paint {
    NSInteger style = self.panel || UIScreen.mainScreen.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark ? 2 : 1;
    if (style == _style) return;
    _style = style;
    UIColor *ink = style == 2 ? UIColor.whiteColor : UIColor.blackColor;
    _title.label.textColor = ink;
    _artist.label.textColor = [ink colorWithAlphaComponent:0.85];
    _routes.ink = ink;
    [_routes reloadData];
    _lineAbove.backgroundColor = _lineBelow.backgroundColor = [ink colorWithAlphaComponent:0.18];
    _device.textColor = _elapsed.textColor = _remaining.textColor = [ink colorWithAlphaComponent:0.5];
    _artwork.backgroundColor = [ink colorWithAlphaComponent:0.12];
    _artwork.tintColor = [ink colorWithAlphaComponent:0.45];
    for (OW13Button *button in @[_route, _back, _play, _next]) button.tintColor = ink;
    [self paintRoute];
    _quiet.tintColor = _loud.tintColor = [ink colorWithAlphaComponent:0.6];
    [_time paint:[ink colorWithAlphaComponent:0.85] rest:[ink colorWithAlphaComponent:0.3] knob:ink shadow:NO];
    [_volume paint:[ink colorWithAlphaComponent:0.9] rest:[ink colorWithAlphaComponent:0.3]
              knob:UIColor.whiteColor shadow:YES];
    [self paintCard];
}

// цвета карточки Пункта управления (CC13)
- (void)paintCard {
    if (!self.panel) return;
    UIColor *grey = [UIColor colorWithWhite:1 alpha:0.55], *dim = [UIColor colorWithWhite:1 alpha:0.18];
    _artist.label.textColor = _device.textColor = _elapsed.textColor = _remaining.textColor = grey;
    _route.backgroundColor = _airGlyph ? UIColor.clearColor : dim;
    _lineHead.backgroundColor = dim;
    _quiet.tintColor = _loud.tintColor = [UIColor colorWithWhite:1 alpha:0.85];
}

// превращает плеер в карточку, которую показывает окно выбора устройства
- (void)setPanel:(BOOL)panel {
    _panel = panel;
    if (!panel || _cardTime) return;
    _lineHead = [UIView new];
    [self addSubview:_lineHead];
    // без пакета остаётся системный значок
    OW13RouteGlyph *glyph = [OW13RouteGlyph new];
    if (glyph && [glyph showList:false animated:false]) {
        _airGlyph = glyph;
        [_route setImage:nil forState:UIControlStateNormal];
        [_route addSubview:glyph];
    }
    _cardTime = [OW13Scrubber new];
    _cardTime.minimumTrackTintColor = [UIColor colorWithWhite:1 alpha:0.95];
    _cardTime.maximumTrackTintColor = [UIColor colorWithWhite:1 alpha:0.18];
    _cardTime.leftLabel = _elapsed;
    _cardTime.rightLabel = _remaining;
    [_cardTime addTarget:self action:@selector(scrub) forControlEvents:UIControlEventValueChanged];
    [_cardTime addTarget:self action:@selector(seek)
        forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside];
    [self addSubview:_cardTime];
    _cardVolume = [UISlider new];
    _cardVolume.minimumTrackTintColor = [UIColor colorWithWhite:1 alpha:0.85];
    _cardVolume.maximumTrackTintColor = [UIColor colorWithWhite:1 alpha:0.22];
    UIImage *thumb = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(26, 26)]
        imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [UIColor.whiteColor setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 26, 26)] fill];
    }];
    [_cardVolume setThumbImage:thumb forState:UIControlStateNormal];
    [_cardVolume setThumbImage:thumb forState:UIControlStateHighlighted];
    [_cardVolume addTarget:self action:@selector(loudness) forControlEvents:UIControlEventValueChanged];
    [self addSubview:_cardVolume];
    // в окне с экрана блокировки кнопки справа нет: оно закрывается нажатием мимо;
    // переключатель списка остаётся только в Пункте управления
    _route.hidden = YES;
    _time.hidden = _volume.hidden = YES;
    _artwork.layer.cornerCurve = kCACornerCurveContinuous;
    _style = 0;
    [self paint];
}

// размеры и положения карточки Пункта управления (CC13): холст 313×333
- (void)layoutCard {
    CGFloat sx = self.bounds.size.width / 313, sy = self.bounds.size.height / 333, k = sx;
    CGRect (^at)(CGFloat, CGFloat, CGFloat, CGFloat) = ^(CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
        return CGRectMake(x * sx, y * sy, w * sx, h * sy);
    };
    _artwork.frame = at(22, 22, 54, 54);
    CGFloat textX = 87.5 * sx, textWidth = 155 * sx;
    _device.frame = CGRectMake(textX, 31 * sy - 8, textWidth, 16);
    _title.frame = CGRectMake(textX - kOWMarqueeFade, 49.5 * sy - 10.5, textWidth + kOWMarqueeFade, 21);
    _artist.frame = CGRectMake(textX - kOWMarqueeFade, 68.5 * sy - 10.5, textWidth + kOWMarqueeFade, 21);
    CGPoint circle = CGPointMake(274.5 * sx, 48.5 * sy);
    // 36 pt — размер пакета из прошивки
    CGFloat d = _airGlyph ? 36 : 34 * k;
    _route.bounds = CGRectMake(0, 0, d, d);
    _route.center = circle;
    _route.layer.cornerRadius = d / 2;
    if (_airGlyph) _airGlyph.center = CGPointMake(d / 2, d / 2);
    else {
        UIImage *air = OWGlyph(@"airplayaudio", 21 * k, 0, @"airplayaudio");
        if ([_route imageForState:UIControlStateNormal] != air) [_route setImage:air forState:UIControlStateNormal];
    }
    _lineHead.frame = at(0, 98, 313, 0.5);
    _routes.frame = at(0, 98.5, 313, 179);
    _lineAbove.frame = CGRectZero;
    _lineBelow.frame = at(0, 277.5, 313, 0.5);
    _cardTime.frame = at(25, 104.5, 267, 36);
    CGRect elapsed = at(25.5, 130, 90, 17), remaining = at(199.5, 130, 90, 17);
    // по центру и размеру: подписи сдвигаются преобразованием
    _elapsed.bounds = CGRectMake(0, 0, elapsed.size.width, elapsed.size.height);
    _elapsed.center = CGPointMake(CGRectGetMidX(elapsed), CGRectGetMidY(elapsed));
    _remaining.bounds = CGRectMake(0, 0, remaining.size.width, remaining.size.height);
    _remaining.center = CGPointMake(CGRectGetMidX(remaining), CGRectGetMidY(remaining));
    CGFloat middle = 214 * sy, width = self.bounds.size.width;
    _back.frame = CGRectMake(width * 0.197 - 35, middle - 26, 70, 52);
    _play.frame = CGRectMake(width * 0.5 - 35, middle - 26, 70, 52);
    _next.frame = CGRectMake(width * 0.804 - 35, middle - 26, 70, 52);
    _cardVolume.frame = at(40, 286, 226, 36);
    _quiet.image = OWGlyph(@"speaker.1.fill", 0, 13 * k, @"speaker.wave.1.fill");
    _loud.image = OWGlyph(@"speaker.2.fill", 0, 14.5 * k, @"speaker.wave.2.fill");
    _quiet.frame = at(5, 289, 40, 30);
    _loud.frame = at(264, 289, 40, 30);
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    [self paint];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.panel) {
        [self layoutCard];
        [self scroll];
        return;
    }
    CGFloat width = self.bounds.size.width;
    // если система выделила меньше места, всё сближается по вертикали
    CGFloat k = MIN(self.bounds.size.height / kOWPlayerHeight, 1);
    _artwork.frame = CGRectMake(24, 24 * k, 60 * k, 60 * k);
    CGFloat textX = 24 + 60 * k + 12, textWidth = width - textX - 62;
    _device.frame = CGRectMake(textX, 35 * k - 8, textWidth, 16);
    // как в прошивке 13.4.1: перед кнопкой AirPlay отведено 38 pt, прокручиваемая строка
    // кончается в 68 pt от края карточки и целиком видна до 74 pt
    _title.frame = CGRectMake(textX - kOWMarqueeFade, 55.5 * k - 10.5, textWidth, 21);
    _artist.frame = CGRectMake(textX - kOWMarqueeFade, 75.5 * k - 10.5, textWidth, 21);
    // список устройств занимает место полосы времени и кнопок управления
    CGFloat head = 100 * k, foot = 208 * k + 0.5;
    _lineAbove.frame = CGRectMake(0, head, width, 0.5);
    _routes.frame = CGRectMake(0, head + 0.5, width, foot - head - 0.5);
    _lineBelow.frame = CGRectMake(0, foot, width, 0.5);
    [self scroll];
    _route.frame = CGRectMake(width - 54, 54 * k - 18, 36, 36);
    _time.frame = CGRectMake(24, 113.5 * k - 14, width - 48, 28);
    _elapsed.frame = CGRectMake(24, 130 * k - 8, 70, 16);
    _remaining.frame = CGRectMake(width - 94, 130 * k - 8, 70, 16);
    _back.frame = CGRectMake(width / 2 - 139, 170 * k - 26, 70, 52);
    _play.frame = CGRectMake(width / 2 - 35, 170 * k - 26, 70, 52);
    _next.frame = CGRectMake(width / 2 + 69, 170 * k - 26, 70, 52);
    _quiet.frame = CGRectMake(25, 231 * k - 14, 28, 28);
    _loud.frame = CGRectMake(width - 46, 231 * k - 14, 28, 28);
    _volume.frame = CGRectMake(70, 231 * k - 18, width - 134, 36);
}

// обе строки начинают одновременно и ждут более длинную
- (void)scroll {
    [_title layoutIfNeeded];
    [_artist layoutIfNeeded];
    CGFloat longest = MAX([_title distance], [_artist distance]);
    NSString *now = [NSString stringWithFormat:@"%@|%@|%g|%g", _title.text, _artist.text,
                     [_title distance], [_artist distance]];
    BOOL stopped = ([_title distance] > 0 && ![_title runs]) || ([_artist distance] > 0 && ![_artist runs]);
    if ([now isEqualToString:_scrolled] && !stopped) return;
    _scrolled = now;
    CFTimeInterval duration = kOWMarqueeDelay + longest / kOWMarqueeRate;
    CFTimeInterval begin = [self.layer convertTime:CACurrentMediaTime() fromLayer:nil];
    [_title run:duration from:begin];
    [_artist run:duration from:begin];
}

// список устройств на месте полосы времени и кнопок управления, смена за 0,25 с
- (void)setPicking:(BOOL)picking animated:(BOOL)animated {
    if (_picking == picking) return;
    _picking = picking;
    [_airGlyph showList:picking animated:animated];
    if (picking && !_routes) {
        _routes = [[OW13Routes alloc] initWithFrame:CGRectZero];
        _lineAbove = [UIView new];
        _lineBelow = [UIView new];
        for (UIView *part in @[_routes, _lineAbove, _lineBelow]) {
            part.alpha = 0;
            [self addSubview:part];
        }
        _style = 0;
        [self paint];
        [self setNeedsLayout];
        [self layoutIfNeeded];
    }
    if (picking) [_routes start];
    else [_routes stop];
    NSArray *list = @[_routes, _lineAbove, _lineBelow];
    NSArray *controls = self.panel ? @[_cardTime, _elapsed, _remaining, _back, _play, _next]
        : @[_time, _elapsed, _remaining, _back, _play, _next];
    void (^change)(void) = ^{
        for (UIView *part in list) part.alpha = picking ? 1 : 0;
        for (UIView *part in controls) part.alpha = picking ? 0 : 1;
    };
    if (animated && self.panel && self.window) [self slide:picking change:change];
    else if (!animated) change();
    else
        [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionAllowUserInteraction
            animations:change completion:nil];
}

// -[MRPlatterViewController _setRoutingPickerVisible:animated:]: в карточке список приходит
// сверху, а кнопки управления уходят вниз, и обратно
- (void)slide:(BOOL)picking change:(void (^)(void))change {
    CGFloat sx = self.bounds.size.width / 313, sy = self.bounds.size.height / 333;
    CGRect window = CGRectMake(0, 98.5 * sy, 313 * sx, 179 * sy);
    NSArray *controls = @[_cardTime, _elapsed, _remaining, _back, _play, _next];
    NSArray *coming = picking ? @[_routes] : controls, *going = picking ? controls : @[_routes];
    // уходящую часть показывает её снимок: настоящая прячется сразу
    UIView *leaving = [[UIView alloc] initWithFrame:window];
    leaving.clipsToBounds = YES;
    leaving.userInteractionEnabled = NO;
    for (UIView *part in going) {
        UIView *picture = [part snapshotViewAfterScreenUpdates:NO];
        if (!picture) continue;
        picture.frame = [leaving convertRect:part.bounds fromView:part];
        [leaving addSubview:picture];
    }
    change();
    [self addSubview:leaving];
    // место списка выше окна, кнопок управления — ниже
    CGFloat out = picking ? window.size.height : -window.size.height;
    for (UIView *picture in leaving.subviews)
        [picture.layer addAnimation:OWSlideMove(0, out) forKey:@"ow13.slide"];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [leaving removeFromSuperview];
    });
    for (UIView *part in coming) OWSlideIn(part, self, window, -out);
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [_timer invalidate];
    _timer = nil;
    if (!self.window) {
        [self setPicking:NO animated:NO];
        return;
    }
    _scrolled = nil;
    __weak OW13Player *weakSelf = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *timer) {
        if (OWVisible(weakSelf)) [weakSelf refresh];
    }];
    [self refresh];
}

// системный ползунок громкости: он знает настоящее значение и умеет его менять
- (UISlider *)systemVolume {
    id slider = OWGetObject(OWGetObject(self.system, @"volumeControlsView"), @"slider");
    if ([slider isKindOfClass:UISlider.class]) return slider;
    for (UIView *part in _spare.subviews) if ([part isKindOfClass:UISlider.class]) return (UISlider *)part;
    return nil;
}

- (void)loudness {
    UISlider *slider = [self systemVolume];
    if (!slider) return;
    CGFloat part = _cardVolume ? _cardVolume.value : _volume.value;
    slider.value = slider.minimumValue + part * (slider.maximumValue - slider.minimumValue);
    id controls = OWGetObject(self.system, @"volumeControlsView");
    SEL changed = NSSelectorFromString(@"sliderValueChanged:");
    if ([controls respondsToSelector:changed])
        ((void (*)(id, SEL, id))[controls methodForSelector:changed])(controls, changed, slider);
    else
        [slider sendActionsForControlEvents:UIControlEventValueChanged];
}

- (void)refresh {
    // система время от времени снова показывает свои части
    for (UIView *other in self.system.subviews) if (other != self && !other.hidden) other.hidden = YES;
    [self paint];
    UISlider *slider = [self systemVolume];
    CGFloat range = slider.maximumValue - slider.minimumValue;
    if (!_volume.tracking && range > 0) _volume.value = (slider.value - slider.minimumValue) / range;
    if (!_cardVolume.tracking && range > 0) _cardVolume.value = (slider.value - slider.minimumValue) / range;
    // вопрос об устройстве вывода идёт в другой процесс и задерживает кадр, поэтому он редкий
    if (CACurrentMediaTime() - _routeAsked > 2) {
        _routeAsked = CACurrentMediaTime();
        AVAudioSessionPortDescription *output = AVAudioSession.sharedInstance.currentRoute.outputs.firstObject;
        BOOL own = !output || [output.portType hasPrefix:@"BuiltIn"] || [output.portType isEqualToString:AVAudioSessionPortBuiltInSpeaker];
        _device.text = own ? UIDevice.currentDevice.model : output.portName;
    }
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
    NSString *artist = info[@"kMRMediaRemoteNowPlayingInfoArtist"];
    NSString *album = info[@"kMRMediaRemoteNowPlayingInfoAlbum"];
    _artist.text = artist.length && album.length ? [NSString stringWithFormat:@"%@ — %@", artist, album]
        : (artist.length ? artist : album);
    [self scroll];
    NSData *picture = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
    if (picture != _picture && ![picture isEqual:_picture]) {
        _picture = picture;
        _cover = picture ? [UIImage imageWithData:picture] : nil;
    }
    UIImage *image = _cover ?: OWFindArtwork(OWGetObject(self.system, @"artworkView"));
    UIImage *shown = image ?: OWSymbol(@"music.note", 24);
    if (_artwork.image != shown) _artwork.image = shown;
    _artwork.contentMode = image ? UIViewContentModeScaleAspectFill : UIViewContentModeCenter;
    _duration = [info[@"kMRMediaRemoteNowPlayingInfoDuration"] doubleValue];
    double elapsed = [info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"] doubleValue];
    double rate = [info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] doubleValue];
    NSDate *stamp = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
    if (rate > 0 && [stamp isKindOfClass:NSDate.class]) elapsed += -stamp.timeIntervalSinceNow * rate;
    if (_duration > 0) elapsed = MIN(elapsed, _duration);

    CFTimeInterval now = CACurrentMediaTime();
    BOOL playing = rate > 0, waiting = NO;
    if (now < _wantedUntil) {
        if (playing == _wanted) _wantedUntil = 0;
        else { playing = _wanted; waiting = YES; }
    }
    [self showPlaying:playing];
    _time.enabled = _cardTime.enabled = _duration > 0;
    if (_time.tracking || _cardTime.tracking) return;

    if (_seekedAt > 0) {
        double expected = MIN(_seeked + (playing ? now - _seekedAt : 0), _duration);
        BOOL same = _seekedTitle == title || [_seekedTitle isEqualToString:title];
        if (!same || now - _seekedAt > 4 || (fabs(elapsed - expected) < 1.5 && now - _seekedAt > 0.6)) _seekedAt = 0;
        else elapsed = expected;
    } else if (waiting) {
        elapsed = _position;
    }
    _position = elapsed;
    _time.value = _cardTime.value = _duration > 0 ? elapsed / _duration : 0;
    [self times:elapsed];
}

- (void)showPlaying:(BOOL)playing {
    _playing = playing;
    NSString *state = playing ? @"pause.fill" : @"play.fill";
    UIImage *image = OWGlyph(state, 0, playing ? 33 : 34, state);
    if ([_play imageForState:UIControlStateNormal] != image) [_play setImage:image forState:UIControlStateNormal];
}

- (void)times:(double)elapsed {
    _elapsed.text = _duration > 0 ? OWClockText(elapsed) : @"--:--";
    _remaining.text = _duration > 0 ? [@"−" stringByAppendingString:OWClockText(_duration - elapsed)] : @"--:--";
}

- (CGFloat)scrubbed { return _cardTime ? _cardTime.value : _time.value; }

- (void)scrub { [self times:[self scrubbed] * _duration]; }

- (void)seek {
    void (*move)(double) = (void (*)(double))OWRemote("MRMediaRemoteSetElapsedTime");
    if (!move || _duration <= 0) return;
    _seeked = _position = [self scrubbed] * _duration;
    _seekedAt = CACurrentMediaTime();
    _seekedTitle = [_title.text copy];
    move(_seeked);
}

- (void)back { _seekedAt = 0; OWCommand(5); }
- (void)next { _seekedAt = 0; OWCommand(4); }

// значок меняется в момент нажатия, не дожидаясь ответа плеера
- (void)play {
    _wanted = !_playing;
    _wantedUntil = CACurrentMediaTime() + 2;
    [self showPlaying:_wanted];
    OWCommand(2);
}

// 13.4.1 (-[MRPlatterViewController headerViewButtonPressed:]): на экране блокировки список не
// раскрывается в плеере, а открывается отдельное окно (MusicUIService). Здесь такое же окно
// показывает SpringBoard; если оно не открылось за полсекунды, открывается системное.
- (void)route {
    // в карточке кнопка AirPlay меняет список на кнопки управления и обратно
    if (self.panel) {
        [self setPicking:!_picking animated:YES];
        return;
    }
    uint64_t before = OWPickerShows();
    notify_post(kOWPickerAsk);
    __weak OW13Player *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (OWPickerShows() == before) [weakSelf systemRoute];
    });
}

- (void)systemRoute {
    SEL pick = NSSelectorFromString(@"transportControlsView:didSelectRoutingButton:");
    UIViewController *owner = self.owner;
    if ([owner respondsToSelector:pick]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(owner, pick, nil, nil);
        return;
    }
    [self setPicking:!_picking animated:YES];
}
@end

// ---------- окно выбора устройства iOS 13.4.1 ----------
// MusicUIServiceMediaControlsViewController: размытый фон на весь экран (MTMaterialView, рецепт 4),
// по центру карточка плеера — как развёрнутый плеер Пункта управления (CC13): 321×333 pt,
// углы 38 pt, подложка модуля Пункта управления.
// Появляется из масштаба 1,92 пружиной (масса 3, жёсткость 1000, затухание 500) с проявлением,
// закрывается обратно по нажатию мимо содержимого.
@interface OW13PickerController : UIViewController <UIGestureRecognizerDelegate>
- (void)present;
- (void)dismiss;
@end

// MPCubicSpringAnimator из MediaPlayer 13.4.1: пружина (масса 3, жёсткость 1000, затухание 500),
// ход времени которой дополнительно искривлён кривой (0,1878; 0,0023) (0,5399; 0,9629) —
// -_basicAnimationForView:withKeyPath: ставит её каждой анимации. Если класса в системе нет,
// то же делает свой наследник
@interface UIViewPropertyAnimator (OWPrivate)
- (id)_basicAnimationForView:(id)view withKeyPath:(NSString *)path;
@end

@interface OW13SpringAnimator : UIViewPropertyAnimator
@end

@implementation OW13SpringAnimator
- (id)_basicAnimationForView:(id)view withKeyPath:(NSString *)path {
    id animation = [super _basicAnimationForView:view withKeyPath:path];
    if ([animation isKindOfClass:CAAnimation.class])
        ((CAAnimation *)animation).timingFunction =
            [CAMediaTimingFunction functionWithControlPoints:0.1878 :0.0023 :0.5399 :0.9629];
    return animation;
}
@end

// значения берутся свои, а не у системного класса: у iOS 17 они могут быть другими
static UIViewPropertyAnimator *OWPickerSpring(void) {
    UISpringTimingParameters *spring = [[UISpringTimingParameters alloc] initWithMass:3 stiffness:1000 damping:500
        initialVelocity:CGVectorMake(0, 0)];
    return [[OW13SpringAnimator alloc] initWithDuration:0 timingParameters:spring];
}

@interface OW13PickerWindow : UIWindow
@end
@implementation OW13PickerWindow
// видно поверх экрана блокировки
- (BOOL)_isSecure { return YES; }
- (BOOL)_shouldCreateContextAsSecure { return YES; }
@end

static OW13PickerWindow *sPicker;

@implementation OW13PickerController {
    UIView *_stage, *_material, *_card;
    OW13Player *_content;
    BOOL _leaving, _wasLocked;
    int _blank;
    NSTimer *_watch;
}

- (BOOL)_canShowWhileLocked { return YES; }
- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)shouldAutorotate { return NO; }

- (void)viewDidLoad {
    [super viewDidLoad];
    _stage = [UIView new];
    [self.view addSubview:_stage];
    Class material = NSClassFromString(@"MTMaterialView");
    SEL make = NSSelectorFromString(@"materialViewWithRecipe:configuration:initialWeighting:");
    if ([material respondsToSelector:make])
        _material = ((id (*)(id, SEL, NSInteger, NSInteger, CGFloat))objc_msgSend)(material, make, 4, 1, 0);
    if (!_material) {
        _material = [[UIVisualEffectView alloc] initWithEffect:
            [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
        _material.alpha = 0;
    }
    _material.userInteractionEnabled = NO;
    [_stage addSubview:_material];
    _card = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 321, 333)];
    _card.alpha = 0;
    // радиус развёрнутого модуля Пункта управления: удвоенный радиус маленького (19 pt)
    _card.layer.cornerRadius = 38;
    _card.layer.cornerCurve = kCACornerCurveContinuous;
    _card.clipsToBounds = YES;
    _card.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [_stage addSubview:_card];
    // та самая подложка, что под развёрнутым модулем (CCUIContentModuleContentContainerView)
    Class module = NSClassFromString(@"CCUIControlCenterMaterialView");
    SEL platter = NSSelectorFromString(@"_moduleBackgroundMaterialView");
    UIView *back = nil;
    if ([module respondsToSelector:platter]) back = ((id (*)(id, SEL))objc_msgSend)(module, platter);
    if (!back) back = [[UIVisualEffectView alloc] initWithEffect:
        [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark]];
    back.frame = _card.bounds;
    back.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    back.userInteractionEnabled = NO;
    [_card addSubview:back];
    _content = [[OW13Player alloc] initWithFrame:_card.bounds];
    _content.panel = YES;
    [_card addSubview:_content];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismiss)];
    tap.delegate = self;
    [_stage addGestureRecognizer:tap];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    // шторка или экран блокировки могут стоять боком
    CGFloat turn = OWSheetTurn();
    if (turn != 0) {
        id<UICoordinateSpace> fixed = UIScreen.mainScreen.fixedCoordinateSpace;
        CGPoint a = [self.view convertPoint:CGPointZero toCoordinateSpace:fixed];
        CGPoint b = [self.view convertPoint:CGPointMake(100, 0) toCoordinateSpace:fixed];
        turn -= round(atan2(b.y - a.y, b.x - a.x) / M_PI_2) * M_PI_2;
    }
    CGSize size = self.view.bounds.size;
    if (fabs(sin(turn)) > 0.5) size = CGSizeMake(size.height, size.width);
    _stage.bounds = (CGRect){CGPointZero, size};
    _stage.center = CGPointMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds));
    _stage.transform = CGAffineTransformMakeRotation(turn);
    _material.frame = _stage.bounds;
    // CCUIDefaultExpandedContentModuleWidth: короткая сторона экрана минус 27 pt с каждой стороны
    CGFloat width = MIN(size.width, size.height) - 54, height = MIN(333, size.height);
    _card.bounds = CGRectMake(0, 0, width, height);
    _card.center = CGPointMake(size.width / 2, size.height / 2);
    _content.frame = _card.bounds;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
    return !CGRectContainsPoint(_card.bounds, [touch locationInView:_card]);
}

- (void)animate:(BOOL)shown done:(void (^)(void))done {
    UIViewPropertyAnimator *move = OWPickerSpring();
    UIView *material = _material;
    UIView *card = _card;
    SEL weigh = NSSelectorFromString(@"setWeighting:");
    [move addAnimations:^{
        if ([material respondsToSelector:weigh])
            ((void (*)(id, SEL, CGFloat))objc_msgSend)(material, weigh, shown ? 1 : 0);
        else
            material.alpha = shown ? 1 : 0;
        card.transform = shown ? CGAffineTransformIdentity : CGAffineTransformMakeScale(1.92, 1.92);
    }];
    UIViewPropertyAnimator *fade = [[UIViewPropertyAnimator alloc] initWithDuration:0.4
        controlPoint1:CGPointMake(0.25, 0.1) controlPoint2:CGPointMake(0.25, 1) animations:^{
        card.alpha = shown ? 1 : 0;
    }];
    if (done) [move addCompletion:^(UIViewAnimatingPosition position) { done(); }];
    [move startAnimation];
    [fade startAnimation];
}

- (void)present {
    [self.view layoutIfNeeded];
    [_content layoutIfNeeded];
    [_content setPicking:YES animated:NO];
    _card.transform = CGAffineTransformMakeScale(1.92, 1.92);
    [self animate:YES done:nil];
    _wasLocked = OWReallyLocked();
    // окно не должно оставаться после разблокировки и погасшего экрана
    notify_register_check("com.apple.springboard.hasBlankedScreen", &_blank);
    __weak OW13PickerController *weakSelf = self;
    _watch = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *timer) {
        [weakSelf watch];
    }];
}

- (void)watch {
    uint64_t blank = 0;
    notify_get_state(_blank, &blank);
    if (blank || OWReallyLocked() != _wasLocked) [self dismiss];
}

- (void)dismiss {
    if (_leaving) return;
    _leaving = YES;
    [_watch invalidate];
    _watch = nil;
    notify_cancel(_blank);
    self.view.userInteractionEnabled = NO;
    sPicker.userInteractionEnabled = NO;
    UIWindow *mine = sPicker;
    [self animate:NO done:^{
        mine.hidden = YES;
        if (sPicker == mine) sPicker = nil;
    }];
}
@end

static void OWShowPicker(void) {
    if (sPicker && sPicker.userInteractionEnabled) return;
    sPicker.hidden = YES;
    UIWindowScene *scene = nil;
    for (UIScene *one in UIApplication.sharedApplication.connectedScenes) {
        if (![one isKindOfClass:UIWindowScene.class] || ((UIWindowScene *)one).screen != UIScreen.mainScreen) continue;
        if (!scene || one.activationState == UISceneActivationStateForegroundActive) scene = (UIWindowScene *)one;
    }
    if (!scene) return;
    sPicker = [[OW13PickerWindow alloc] initWithWindowScene:scene];
    sPicker.frame = UIScreen.mainScreen.bounds;
    sPicker.windowLevel = 2000;
    sPicker.backgroundColor = UIColor.clearColor;
    OW13PickerController *controller = [OW13PickerController new];
    sPicker.rootViewController = controller;
    sPicker.hidden = NO;
    [controller present];
    notify_set_state(sPickerSeen, OWPickerShows() + 1);
}

%group OWPickerHome

// «Домой» при открытом окне только закрывает его
%hook SBHomeHardwareButton
- (void)singlePressUp:(id)recognizer {
    if (sPicker && sPicker.userInteractionEnabled) {
        [(OW13PickerController *)sPicker.rootViewController dismiss];
        return;
    }
    %orig;
}
%end

%end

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
    player.owner = controller;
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

// подложку плеера рисует SpringBoard: у iOS 13 углы скруглены на 13 pt
static void OWRound(UIView *view) {
    if (view.layer.cornerRadius > 13.5 && view.bounds.size.width > 250) view.layer.cornerRadius = 13;
    for (UIView *sub in view.subviews) OWRound(sub);
}

%group OWPlatter

%hook CSAdjunctItemView
- (void)layoutSubviews {
    %orig;
    OWRound((UIView *)self);
}
%end

%end

%ctor {
    // в Spotlight твик нужен только для поиска, в «Камере» и «Телефоне» — только для их файлов
    if ([@[@"com.apple.Spotlight", @"com.apple.camera", @"com.apple.mobilephone", @"com.apple.InCallService"] containsObject:NSBundle.mainBundle.bundleIdentifier ?: @""]) return;
    if (!OWFeatureOn(@"player")) return;
    notify_register_check("com.local.oldwallpaper15.player", &sPlayerToken);
    notify_register_check(kOWPickerSeen, &sPickerSeen);
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
        static int ask;
        notify_register_dispatch(kOWPickerAsk, &ask, dispatch_get_main_queue(), ^(int token) { OWShowPicker(); });
        %init(OWPickerHome);
    }
    if (NSClassFromString(@"CSAdjunctItemView")) %init(OWPlatter);
    if (!NSClassFromString(@"MRULockscreenViewController")) return;
    %init(OWPlayer);
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) OWPlayerMark(1, 0);
}
