// 1.1: анимации, общие для «Настроек» и SpringBoard: «пузыри» и ролики Live-обоев.
#import "OW.h"
#import <objc/message.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <SpriteKit/SpriteKit.h>
#import <CoreMotion/CoreMotion.h>
#import <notify.h>

BOOL OWUILocked(void);   // Notifications.x

// ---------- Динамические обои: вариант и его цвета ----------
// Файлов с цветами вариантов (<вариант>.bokehScene) в прошивке нет, поэтому цвета берутся
// с миниатюры варианта из той же прошивки.
typedef struct { CGFloat r, g, b, light, hue, sat, max; } OWPixel;

static int OWByLight(const void *a, const void *b) {
    CGFloat x = ((const OWPixel *)a)->light, y = ((const OWPixel *)b)->light;
    return x < y ? -1 : (x > y ? 1 : 0);
}

static NSArray *OWColor(OWPixel p) { return @[@(p.r), @(p.g), @(p.b)]; }

NSDictionary *OWBubbleSpec(UIImage *thumb, NSString *variant) {
    enum { W = 40, H = 70 };
    static uint8_t data[W * H * 4];
    memset(data, 0, sizeof(data));
    NSMutableDictionary *spec = [NSMutableDictionary dictionary];
    if (variant.length) spec[@"variant"] = variant;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(data, W, H, 8, W * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!ctx || !thumb.CGImage) {
        if (ctx) CGContextRelease(ctx);
        spec[@"dark"] = @YES;
        return spec;
    }
    CGContextDrawImage(ctx, CGRectMake(0, 0, W, H), thumb.CGImage);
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
    spec[@"dark"] = @(dark);
    if (colors.count) spec[@"colors"] = colors;
    spec[@"top"] = OWColor(top[nTop * 3 / 10]);
    spec[@"bottom"] = OWColor(bottom[nBottom * 3 / 10]);
    return spec;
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

// ---------- Динамические обои iOS 13.4.1 ----------
// Перенесено из ProceduralWallpapers.bundle прошивки (классы Bokeh, BokehScene, BokehParallaxScene,
// WKMotionManager): те же формулы и числа. Картинки кружков берутся из прошивки при сборке (папка Bokeh).
static NSString *const kOWBokeh = @"/var/jb/Library/OldWallpaper15/Bokeh/";

static double OWRand(void) { return arc4random() / 4294967296.0; }

// WKInfiniteImpulseResponseFilter, «инерционный» фильтр нижних частот с коэффициентом 0,99
typedef struct { double in[5], out[5]; } OWFilter;

static double OWFiltered(OWFilter *f, double value) {
    const double c = 0.99;
    const double forward[5] = {c, -0.3 * c, 0.5 * c, 0.3 * c, 0.15 * c};
    const double back[5] = {1, c - 1, 0.4 * c, 0.15 * c, 0.1 * c};
    memmove(f->in + 1, f->in, 4 * sizeof(double));
    f->in[0] = value;
    double result = 0;
    for (int i = 0; i < 5; i++) result += forward[i] * f->in[i];
    for (int i = 1; i < 5; i++) result -= back[i] * f->out[i - 1];
    memmove(f->out + 1, f->out, 4 * sizeof(double));
    f->out[0] = result;
    return result;
}

@interface OWBokehNode : SKSpriteNode
@property (nonatomic) CGFloat depth;      // parallaxMultiplier
@property (nonatomic) CGPoint place;      // layoutPosition
@property (nonatomic) CGPoint drift;      // driftSpeed
@end
@implementation OWBokehNode
@end

@interface OWBokehScene : SKScene
- (instancetype)initWithSize:(CGSize)size data:(NSDictionary *)data;
- (void)applyHome:(BOOL)home;
- (void)transitionIn;
- (void)presimulate;
- (void)place;
- (void)restart;
@property (nonatomic, strong) CMMotionManager *motion;
@end

@implementation OWBokehScene {
    NSArray<SKTexture *> *_circles;
    NSArray *_colors, *_frequency;
    NSInteger _total;
    SKBlendMode _blend;
    SKEffectNode *_world;
    SKSpriteNode *_picture;
    NSMutableArray<OWBokehNode *> *_nodes;
    CGRect _box;                // cameraBox
    CGPoint _camera;
    double _filterA, _tiltX, _tiltY;
    NSTimeInterval _last;
    OWFilter _fx, _fy, _fz;
    double _x, _y, _z;
    double _lastSample;
}

// размеры считаются от площади экрана
- (CGFloat)areaScale { return self.size.width * self.size.height * 1.84584e-06 + 0.664501; }

- (instancetype)initWithSize:(CGSize)size data:(NSDictionary *)data {
    if (!(self = [super initWithSize:size])) return nil;
    self.scaleMode = SKSceneScaleModeResizeFill;
    self.anchorPoint = CGPointMake(0.5, 0.5);
    _last = -1;
    _nodes = [NSMutableArray array];

    // двенадцать картинок от резкой (ближние) к самой размытой (дальние)
    NSMutableArray *circles = [NSMutableArray array];
    for (NSString *name in @[@"", @"", @"_2", @"_2", @"_2", @"_2", @"_4", @"_6", @"_12", @"_15", @"_20", @"_20"]) {
        UIImage *image = [UIImage imageWithContentsOfFile:
            [NSString stringWithFormat:@"%@bokehCircle%@.png", kOWBokeh, name]];
        if (image) [circles addObject:[SKTexture textureWithImage:image]];
    }
    _circles = circles.count == 12 ? circles : nil;

    _colors = data[@"_BokehColors"];
    _frequency = data[@"_BokehColorFrequency"];
    if (![_colors isKindOfClass:NSArray.class] || !_colors.count)
        _colors = @[[UIColor colorWithRed:0 green:0.21 blue:0.31 alpha:0.7],
                    [UIColor colorWithRed:1 green:0.63 blue:0.29 alpha:0.8],
                    [UIColor colorWithRed:0.98 green:0.99 blue:0.93 alpha:0.6],
                    [UIColor colorWithRed:0.97 green:0 blue:0 alpha:0.7],
                    [UIColor colorWithRed:0 green:0.92 blue:0.86 alpha:0.65]];
    if (![_frequency isKindOfClass:NSArray.class] || _frequency.count != _colors.count) _frequency = nil;
    for (NSUInteger i = 0; i < _colors.count; i++) _total += _frequency ? [_frequency[i] integerValue] : 1;

    UIColor *back = data[@"_BokehBGColor"];
    self.backgroundColor = [back isKindOfClass:UIColor.class] ? back : UIColor.blackColor;
    NSNumber *blend = data[@"_BokehBlendMode"];
    _blend = blend ? (SKBlendMode)blend.integerValue : SKBlendModeAdd;

    _world = [SKEffectNode node];
    _world.shouldEnableEffects = [data[@"_BokehTwoPassBlending"] boolValue];
    _world.blendMode = (SKBlendMode)[data[@"_BokehFinalBlendMode"] integerValue];
    [self addChild:_world];

    UIImage *picture = data[@"_OWBackImage"];
    if (picture) {
        _picture = [SKSpriteNode spriteNodeWithTexture:[SKTexture textureWithImage:picture] size:size];
        _picture.zPosition = -10;
        [self addChild:_picture];
    }

    _box = CGRectMake(-31.5 * self.areaScale, -22.5 * self.areaScale, 63 * self.areaScale, 45 * self.areaScale);
    [self applyHome:NO];
    if (_circles) {
        NSNumber *count = data[@"_BokehNumCircles"];
        NSInteger number = (NSInteger)((size.width * size.height * 1.2169e-06 + 0.778816) * (count ? count.intValue : 25));
        for (NSInteger i = 0; i < number; i++) [self addCircle];
    }
    return self;
}

// экран блокировки и «Домой»: на «Домой» всё медленнее, а наклон двигает меньше
- (void)applyHome:(BOOL)home {
    CGFloat scale = self.areaScale;
    self.speed = home ? 0.4 : 0.75;
    _filterA = home ? 0.98 : 0.985;
    if (home) {
        CGSize size = CGSizeMake(scale * 1.05 * 17.5, scale * 1.05 * 12.5);
        CGPoint origin = CGPointMake(_camera.x + (_box.origin.x - _camera.x) * size.width / _box.size.width,
                                     _camera.y + (_box.origin.y - _camera.y) * size.height / _box.size.height);
        _box = (CGRect){origin, size};
    } else {
        _box = CGRectMake(-31.5 * scale, -22.5 * scale, 63 * scale, 45 * scale);
    }
}

- (void)relocate:(OWBokehNode *)node {
    CGRect frame = CGRectMake(-self.size.width / 2, -self.size.height / 2, self.size.width, self.size.height);
    double z, e = 0.75;
    if (OWRand() < 0.12) {
        z = 10 + 2 * OWRand();
        if (OWRand() >= 0.75) e = OWRand() < 0.65 ? z * 0.125 + 0.875 : z / 3 + 2.0 / 3;
    } else {
        z = 0.4 + 5.6 * OWRand();
        if (OWRand() >= 0.75) e = OWRand() < 0.5 ? z : z / 3 + 2.0 / 3;
    }
    CGRect area = CGRectInset(frame, -0.1 * e * _box.size.width, -e * _box.size.height);
    NSInteger blur = MAX(0, MIN(11, (NSInteger)llround(11 * (1 - z / 12))));
    NSInteger pick = llround(_total * OWRand());
    UIColor *color = _colors.firstObject;
    for (NSUInteger i = 0; i < _colors.count; i++) {
        pick -= _frequency ? [_frequency[i] integerValue] : 1;
        if (pick <= 0) { color = _colors[i]; break; }
    }
    SKTexture *texture = _circles[blur];
    node.color = color;
    node.texture = texture;
    node.blendMode = _blend;
    [node setScale:1];
    node.alpha = 0;
    node.size = texture.size;
    node.colorBlendFactor = 1;
    node.depth = z;
    [node setScale:(0.25 + z * 0.0916667) * sqrt(0.319149 + self.size.width * 0.00212766)];
    node.drift = OWRand() < 0.35 ? CGPointMake(24 * OWRand() - 12, 24 * OWRand() - 12) : CGPointZero;
    CGSize size = node.size;
    double left = CGRectGetMinX(area) - size.width * 0.25, right = CGRectGetMaxX(area) + size.width * 0.5;
    double low = CGRectGetMinY(area) - size.height * 0.25, high = CGRectGetMaxY(area) + size.height * 0.5;
    node.place = CGPointMake(left + OWRand() * (right - left), low + OWRand() * (high - low));
}

static SKAction *OWPause(NSTimeInterval time) { return [SKAction waitForDuration:time withRange:0.3]; }

- (SKAction *)wobble {
    SKAction *wide = [SKAction sequence:@[[SKAction scaleXBy:0.985 y:1 duration:0.2], OWPause(0.2),
                                          [SKAction scaleXBy:1.01523 y:1 duration:0.2], OWPause(0.2)]];
    SKAction *tall = [SKAction sequence:@[[SKAction scaleXBy:1 y:0.985 duration:0.2], OWPause(0.2),
                                          [SKAction scaleXBy:1 y:1.01523 duration:0.2], OWPause(0.2)]];
    return [SKAction group:@[[SKAction repeatActionForever:wide], [SKAction repeatActionForever:tall]]];
}

- (SKAction *)flicker {
    double amount = 0.1 + 0.1 * OWRand(), choose = OWRand(), r = OWRand();
    double time = (choose < 0.15 ? 0.2 + 0.3 * r : 0.5 + 0.5 * r) * 0.5;
    double other = OWRand(), q = OWRand();
    double pause = other < 0.15 ? 0.25 + 0.5 * q : 0.25 * q;
    SKAction *wait = [SKAction waitForDuration:pause withRange:pause * 0.2];
    return [SKAction repeatActionForever:[SKAction sequence:@[
        [SKAction fadeAlphaBy:-amount duration:time], wait, [SKAction fadeAlphaBy:amount duration:time], wait]]];
}

// проступить, мерцать несколько секунд, погаснуть и появиться в другом месте
- (SKAction *)fading:(OWBokehNode *)node {
    SKAction *show = [SKAction fadeInWithDuration:3 + 1.5 * OWRand()];
    SKAction *hide = [SKAction fadeOutWithDuration:3 + 1.5 * OWRand()];
    show.timingMode = hide.timingMode = SKActionTimingEaseInEaseOut;
    __weak OWBokehScene *scene = self;
    __weak OWBokehNode *dot = node;
    SKAction *start = [SKAction runBlock:^{ [dot runAction:[scene flicker] withKey:@"flicker"]; }];
    SKAction *stop = [SKAction runBlock:^{ [dot removeActionForKey:@"flicker"]; }];
    SKAction *move = [SKAction runBlock:^{ if (dot) [scene relocate:dot]; }];
    return [SKAction repeatActionForever:[SKAction sequence:@[show, start,
        [SKAction waitForDuration:5 withRange:7], stop, hide, move]]];
}

- (void)addCircle {
    OWBokehNode *node = [OWBokehNode new];
    [self relocate:node];
    [_nodes addObject:node];
    [_world addChild:node];
    if (OWRand() < 0.5) [node runAction:[SKAction repeatActionForever:
        [SKAction rotateByAngle:(2 * OWRand() - 1) * 25 * M_PI duration:25 + 125 * OWRand()]] withKey:@"spin"];
    if (OWRand() < 0.5) [node runAction:[self wobble] withKey:@"wobble"];
}

// появление волнами: сначала дальние, потом всё более близкие
- (void)transitionIn {
    SKAction *show = [SKAction fadeAlphaBy:1 duration:1.8];
    show.timingMode = SKActionTimingEaseIn;
    for (OWBokehNode *node in _nodes) {
        double jitter = 0.08 * OWRand();
        for (NSString *key in @[@"transitionIn", @"fading", @"flicker"]) [node removeActionForKey:key];
        SKAction *steps = node.alpha > 0
            ? [SKAction sequence:@[show, [SKAction fadeAlphaTo:1 duration:0], [self fading:node]]]
            : [SKAction sequence:@[[SKAction waitForDuration:round(node.depth / 3) * 0.55 + jitter],
                                   [SKAction fadeAlphaTo:0 duration:0], show, [self fading:node]]];
        [node runAction:steps withKey:@"transitionIn"];
    }
}

// неподвижная картинка (энергосбережение, миниатюра): пузыри уже на местах и разной яркости
- (void)presimulate {
    for (OWBokehNode *node in _nodes) {
        [self relocate:node];
        node.alpha = OWRand();
    }
    [self place];
}

- (void)place {
    for (OWBokehNode *node in _nodes)
        node.position = CGPointMake(node.place.x + _camera.x * node.depth, node.place.y + _camera.y * node.depth);
}

- (void)restart { _last = -1; }

// наклон телефона двигает «камеру», а каждый пузырь смещается тем сильнее, чем он ближе
- (void)readTilt {
    CMAccelerometerData *data = self.motion.accelerometerData;
    if (data && data.timestamp != _lastSample) {
        _lastSample = data.timestamp;
        _x = OWFiltered(&_fx, data.acceleration.x);
        _y = OWFiltered(&_fy, data.acceleration.y);
        _z = OWFiltered(&_fz, data.acceleration.z);
    }
    double length = sqrt(_x * _x + _y * _y + _z * _z);
    double k = length > 0 ? 70 / length : 70;
    double u = round(k * _x) / 70, v = round(k * _y) * (1.5 / 70) + 0.75;
    _tiltX = _tiltX * _filterA + u * (1 - _filterA);
    _tiltY = _tiltY * _filterA + v * (1 - _filterA);
    double x = _box.origin.x + _box.size.width * (_tiltX * 0.5 + 0.5);
    double y = _box.origin.y + _box.size.height * (_tiltY * 0.5 + 0.5);
    x = round(x * 100) / 100;
    y = round(y * 100) / 100;
    _camera = CGPointMake(MIN(MAX(x, CGRectGetMinX(_box)), CGRectGetMaxX(_box)),
                          MIN(MAX(y, CGRectGetMinY(_box)), CGRectGetMaxY(_box)));
}

- (void)update:(NSTimeInterval)now {
    double step = _last < 0 ? 1.0 / 60 : MIN(now - _last, 0.25);
    _last = now;
    if (self.motion) [self readTilt];
    _picture.size = self.size;
    for (OWBokehNode *node in _nodes)
        node.place = CGPointMake(node.place.x + step * node.drift.x * self.speed,
                                 node.place.y + step * node.drift.y * self.speed);
    [self place];
}
@end

static UIColor *OWUIColor(NSArray *c, CGFloat alpha) {
    if (![c isKindOfClass:NSArray.class] || c.count < 3) return nil;
    return [UIColor colorWithRed:[c[0] doubleValue] green:[c[1] doubleValue] blue:[c[2] doubleValue] alpha:alpha];
}

// Настройки сцены в том виде, в каком их читает BokehScene. Чего нет в выбранном варианте,
// сцена берёт из значений прошивки по умолчанию (чёрный фон, сложение цветов, 25 кружков).
static NSDictionary *OWBokehData(NSDictionary *spec) {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    BOOL dark = spec[@"dark"] ? [spec[@"dark"] boolValue] : YES;
    NSArray *list = spec[@"colors"];
    NSMutableArray *colors = [NSMutableArray array];
    if ([list isKindOfClass:NSArray.class])
        for (NSArray *c in list) {
            UIColor *color = OWUIColor(c, dark ? 0.75 : 0.6);
            if (color) [colors addObject:color];
        }
    if (colors.count) result[@"_BokehColors"] = colors;
    UIColor *top = OWUIColor(spec[@"top"], 1), *bottom = OWUIColor(spec[@"bottom"], 1);
    if (!dark && top && bottom) {
        // светлые варианты: переход цвета сверху вниз, кружки накладываются обычным способом
        UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
        format.scale = 1;
        format.opaque = YES;
        result[@"_OWBackImage"] = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8, 256) format:format]
            imageWithActions:^(UIGraphicsImageRendererContext *context) {
            CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
            CGGradientRef gradient = CGGradientCreateWithColors(space,
                (__bridge CFArrayRef)@[(id)top.CGColor, (id)bottom.CGColor], NULL);
            CGContextDrawLinearGradient(context.CGContext, gradient, CGPointZero, CGPointMake(0, 256), 0);
            CGGradientRelease(gradient);
            CGColorSpaceRelease(space);
        }];
        result[@"_BokehBlendMode"] = @(SKBlendModeAlpha);
    }
    return result;
}

