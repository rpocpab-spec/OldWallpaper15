#import <UIKit/UIKit.h>

UIView *OWHomeOverlay(CGSize size);
UIView *OWStatusOverlay(CGSize size, BOOL home);
void OWBarStyle(UIViewController *controller);
NSString *OWIconSummary(void);

// «Пузыри»: цвета берутся с миниатюры варианта
NSDictionary *OWBubbleSpec(UIImage *thumb);
@interface OWBubblesView : UIView
- (instancetype)initWithFrame:(CGRect)frame spec:(NSDictionary *)spec;
// миниатюра в настройках: пузыри видны сразу, без плавного появления
@property (nonatomic) BOOL settled;
@end

// Ролик Live-обоев
@interface OWMovieView : UIView
@property (nonatomic, readonly) NSString *path;
- (instancetype)initWithFrame:(CGRect)frame path:(NSString *)path;
- (void)start;
- (void)rewind;
// играет, ждёт отпускания пальца или отматывается назад
@property (nonatomic, readonly) BOOL busy;
@end
// есть ли на экране занятый ролик
BOOL OWMoviesBusy(void);
// home: экран «Домой» двигается слабее экрана блокировки
void OWSetPerspective(UIView *view, BOOL on, BOOL home);
