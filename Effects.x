// 1.1: анимации, общие для «Настроек» и SpringBoard: «пузыри» и ролики Live-обоев.
#import "OW.h"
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

// ---------- Перспектива: обои чуть увеличены и смещаются при наклоне ----------
void OWSetPerspective(UIView *view, BOOL on) {
    for (UIMotionEffect *effect in [view.motionEffects copy]) [view removeMotionEffect:effect];
    if (NSProcessInfo.processInfo.lowPowerModeEnabled) on = NO;
    view.transform = on ? CGAffineTransformMakeScale(1.12, 1.12) : CGAffineTransformIdentity;
    if (!on) return;
    NSMutableArray *effects = [NSMutableArray array];
    for (NSInteger axis = 0; axis < 2; axis++) {
        UIInterpolatingMotionEffect *m = [[UIInterpolatingMotionEffect alloc] initWithKeyPath:axis ? @"center.y" : @"center.x"
            type:axis ? UIInterpolatingMotionEffectTypeTiltAlongVerticalAxis : UIInterpolatingMotionEffectTypeTiltAlongHorizontalAxis];
        m.minimumRelativeValue = @(-18);
        m.maximumRelativeValue = @(18);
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
    back.colors = @[(id)OWUIColor(_spec[@"top"], 1).CGColor, (id)OWUIColor(_spec[@"bottom"], 1).CGColor];

    BOOL dark = [_spec[@"dark"] boolValue];
    NSArray *colors = _spec[@"colors"];
    if (![colors isKindOfClass:NSArray.class] || !colors.count) return;
    BOOL still = NSProcessInfo.processInfo.lowPowerModeEnabled;
    uint32_t seed = 2166136261u;
    CFTimeInterval born = CACurrentMediaTime();
    for (NSArray *c in colors) seed = (seed ^ (uint32_t)([c.firstObject doubleValue] * 997)) * 16777619u;

    // три слоя глубины: чем ближе пузырь, тем сильнее он смещается при наклоне телефона
    for (NSInteger depth = 0; depth < 3; depth++) {
        UIView *plane = [[UIView alloc] initWithFrame:self.bounds];
        CGFloat shift = 8 + depth * 11;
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

        NSInteger number = depth == 0 ? 16 : (depth == 1 ? 11 : 6);
        for (NSInteger i = 0; i < number; i++) {
            CGFloat d = size.width * (depth == 0 ? OWRandom(&seed, 0.03, 0.10)
                : (depth == 1 ? OWRandom(&seed, 0.11, 0.22) : OWRandom(&seed, 0.24, 0.44)));
            NSArray *color = colors[(NSUInteger)OWRandom(&seed, 0, colors.count - 0.001)];
            CGFloat alpha = dark ? OWRandom(&seed, 0.3, 0.85) : OWRandom(&seed, 0.22, 0.55);
            CGPoint start = CGPointMake(OWRandom(&seed, 0, size.width), OWRandom(&seed, 0, size.height));

            CAGradientLayer *dot = [CAGradientLayer layer];
            dot.type = kCAGradientLayerRadial;
            dot.startPoint = CGPointMake(0.5, 0.5);
            dot.endPoint = CGPointMake(1, 1);
            dot.colors = @[(id)OWUIColor(color, alpha).CGColor, (id)OWUIColor(color, alpha * 0.92).CGColor,
                           (id)OWUIColor(color, 0).CGColor];
            dot.locations = @[@0, @(depth == 0 ? 0.7 : 0.9), @1];
            dot.bounds = CGRectMake(0, 0, d, d);
            dot.position = start;
            CALayer *holder = [CALayer layer];
            holder.frame = plane.bounds;
            [holder addSublayer:dot];
            [plane.layer addSublayer:holder];

            NSMutableArray *path = [NSMutableArray arrayWithObject:[NSValue valueWithCGPoint:start]];
            CGFloat reach = size.width * 0.35;
            for (NSInteger step = 0; step < 3; step++) {
                CGPoint next = CGPointMake(start.x + OWRandom(&seed, -reach, reach), start.y + OWRandom(&seed, -reach, reach));
                [path addObject:[NSValue valueWithCGPoint:next]];
            }
            [path addObject:path.firstObject];
            CFTimeInterval moveTime = OWRandom(&seed, 18, 32) + depth * 5;
            CFTimeInterval fadeTime = OWRandom(&seed, 6, 14), growTime = OWRandom(&seed, 9, 18);
            CFTimeInterval phase = OWRandom(&seed, 0, 30);
            CFTimeInterval delay = OWRandom(&seed, 0.5, 2.8);
            if (still) continue;
            // Плавное появление, как на iOS 12–13: пузыри проступают по очереди
            if (self.window) {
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
            OWLoop(dot, move, @"move", moveTime, phase);
            CAKeyframeAnimation *fade = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
            fade.values = @[@1, @0.3, @1];
            OWLoop(dot, fade, @"fade", fadeTime, phase);
            CAKeyframeAnimation *grow = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
            grow.values = @[@1, @1.18, @0.88, @1];
            OWLoop(dot, grow, @"grow", growTime, phase);
        }
    }
}
@end

// ---------- Ролик Live-обоев: вперёд при удержании, назад после отпускания ----------
@implementation OWMovieView {
    AVPlayer *_player;
    NSInteger _turn;
}

+ (Class)layerClass { return AVPlayerLayer.class; }

- (instancetype)initWithFrame:(CGRect)frame path:(NSString *)path {
    if ((self = [super initWithFrame:frame])) {
        _path = [path copy];
        self.userInteractionEnabled = NO;
        _player = [AVPlayer playerWithURL:[NSURL fileURLWithPath:path]];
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
    [_player pause];
    [_player seekToTime:kCMTimeZero toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
}
@end
