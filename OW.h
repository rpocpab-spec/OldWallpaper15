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
@end
void OWSetPerspective(UIView *view, BOOL on);
