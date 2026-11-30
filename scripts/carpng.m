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
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 3) return 2;
        dlopen("/System/Library/PrivateFrameworks/CoreUI.framework/CoreUI", RTLD_NOW);
        NSError *error = nil;
        NSObject *blank = [NSClassFromString(@"CUICatalog") alloc];
        NSObject *catalog = [blank initWithURL:[NSURL fileURLWithPath:@(argv[1])] error:&error];
        if (!catalog) { NSLog(@"catalog: %@", error); return 1; }
        NSDictionary *names = @{@"AppearanceLight": @"Light", @"AppearanceDark": @"Dark",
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
            if (!image) { NSLog(@"missing %@ in %@", name, [catalog allImageNames]); return 1; }
            NSData *png = [[[NSBitmapImageRep alloc] initWithCGImage:image] representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
            NSString *to = [@(argv[2]) stringByAppendingFormat:@"/%@@2x.png", names[name]];
            if (![png writeToFile:to atomically:YES]) return 1;
            NSLog(@"%@ %zux%zu", to, CGImageGetWidth(image), CGImageGetHeight(image));
        }
    }
    return 0;
}
