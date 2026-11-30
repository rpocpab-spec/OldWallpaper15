// 1.1: анимации, общие для «Настроек» и SpringBoard: «пузыри» и ролики Live-обоев.
#import "OW.h"
#import <objc/message.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>

// ---------- Цвета «пузырей» берутся с миниатюры варианта ----------
typedef struct { CGFloat r, g, b, light, hue, sat, max; } OWPixel;

static int OWByLight(const void *a, const void *b) {
    CGFloat x = ((const OWPixel *)a)->light, y = ((const OWPixel *)b)->light;
    return x < y ? -1 : (x > y ? 1 : 0);
}

static NSArray *OWColor(OWPixel p) { return @[@(p.r), @(p.g), @(p.b)]; }

NSDictionary *OWBubbleSpec(UIImage *thumb) {
    enum { W = 40, H = 70 };
    static uint8_t data[W * H * 4];
    memset(data, 0, sizeof(data));
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(data, W, H, 8, W * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!ctx) return nil;
    if (thumb.CGImage) CGContextDrawImage(ctx, CGRectMake(0, 0, W, H), thumb.CGImage);
    CGContextRelease(ctx);

    static OWPixel all[W * H], top[W * H / 4], bottom[W * H / 4];
    NSInteger nTop = 0, nBottom = 0;
    for (NSInteger i = 0; i < W * H; i++) {
        OWPixel p;
        p.r = data[i * 4] / 255.0;
        p.g = data[i * 4 + 1] / 255.0;
        p.b = data[i * 4 + 2] / 255.0;
        p.light = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
        CGFloat hue = 0, sat = 0, value = 0, alpha = 0;
        [[UIColor colorWithRed:p.r green:p.g blue:p.b alpha:1] getHue:&hue saturation:&sat brightness:&value alpha:&alpha];
        p.hue = hue;
        p.sat = sat;
        p.max = value;
        all[i] = p;
        if (i / W < H / 4 && nTop < W * H / 4) top[nTop++] = p;
        if (i / W >= H - H / 4 && nBottom < W * H / 4) bottom[nBottom++] = p;
    }
    qsort(all, W * H, sizeof(OWPixel), OWByLight);
    qsort(top, nTop, sizeof(OWPixel), OWByLight);
    qsort(bottom, nBottom, sizeof(OWPixel), OWByLight);
    BOOL dark = all[W * H / 2].light < 0.3;

    NSMutableArray *colors = [NSMutableArray array];
    if (dark) {
        // по одному цвету на каждый заметный оттенок
        CGFloat best[12] = {0};
        NSInteger count[12] = {0}, total = 0;
        OWPixel pick[12];
        memset(pick, 0, sizeof(pick));
        for (NSInteger i = 0; i < W * H; i++) {
            OWPixel p = all[i];
            if (p.max < 0.3 || p.sat < 0.45) continue;
            NSInteger k = (NSInteger)(p.hue * 12) % 12;
            count[k]++;
            total++;
            if (p.max * p.sat > best[k]) { best[k] = p.max * p.sat; pick[k] = p; }
        }
        for (NSInteger k = 0; k < 12; k++)
            if (count[k] > 0 && count[k] * 14 >= total) [colors addObject:OWColor(pick[k])];
    } else {
        [colors addObject:OWColor(all[W * H * 97 / 100])];
    }
    if (!colors.count) [colors addObject:@[@0.1, @0.55, @0.95]];
    return @{@"dark": @(dark), @"colors": colors,
             @"top": OWColor(top[nTop * 3 / 10]), @"bottom": OWColor(bottom[nBottom * 3 / 10])};
}

static UIColor *OWUIColor(NSArray *c, CGFloat alpha) {
    if (![c isKindOfClass:NSArray.class] || c.count < 3) return [UIColor colorWithWhite:0 alpha:alpha];
    return [UIColor colorWithRed:[c[0] doubleValue] green:[c[1] doubleValue] blue:[c[2] doubleValue] alpha:alpha];
}