// не виден ли сейчас рабочий стол SpringBoard: погас экран или поверх открыто приложение
static BOOL OWWallpaperCovered(void) {
    static int token = NOTIFY_TOKEN_INVALID;
    if (token == NOTIFY_TOKEN_INVALID) notify_register_check("com.apple.springboard.hasBlankedScreen", &token);
    uint64_t blank = 0;
    if (token != NOTIFY_TOKEN_INVALID && notify_get_state(token, &blank) == NOTIFY_STATUS_OK && blank) return YES;
    id app = UIApplication.sharedApplication;
    SEL front = NSSelectorFromString(@"_accessibilityFrontMostApplication");
    if (![app respondsToSelector:front] || OWUILocked()) return NO;
    return ((id (*)(id, SEL))objc_msgSend)(app, front) != nil;
}

@implementation OWBubblesView {
    NSDictionary *_spec;
    CGSize _built;
    SKView *_stage;
    OWBokehScene *_scene;
    CMMotionManager *_motion;
    NSTimer *_watch;
}

- (instancetype)initWithFrame:(CGRect)frame spec:(NSDictionary *)spec {
    if ((self = [super initWithFrame:frame])) {
        _spec = [spec copy];
        self.clipsToBounds = YES;
        self.userInteractionEnabled = NO;
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(powerChanged)
                                                   name:NSProcessInfoPowerStateDidChangeNotification object:nil];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_watch invalidate];
    [_motion stopAccelerometerUpdates];
}

