// «Камера» как в iOS 13.4.1. Выдвижная панель на SE 2020 там была и в 13.4.1 (в CameraUI она
// включается для телефонов с QuickTake), отличаются её состав и порядок.
#import <UIKit/UIKit.h>
#import "OWFeatures.h"
#import <dlfcn.h>
#import <objc/message.h>
#import <notify.h>

static const char *kOWCameraState = "com.local.oldwallpaper15.camera";
static int sCameraToken = NOTIFY_TOKEN_INVALID;

// для отчёта: младшие 8 бит — 1 твик загружен, 2 класс найден, 4 панель спрошена;
// дальше с 8-го бита — какие кнопки предлагала система, с 32-го — какие оставлены
static void OWCameraMark(uint64_t flags) {
    if (sCameraToken == NOTIFY_TOKEN_INVALID) return;
    uint64_t state = 0;
    notify_get_state(sCameraToken, &state);
    notify_set_state(sCameraToken, state | flags);
}

NSString *OWCameraReport(void) {
    static int token = NOTIFY_TOKEN_INVALID;
    if (token == NOTIFY_TOKEN_INVALID) notify_register_check(kOWCameraState, &token);
    uint64_t state = 0;
    if (token != NOTIFY_TOKEN_INVALID) notify_get_state(token, &state);
    return [NSString stringWithFormat:@"camera: flags=%llu offered=%llx kept=%llx\n",
        state & 0xFF, (state >> 8) & 0xFFFFFF, state >> 32];
}

%group OWCamera

%hook CAMViewfinderViewController

- (NSArray *)_controlTypesForGraphConfiguration:(id)configuration {
    NSArray *now = %orig;
    // порядок из 13.4.1: вспышка, ночной режим, Live Photo, формат кадра, таймер, фильтры,
    // свет портрета, диафрагма, HDR. Номера — из iOS 17, где ночной режим стал девятым,
    // а восьмым — экспозиция, которой в 13 не было
    NSMutableArray *old = [NSMutableArray array];
    for (NSNumber *type in @[@0, @9, @1, @2, @3, @4, @7, @6, @5])
        if ([now containsObject:type]) [old addObject:type];
    uint64_t offered = 0, kept = 0;
    for (NSNumber *type in now) offered |= 1ULL << (type.unsignedIntegerValue % 24);
    for (NSNumber *type in old) kept |= 1ULL << (type.unsignedIntegerValue % 24);
    OWCameraMark(4 | (offered << 8) | (kept << 32));
    return old;
}

// кнопки распознавания текста в видоискателе в 13.4.1 не было; для QR-кода она остаётся,
// чтобы не потерять переход по нему
- (BOOL)_shouldShowImageAnalysisButtonForGraphConfiguration:(id)configuration {
    SEL ask = NSSelectorFromString(@"_prominentObjectManager");
    SEL code = NSSelectorFromString(@"currentMachineReadableCodeAction");
    id manager = [(id)self respondsToSelector:ask] ? ((id (*)(id, SEL))objc_msgSend)(self, ask) : nil;
    if ([manager respondsToSelector:code] && ((id (*)(id, SEL))objc_msgSend)(manager, code)) return %orig;
    return NO;
}

%end

%end

%ctor {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.camera"]) return;
    notify_register_check(kOWCameraState, &sCameraToken);
    if (sCameraToken != NOTIFY_TOKEN_INVALID) notify_set_state(sCameraToken, 1);
    dlopen("/System/Library/PrivateFrameworks/CameraUI.framework/CameraUI", RTLD_NOW);
    Class viewfinder = NSClassFromString(@"CAMViewfinderViewController");
    if (![viewfinder instancesRespondToSelector:NSSelectorFromString(@"_controlTypesForGraphConfiguration:")]) return;
    if (!OWFeatureOn(@"camera")) return;
    OWCameraMark(2);
    %init(OWCamera);
}