// Один пузырь картинкой. Слой CAGradientLayer здесь не годится: при выводе он подмешивает шум и в
// прозрачные углы своего квадрата, и на тёмном фоне вокруг кружков видны квадраты и «пиксели».
// Всё вне круга остаётся полностью прозрачным.
static UIImage *OWBubbleImage(NSArray *color, CGFloat diameter, CGFloat edge) {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; });
    NSString *key = [NSString stringWithFormat:@"%@ %.1f %.2f", [color componentsJoinedByString:@","], diameter, edge];
    UIImage *image = [cache objectForKey:key];
    if (image) return image;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.opaque = NO;
    format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(diameter, diameter) format:format]
        imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextRef ctx = context.CGContext;
        CGContextAddEllipseInRect(ctx, CGRectMake(0, 0, diameter, diameter));
        CGContextClip(ctx);
        NSArray *colors = @[(id)OWUIColor(color, 1).CGColor, (id)OWUIColor(color, 0.94).CGColor,
                            (id)OWUIColor(color, 0).CGColor];
        CGFloat locations[] = {0, edge, 1};
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, locations);
        CGPoint middle = CGPointMake(diameter / 2, diameter / 2);
        CGContextDrawRadialGradient(ctx, gradient, middle, 0, middle, diameter / 2, 0);
        CGGradientRelease(gradient);
        CGColorSpaceRelease(space);
    }];
    [cache setObject:image forKey:key];
    return image;
}

// Одинаковая последовательность «случайных» чисел во всех копиях обоев
static CGFloat OWRandom(uint32_t *state, CGFloat from, CGFloat to) {
    *state = *state * 1664525u + 1013904223u;
    return from + (to - from) * ((*state >> 8) / 16777216.0);
}

// Все копии считают фазу от одной точки во времени, поэтому движутся синхронно
static void OWLoop(CALayer *layer, CAKeyframeAnimation *a, NSString *key, CFTimeInterval duration, CFTimeInterval shift) {
    a.duration = duration;
    a.beginTime = 1.0;
    a.timeOffset = shift;
    a.repeatCount = HUGE_VALF;
    a.removedOnCompletion = NO;
    [layer addAnimation:a forKey:key];
}

// ---------- Перспектива по значениям из прошивки iOS 13.4.1 для iPhone SE 2020 ----------
// SBFWallpaperSettings: экран блокировки 30×36, «Домой» 10×12, направление обратное; сдвиг — половина этих величин,
// вертикальная добавка 50, объёмный поворот 3,3° и 5,7° (радиус 100, m34 = −0,002).
// Приближения здесь нет: запас по краям даёт сама картинка.
void OWSetPerspective(UIView *view, BOOL on, BOOL home) {
    for (UIMotionEffect *effect in [view.motionEffects copy]) [view removeMotionEffect:effect];
    if (NSProcessInfo.processInfo.lowPowerModeEnabled) on = NO;
    CATransform3D depth = CATransform3DIdentity;
    if (on) depth.m34 = -0.002;
    view.layer.transform = depth;
    if (!on) return;
    CGFloat x = home ? 5 : 15, y = home ? 6 : 18, boost = 25;

    // тот же эффект, которым обои двигала сама iOS 13
    id parallax = [NSClassFromString(@"_UIParallaxMotionEffect") new];
    SEL magnitude = NSSelectorFromString(@"setSlideMagnitude:");
    if ([parallax respondsToSelector:magnitude]) {
        ((void (*)(id, SEL, CGSize))objc_msgSend)(parallax, magnitude, CGSizeMake(-x, -y));
        NSDictionary *values = @{@"setVerticalSlideAccelerationBoostFactor:": @(boost / y),
                                 @"setMaximumHorizontalTiltAngle:": @0.0576,
                                 @"setMaximumVerticalTiltAngle:": @0.0995,
                                 @"setRotatingSphereRadius:": @100.0};
        for (NSString *name in values) {
            SEL setter = NSSelectorFromString(name);
            if ([parallax respondsToSelector:setter])
                ((void (*)(id, SEL, double))objc_msgSend)(parallax, setter, [values[name] doubleValue]);
        }
        [view addMotionEffect:parallax];
        return;
    }

    // запасной путь обычными средствами
    NSMutableArray *effects = [NSMutableArray array];
    for (NSInteger axis = 0; axis < 2; axis++) {
        UIInterpolatingMotionEffect *m = [[UIInterpolatingMotionEffect alloc] initWithKeyPath:axis ? @"center.y" : @"center.x"
            type:axis ? UIInterpolatingMotionEffectTypeTiltAlongVerticalAxis : UIInterpolatingMotionEffectTypeTiltAlongHorizontalAxis];
        CGFloat reach = axis ? y : x;
        m.minimumRelativeValue = @(reach);
        m.maximumRelativeValue = @(-reach);
        [effects addObject:m];
    }
    UIMotionEffectGroup *group = [UIMotionEffectGroup new];
    group.motionEffects = effects;
    [view addMotionEffect:group];
}

