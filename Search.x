// Не собирается с 1.6.9: с этим переключателем в 1.6.8 Spotlight открывался без поля и клавиатуры.
// Оставлен как заметка до переноса верхнего поля другим способом.
#import <UIKit/UIKit.h>
#import <dlfcn.h>

// iOS 13: поле Search стоит сверху. В iOS 17 место поля выбирает один переключатель
// +[SPUIDefaults bottomSearchFieldEnabled] (на телефонах отвечает «да»). С ответом «нет»
// Spotlight сам строит раскладку с полем наверху, вместе с отступами.
%group OWSearch

%hook SPUIDefaults
+ (BOOL)bottomSearchFieldEnabled {
    return NO;
}
%end

%end

%ctor {
    NSString *me = NSBundle.mainBundle.bundleIdentifier;
    if (![me isEqualToString:@"com.apple.springboard"] && ![me isEqualToString:@"com.apple.Spotlight"]) return;
    for (NSString *name in @[@"SpotlightUIShared", @"SpotlightUIInternal", @"SpotlightUI"]) {
        NSString *path = [NSString stringWithFormat:@"/System/Library/PrivateFrameworks/%@.framework/%@", name, name];
        dlopen(path.fileSystemRepresentation, RTLD_NOW);
    }
    if (NSClassFromString(@"SPUIDefaults")) %init(OWSearch);
}
