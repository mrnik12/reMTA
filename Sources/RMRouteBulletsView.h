#import <UIKit/UIKit.h>

extern const CGFloat RMRouteBulletSize;

UIImage *RMRouteBulletImage(NSString *line);

@interface RMRouteBulletsView : UIView

@property (nonatomic, copy) NSArray *lines;
@property (nonatomic) CGFloat preferredBulletSize;

@end