@implementation OWBubblesView {
    NSDictionary *_spec;
    CGSize _built;
}

+ (Class)layerClass { return CAGradientLayer.class; }

- (instancetype)initWithFrame:(CGRect)frame spec:(NSDictionary *)spec {
    if ((self = [super initWithFrame:frame])) {
        _spec = [spec copy];
        self.clipsToBounds = YES;
        self.userInteractionEnabled = NO;
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(powerChanged)
                                                   name:NSProcessInfoPowerStateDidChangeNotification object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(powerChanged)
                                                   name:UIApplicationDidBecomeActiveNotification object:nil];
    }
    return self;
}

- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }

- (void)powerChanged {
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_built = CGSizeZero;
        [self setNeedsLayout];
    });
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    _built = CGSizeZero;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.bounds.size;
    if (size.width < 1 || CGSizeEqualToSize(size, _built)) return;
    _built = size;
    [[self.subviews copy] makeObjectsPerformSelector:@selector(removeFromSuperview)];

    CAGradientLayer *back = (CAGradientLayer *)self.layer;
    back.colors = @[(id)OWUIColor(_spec[@"top"], 1).CGColor, (id)OWUIColor(_spec[@"top"], 1).CGColor,
                    (id)OWUIColor(_spec[@"bottom"], 1).CGColor];
    back.locations = @[@0, @0.3, @1];

    BOOL dark = [_spec[@"dark"] boolValue];
    NSArray *colors = _spec[@"colors"];
    if (![colors isKindOfClass:NSArray.class] || !colors.count) return;
    BOOL still = NSProcessInfo.processInfo.lowPowerModeEnabled;
    uint32_t seed = 2166136261u;
    CFTimeInterval born = CACurrentMediaTime();
    for (NSArray *c in colors) seed = (seed ^ (uint32_t)([c.firstObject doubleValue] * 997)) * 16777619u;

    // Пузыри держатся группами, как на iOS 12–13
    CGPoint groups[5];
    for (NSInteger g = 0; g < 5; g++)
        groups[g] = CGPointMake(OWRandom(&seed, 0.1, 0.95) * size.width, (g + OWRandom(&seed, 0.1, 0.9)) / 5 * size.height);

    // три слоя глубины: мелкие, средние и крупные; чем ближе, тем сильнее смещение при наклоне
    for (NSInteger depth = 0; depth < 3; depth++) {
        UIView *plane = [[UIView alloc] initWithFrame:self.bounds];
        CGFloat shift = 6 + depth * 7;
        NSMutableArray *effects = [NSMutableArray array];
        for (NSInteger axis = 0; axis < 2; axis++) {
            UIInterpolatingMotionEffect *m = [[UIInterpolatingMotionEffect alloc] initWithKeyPath:axis ? @"center.y" : @"center.x"
                type:axis ? UIInterpolatingMotionEffectTypeTiltAlongVerticalAxis : UIInterpolatingMotionEffectTypeTiltAlongHorizontalAxis];
            m.minimumRelativeValue = @(-shift);
            m.maximumRelativeValue = @(shift);
            [effects addObject:m];
        }
        UIMotionEffectGroup *group = [UIMotionEffectGroup new];
        group.motionEffects = effects;
        if (!still) [plane addMotionEffect:group];
        [self addSubview:plane];

        NSInteger number = depth == 0 ? 10 : (depth == 1 ? 13 : 3);
        for (NSInteger i = 0; i < number; i++) {
            CGFloat d = size.width * (depth == 0 ? OWRandom(&seed, 0.06, 0.13)
                : (depth == 1 ? OWRandom(&seed, 0.17, 0.28) : OWRandom(&seed, 0.38, 0.52)));
            NSArray *color = colors[(NSUInteger)OWRandom(&seed, 0, colors.count - 0.001)];
            CGFloat alpha = dark ? OWRandom(&seed, 0.35, 0.85) : OWRandom(&seed, 0.28, 0.55);
            CGPoint home = groups[(i + depth * 2) % 5];
            CGFloat spread = size.width * 0.24;
            CGPoint start = CGPointMake(home.x + OWRandom(&seed, -spread, spread), home.y + OWRandom(&seed, -spread, spread));
            if (depth == 2) start = CGPointMake(i % 2 ? size.width * 0.96 : size.width * 0.04, OWRandom(&seed, 0.05, 0.95) * size.height);

            // картинка общая для пузырей одного цвета и слоя: берётся наибольший размер и уменьшается
            CGFloat widest = size.width * (depth == 0 ? 0.13 : (depth == 1 ? 0.28 : 0.52));
            CALayer *dot = [CALayer layer];
            dot.contents = (id)OWBubbleImage(color, widest,
                depth == 0 ? 0.62 : (depth == 1 ? 0.88 : 0.95)).CGImage;
            dot.minificationFilter = kCAFilterTrilinear;
            dot.opacity = alpha;
            dot.bounds = CGRectMake(0, 0, d, d);
            dot.position = start;
            CALayer *holder = [CALayer layer];
            holder.frame = plane.bounds;
            [holder addSublayer:dot];
            [plane.layer addSublayer:holder];

            // Медленное кружение около своего места: несколько точек в секунду
            CGFloat reach = size.width * (depth == 0 ? 0.06 : (depth == 1 ? 0.04 : 0.03));
            CGFloat turn = OWRandom(&seed, 0, 2 * M_PI), way = OWRandom(&seed, 0, 1) > 0.5 ? 1 : -1;
            NSMutableArray *path = [NSMutableArray array];
            for (NSInteger step = 0; step <= 4; step++) {
                CGFloat angle = turn + way * (step % 4) * M_PI_2;
                CGFloat r = reach * (step % 2 ? 0.7 : 1);
                [path addObject:[NSValue valueWithCGPoint:CGPointMake(start.x + r * cos(angle), start.y + r * sin(angle))]];
            }
            CFTimeInterval moveTime = OWRandom(&seed, 12, 22);
            CFTimeInterval lifeTime = OWRandom(&seed, 18, 34), growTime = OWRandom(&seed, 9, 17);
            CFTimeInterval phase = OWRandom(&seed, 0, 60);
            CFTimeInterval delay = OWRandom(&seed, 0.5, 2.8);
            if (still) continue;
            // Плавное появление при открытии: пузыри проступают по очереди
            if (self.window && !self.settled) {
                CABasicAnimation *appear = [CABasicAnimation animationWithKeyPath:@"opacity"];
                appear.fromValue = @0;
                appear.toValue = @1;
                appear.beginTime = born + delay;
                appear.duration = 1.6;
                appear.fillMode = kCAFillModeBackwards;
                appear.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
                [holder addAnimation:appear forKey:@"appear"];
            }
            CAKeyframeAnimation *move = [CAKeyframeAnimation animationWithKeyPath:@"position"];
            move.values = path;
            move.calculationMode = kCAAnimationCubicPaced;
            OWLoop(dot, move, @"move", moveTime, fmod(phase, moveTime));
            // пузырь долго горит, гаснет и снова проступает
            CAKeyframeAnimation *life = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
            life.values = @[@0, @(alpha), @(alpha), @0, @0];
            life.keyTimes = @[@0, @0.12, @0.82, @0.94, @1];
            OWLoop(dot, life, @"life", lifeTime, fmod(phase, lifeTime));
            CAKeyframeAnimation *grow = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
            grow.values = @[@1, @1.07, @0.95, @1];
            OWLoop(dot, grow, @"grow", growTime, fmod(phase, growTime));
        }
    }
}
@end

