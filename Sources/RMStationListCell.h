#import <UIKit/UIKit.h>

@class RMSubwayStation;

@interface RMStationListCell : UITableViewCell

- (void)displayStation:(RMSubwayStation *)station showBorough:(BOOL)showBorough;

@end
