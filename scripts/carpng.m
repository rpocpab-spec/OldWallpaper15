// Достаёт картинки темы и значки яркости из Assets.car настроек iOS 13 (запускается на macOS при сборке)
#import <AppKit/AppKit.h>
#include <dlfcn.h>

@interface NSObject (OWCatalog)
- (instancetype)initWithURL:(NSURL *)url error:(NSError **)error;
- (id)imageWithName:(NSString *)name scaleFactor:(double)scale;
- (CGImageRef)image;
- (double)scale;
- (NSArray *)allImageNames;
- (NSArray *)imagesWithName:(NSString *)name;
- (id)imageWithName:(NSString *)name scaleFactor:(double)scale deviceIdiom:(long long)idiom;
- (id)imageWithName:(NSString *)name scaleFactor:(double)scale appearanceName:(NSString *)appearance;
@end

static int OWSave(CGImageRef image, NSString *to) {
    NSData *png = [[[NSBitmapImageRep alloc] initWithCGImage:image] representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    if (![png writeToFile:to atomically:YES]) return 1;
    NSLog(@"%@ %zux%zu", to, CGImageGetWidth(image), CGImageGetHeight(image));
    return 0;
}

@interface NSObject (OWGlyphs)
- (id)namedVectorGlyphWithName:(NSString *)name scaleFactor:(double)scale deviceIdiom:(long long)idiom
               layoutDirection:(long long)direction glyphSize:(long long)size glyphWeight:(long long)weight
                glyphPointSize:(double)points appearanceName:(NSString *)appearance;
@end

// обрезает прозрачные поля: размеры значков в твике задаются по самому рисунку
static CGImageRef OWTrim(CGImageRef image) {
    size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
    NSMutableData *pixels = [NSMutableData dataWithLength:width * height * 4];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels.mutableBytes, width, height, 8, width * 4, space,
                                                 (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    CGContextDrawImage(context, CGRectMake(0, 0, width, height), image);
    CGContextRelease(context);
    const uint8_t *data = pixels.bytes;
    size_t left = width, right = 0, top = height, bottom = 0;
    for (size_t y = 0; y < height; y++)
        for (size_t x = 0; x < width; x++) {
            if (data[(y * width + x) * 4 + 3] < 10) continue;
            left = MIN(left, x);
            right = MAX(right, x);
            top = MIN(top, y);
            bottom = MAX(bottom, y);
        }
    if (right < left || bottom < top) return NULL;
    return CGImageCreateWithImageInRect(image, CGRectMake(left, top, right - left + 1, bottom - top + 1));
}

// сколько закрашенных точек в левой (0) или правой (1) половине
static size_t OWInk(CGImageRef image, int half) {
    size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image), count = 0;
    NSMutableData *pixels = [NSMutableData dataWithLength:width * height * 4];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels.mutableBytes, width, height, 8, width * 4, space,
                                                 (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    CGContextDrawImage(context, CGRectMake(0, 0, width, height), image);
    CGContextRelease(context);
    const uint8_t *data = pixels.bytes;
    for (size_t y = 0; y < height; y++)
        for (size_t x = half ? width / 2 : 0; x < (half ? width : width / 2); x++)
            if (data[(y * width + x) * 4 + 3] > 128) count++;
    return count;
}

// значки модулей Пункта управления iOS 13: берутся как есть, вместе с полями
static int OWNamed(NSObject *catalog, NSString *folder, int count, char **names) {
    for (int i = 0; i < count; i++) {
        NSString *name = @(names[i]);
        NSObject *named = [catalog imageWithName:name scaleFactor:2];
        CGImageRef image = [named image];
        if (!image) {
            NSLog(@"missing %@ in %@", name, [catalog allImageNames]);
            return 1;
        }
        if (OWSave(image, [folder stringByAppendingFormat:@"/%@@2x.png", name])) return 1;
    }
    return 0;
}

// значки плеера из набора SF Symbols самой iOS 13: в iOS 17 они нарисованы иначе
static int OWGlyphs(NSObject *catalog, NSString *folder) {
    for (NSString *name in @[@"backward.fill", @"forward.fill", @"play.fill", @"pause.fill",
                             @"airplayaudio", @"speaker.1.fill", @"speaker.2.fill"]) {
        CGImageRef tight = NULL;
        // у динамиков есть зеркальные варианты, и без указания направления письма они не находятся
        for (long long direction = 0; direction <= 6 && !tight; direction++)
            for (long long idiom = 0; idiom < 2 && !tight; idiom++) {
                NSObject *glyph = [catalog namedVectorGlyphWithName:name scaleFactor:2 deviceIdiom:idiom
                    layoutDirection:direction glyphSize:2 glyphWeight:4 glyphPointSize:60 appearanceName:nil];
                CGImageRef image = [glyph respondsToSelector:@selector(image)] ? [glyph image] : NULL;
                if (!image) continue;
                CGImageRef found = OWTrim(image);
                // у обычного динамика корпус слева: закрашено там больше, чем справа
                if (found && [name hasPrefix:@"speaker"] && OWInk(found, 0) <= OWInk(found, 1)) {
                    CGImageRelease(found);
                    continue;
                }
                tight = found;
                if (tight) NSLog(@"%@: direction %lld idiom %lld", name, direction, idiom);
            }
        if (!tight) {
            NSLog(@"missing glyph %@: %@", name, [catalog imagesWithName:name]);
            return 1;
        }
        int failed = OWSave(tight, [folder stringByAppendingFormat:@"/%@.png", name]);
        CGImageRelease(tight);
        if (failed) return 1;
    }
    return 0;
}

// галочка списка устройств 13.4.1: символ checkmark, жирный (7), средний масштаб (2). Кегль взят
// в четыре раза больше Body 17, чтобы картинка осталась чёткой: в твике 8 пикселей — это 1 pt
static int OWCheck(NSObject *catalog, NSString *folder) {
    for (long long direction = 0; direction <= 6; direction++)
        for (long long idiom = 0; idiom < 2; idiom++) {
            NSObject *glyph = [catalog namedVectorGlyphWithName:@"checkmark" scaleFactor:2 deviceIdiom:idiom
                layoutDirection:direction glyphSize:2 glyphWeight:7 glyphPointSize:68 appearanceName:nil];
            CGImageRef image = [glyph respondsToSelector:@selector(image)] ? [glyph image] : NULL;
            if (!image) continue;
            CGImageRef tight = OWTrim(image);
            if (!tight) continue;
            int failed = OWSave(tight, [folder stringByAppendingString:@"/checkmark.png"]);
            CGImageRelease(tight);
            return failed;
        }
    NSLog(@"missing checkmark: %@", [catalog imagesWithName:@"checkmark"]);
    return 1;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 3) return 2;
        dlopen("/System/Library/PrivateFrameworks/CoreUI.framework/CoreUI", RTLD_NOW);
        NSError *error = nil;
        NSObject *blank = [NSClassFromString(@"CUICatalog") alloc];
        NSObject *catalog = [blank initWithURL:[NSURL fileURLWithPath:@(argv[1])] error:&error];
        if (!catalog) { NSLog(@"catalog: %@", error); return 1; }
        if (argc > 4 && !strcmp(argv[3], "named")) return OWNamed(catalog, @(argv[2]), argc - 4, argv + 4);
        if (argc == 4 && !strcmp(argv[3], "glyphs")) return OWGlyphs(catalog, @(argv[2]));
        if (argc == 4 && !strcmp(argv[3], "check")) return OWCheck(catalog, @(argv[2]));
        // с третьим аргументом берётся плитка «Dynamic» из настроек обоев
        NSDictionary *names = argc == 4 ? @{@"WP_Motion": @"Motion", @"WP_Motion-argon": @"MotionArgon"}
            : @{@"AppearanceLight": @"Light", @"AppearanceDark": @"Dark",
                @"LessBright": @"LessBright", @"MoreBright": @"MoreBright"};
        for (NSString *name in names) {
            // сначала обычный поиск (общий и телефонный наборы), затем перебор всех вариантов картинки
            NSObject *named = [catalog imageWithName:name scaleFactor:2 deviceIdiom:1];
            CGImageRef image = [named image];
            if (!image) {
                named = [catalog imageWithName:name scaleFactor:2];
                image = [named image];
            }
            if (!image) {
                double best = 0;
                for (NSObject *variant in [catalog imagesWithName:name]) {
                    if (![variant respondsToSelector:@selector(image)]) continue;
                    CGImageRef found = [variant image];
                    if (!found) continue;
                    NSLog(@"%@ variant %zux%zu @%g", name, CGImageGetWidth(found), CGImageGetHeight(found), [variant scale]);
                    double score = [variant scale] == 2 ? 10 : [variant scale];
                    if (score > best) { best = score; image = found; }
                }
            }
            if (!image) {
                NSLog(@"missing %@ in %@", name, [catalog allImageNames]);
                if ([name hasSuffix:@"-argon"]) continue;
                return 1;
            }
            if (OWSave(image, [@(argv[2]) stringByAppendingFormat:@"/%@@2x.png", names[name]])) return 1;
            if (argc == 4 && [catalog respondsToSelector:@selector(imageWithName:scaleFactor:appearanceName:)]) {
                NSObject *night = [catalog imageWithName:name scaleFactor:2 appearanceName:@"UIAppearanceDark"];
                if ([night image]) OWSave([night image], [@(argv[2]) stringByAppendingFormat:@"/%@~dark@2x.png", names[name]]);
            }
        }
    }
    return 0;
}