// ---------- Ролик Live-обоев: вперёд при удержании, назад после отпускания ----------
static NSHashTable *sOWMovies;

BOOL OWMoviesBusy(void) {
    for (OWMovieView *movie in sOWMovies)
        if (movie.busy && movie.window && !movie.hidden) return YES;
    return NO;
}

// Ролик без звуковой дорожки: иначе плеер занимает звук и останавливает музыку, даже будучи беззвучным
static AVPlayerItem *OWSilentItem(NSURL *url) {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    AVAssetTrack *video = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
    AVMutableComposition *silent = [AVMutableComposition composition];
    AVMutableCompositionTrack *track = [silent addMutableTrackWithMediaType:AVMediaTypeVideo
                                                          preferredTrackID:kCMPersistentTrackID_Invalid];
    if (video && [track insertTimeRange:video.timeRange ofTrack:video atTime:kCMTimeZero error:nil]) {
        track.preferredTransform = video.preferredTransform;
        return [AVPlayerItem playerItemWithAsset:silent];
    }
#pragma clang diagnostic pop
    return [AVPlayerItem playerItemWithURL:url];
}

@implementation OWMovieView {
    AVPlayer *_player;
    NSInteger _turn;
}

+ (Class)layerClass { return AVPlayerLayer.class; }

