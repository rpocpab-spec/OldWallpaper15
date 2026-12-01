#import <UIKit/UIKit.h>

UIView *OWHomeOverlay(CGSize size);
UIView *OWStatusOverlay(CGSize size, BOOL home);
void OWBarStyle(UIViewController *controller);
NSString *OWIconSummary(void);

// «Пузыри»: описание выбранного варианта динамических обоев
NSDictionary *OWBubbleSpec(UIImage *thumb, NSString *variant);
@interface OWBubblesView : UIView
- (instancetype)initWithFrame:(CGRect)frame spec:(NSDictionary *)spec;
// миниатюра в настройках: пузыри видны сразу, без плавного появления
@property (nonatomic) BOOL settled;
// экран «Домой»: пузыри медленнее и слабее отзываются на наклон
@property (nonatomic) BOOL home;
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
