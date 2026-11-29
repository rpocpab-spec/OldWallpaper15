// Достаёт картинки светлой и тёмной темы из Assets.car настроек iOS 13 (запускается на macOS при сборке)
#import <AppKit/AppKit.h>
#include <dlfcn.h>

@interface NSObject (OWCatalog)
- (instancetype)initWithURL:(NSURL *)url error:(NSError **)error;
- (id)imageWithName:(NSString *)name scaleFactor:(double)scale;
- (CGImageRef)image;
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 3) return 2;
        dlopen("/System/Library/PrivateFrameworks/CoreUI.framework/CoreUI", RTLD_NOW);
        NSError *error = nil;
        NSObject *blank = [NSClassFromString(@"CUICatalog") alloc];
        NSObject *catalog = [blank initWithURL:[NSURL fileURLWithPath:@(argv[1])] error:&error];
        if (!catalog) { NSLog(@"catalog: %@", error); return 1; }
        NSDictionary *names = @{@"AppearanceLight": @"Light", @"AppearanceDark": @"Dark"};
        for (NSString *name in names) {
            NSObject *named = [catalog imageWithName:name scaleFactor:2];
            CGImageRef image = [named image];
            if (!image) { NSLog(@"missing %@", name); return 1; }
            NSData *png = [[[NSBitmapImageRep alloc] initWithCGImage:image] representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
            NSString *to = [@(argv[2]) stringByAppendingFormat:@"/%@@2x.png", names[name]];
            if (![png writeToFile:to atomically:YES]) return 1;
            NSLog(@"%@ %zux%zu", to, CGImageGetWidth(image), CGImageGetHeight(image));
        }
    }
    return 0;
}