- (instancetype)initWithFrame:(CGRect)frame path:(NSString *)path {
    if ((self = [super initWithFrame:frame])) {
        _path = [path copy];
        if (!sOWMovies) sOWMovies = [NSHashTable weakObjectsHashTable];
        [sOWMovies addObject:self];
        self.userInteractionEnabled = NO;
        _player = [AVPlayer playerWithPlayerItem:OWSilentItem([NSURL fileURLWithPath:path])];
        _player.muted = YES;
        _player.preventsDisplaySleepDuringVideoPlayback = NO;
        _player.allowsExternalPlayback = NO;
        // Первый кадр виден всегда: в покое и в движении картинка выводится одинаково, без скачка яркости
        AVPlayerLayer *layer = (AVPlayerLayer *)self.layer;
        layer.videoGravity = AVLayerVideoGravityResizeAspectFill;
        layer.player = _player;
        [_player seekToTime:kCMTimeZero toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
    }
    return self;
}

- (void)start {
    _turn++;
    _busy = YES;
    [_player play];
}

- (void)rewind {
    NSInteger turn = ++_turn;
    double now = CMTimeGetSeconds(_player.currentTime);
    if (!(now > 0.02)) { [self settle]; return; }
    AVPlayerItem *item = _player.currentItem;
    if (!item.canPlayReverse) { [self stepBack:turn]; return; }
    float speed = item.canPlayFastReverse ? 1.6f : 1.0f;
    _player.rate = -speed;
    __weak OWMovieView *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((now / speed + 0.1) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf settleTurn:turn];
    });
}

- (void)settleTurn:(NSInteger)turn {
    if (_turn == turn) [self settle];
}

// Запасной путь, если ролик нельзя проиграть назад: перематываем по кадру
- (void)stepBack:(NSInteger)turn {
    if (_turn != turn) return;
    [_player pause];
    double now = CMTimeGetSeconds(_player.currentTime);
    if (!(now > 0.06)) { [self settle]; return; }
    __weak OWMovieView *weakSelf = self;
    [_player seekToTime:CMTimeMakeWithSeconds(now - 0.055, 600) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero
      completionHandler:^(BOOL finished) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NSEC_PER_SEC / 30)), dispatch_get_main_queue(), ^{
            [weakSelf stepBack:turn];
        });
    }];
}

- (void)settle {
    _busy = NO;
    [_player pause];
    [_player seekToTime:kCMTimeZero toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
}
@end
