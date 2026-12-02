#import <UIKit/UIKit.h>

extern const CGFloat RMRouteBulletSize;

UIImage *RMRouteBulletImage(NSString *line);
NSString *RMSubwayBaseLine(NSString *line);
NSArray *RMSubwayBaseLines(NSArray *lines);

@interface RMRouteBulletsView : UIView

@property (nonatomic, copy) NSArray *lines;
@property (nonatomic) CGFloat preferredBulletSize;

@end
