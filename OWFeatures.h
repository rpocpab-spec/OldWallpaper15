// Переключатели функций твика и проверка видимости.
// Выбор хранится в /var/mobile/Library/OldWallpaper15/Features.plist ({ключ: число 0/1}); если ключа нет, функция включена.
// SpringBoard при запуске копирует таблицу в настройки домена com.apple.Spotlight (ключ OWFeatures),
// чтобы её могли прочитать процессы, которым файл недоступен.
#import <UIKit/UIKit.h>

static inline BOOL OWFeatureOn(NSString *key) {
    static NSDictionary *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSDictionary *file = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/OldWallpaper15/Features.plist"];
        if (![file isKindOfClass:NSDictionary.class]) {
            CFPreferencesAppSynchronize(CFSTR("com.apple.Spotlight"));
            id copy = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("OWFeatures"), CFSTR("com.apple.Spotlight")));
            file = [copy isKindOfClass:NSDictionary.class] ? copy : @{};
        }
        table = file;
    });
    id value = table[key];
    return [value isKindOfClass:NSNumber.class] ? [value boolValue] : YES;
}

// Вид действительно на экране: окно есть и не скрыто, и все родительские виды видимы.
// Пока окно не скрыто полностью, у скрытых экранов (шторка, экран блокировки) `window` остаётся заполненным.
static inline BOOL OWVisible(UIView *view) {
    UIWindow *window = view.window;
    if (!window || window.hidden || window.alpha < 0.01) return NO;
    for (UIView *up = view; up && up != window; up = up.superview)
        if (up.hidden || up.alpha < 0.01) return NO;
    return YES;
}