- (void)powerChanged {
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_built = CGSizeZero;
        [self setNeedsLayout];
    });
}

- (void)setHome:(BOOL)home {
    if (_home == home) return;
    _home = home;
    [_scene applyHome:home];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [_watch invalidate];
    _watch = nil;
    if (self.window) {
        __weak OWBubblesView *weakSelf = self;
        _watch = [NSTimer timerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer) { [weakSelf watch]; }];
        [NSRunLoop.mainRunLoop addTimer:_watch forMode:NSRunLoopCommonModes];
        [self setNeedsLayout];
    }
    [self watch];
}

// пузыри и датчик работают, только пока обои видны
- (void)watch {
    BOOL seen = _scene != nil && self.window != nil && !NSProcessInfo.processInfo.lowPowerModeEnabled;
    for (UIView *view = self; seen && view; view = view.superview)
        if (view.hidden || view.alpha < 0.01) seen = NO;
    if (seen && [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"])
        seen = !OWWallpaperCovered();
    if (seen) {
        if (!_motion) _motion = [CMMotionManager new];
        if (!_motion.accelerometerActive && _motion.accelerometerAvailable) {
            _motion.accelerometerUpdateInterval = 1.0 / 60;
            [_motion startAccelerometerUpdates];
        }
        _scene.motion = _motion;
        if (_stage.paused) {
            [_scene restart];
            _stage.paused = NO;
        }
    } else {
        [_motion stopAccelerometerUpdates];
        if (_scene && !NSProcessInfo.processInfo.lowPowerModeEnabled) _stage.paused = YES;
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.bounds.size;
    if (size.width < 1 || CGSizeEqualToSize(size, _built)) return;
    _built = size;
    [_stage removeFromSuperview];
    NSDictionary *data = OWBokehData(_spec);
    _stage = [[SKView alloc] initWithFrame:self.bounds];
    _stage.userInteractionEnabled = NO;
    [self addSubview:_stage];
    _scene = [[OWBokehScene alloc] initWithSize:size data:data];
    [_scene applyHome:_home];
    BOOL still = NSProcessInfo.processInfo.lowPowerModeEnabled;
    if (still || self.settled) [_scene presimulate];
    [_stage presentScene:_scene];
    if (still) {
        SKView *stage = _stage;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            stage.paused = YES;
        });
    } else {
        [_scene transitionIn];
        [self watch];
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

// Плеер всё равно включает звуковой сеанс своего процесса, а обычный сеанс прерывает чужую музыку.
// Фоновый сеанс со смешиванием её не трогает.
static void OWKeepMusic(void) {
    AVAudioSession *session = AVAudioSession.sharedInstance;
    if ([session.category isEqualToString:AVAudioSessionCategoryAmbient] &&
        (session.categoryOptions & AVAudioSessionCategoryOptionMixWithOthers)) return;
    [session setCategory:AVAudioSessionCategoryAmbient
             withOptions:AVAudioSessionCategoryOptionMixWithOthers error:nil];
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
        OWKeepMusic();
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
    OWKeepMusic();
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
